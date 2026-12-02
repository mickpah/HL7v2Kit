// TranscriptionOBRProhibitionTests.swift
// ROL-4 sprint task 2: v2.8.2 CH09 TXA-22 and TXA-11 "Condition" paragraphs: "If TXA-22 [TXA-11]
// is valued and the corresponding OBR segment is present in the message OBR-32 [OBR-35] must be
// blank". A warning: the print tells receivers to ignore the OBR field (decision R3, R5).

import Testing
@testable import HL7v2Kit

@Suite("OBR-32 and OBR-35 when TXA-22 or TXA-11 is valued")
struct TranscriptionOBRProhibitionTests {
    static func fields(_ id: String, _ values: [Int: String]) -> String {
        id + "|" + (1...(values.keys.max() ?? 1)).map { values[$0] ?? "" }.joined(separator: "|")
    }

    static func prohibited(obr: [Int: String], txa: [Int: String], version: String = "2.8.2") throws -> [ValidationIssue] {
        let wire = "MSH|^~\\&|HIS|FAC|HOSPITAL|FAC|20240101120000||MDM^T02^MDM_T02|M1|P|\(version)\r"
            + "EVN|T02|20240101\rPID|1||1^^^H^MR||DOE^J\rPV1|1|I\rORC|RE\r"
            + fields("OBR", obr.merging([1: "1"]) { a, _ in a }) + "\r"
            + fields("TXA", txa.merging([1: "1", 2: "CN", 3: "TX"]) { a, _ in a }) + "\rOBX|1|TX|1^Note||text\r"
        return Validator().validate(try Parser().parse(wire)).issues
            .filter { $0.code == .conditionalFieldProhibited && $0.location.segmentID == "OBR"
                      && [32, 35].contains($0.location.fieldIndex ?? 0) }
    }

    static let person = "1^DOE^J^^^^^^^^^^^^20240101"

    @Test("v2.8.2: OBR-32 with TXA-22 valued, and OBR-35 with TXA-11 valued, are warnings")
    func prohibited() throws {
        let p32 = try Self.prohibited(obr: [32: "1^DOE"], txa: [22: Self.person])
        #expect(p32.map(\.location.pathDescription) == ["OBR[1]-32"] && p32.first?.severity == .warning)
        let p35 = try Self.prohibited(obr: [35: "1^DOE"], txa: [11: "1^DOE^J"])
        #expect(p35.map(\.location.pathDescription) == ["OBR[1]-35"] && p35.first?.severity == .warning)
    }

    /// Two orders, OBR-32 and OBR-35 valued in each, TXA-22 and TXA-11 valued; with `deviate`, an AL1 the
    /// structure has no place for, so the message has no group spans.
    static func twoOrders(deviate: Bool) throws -> Message {
        let lines = ["MSH|^~\\&|HIS|FAC|HOSPITAL|FAC|20240101120000||MDM^T02^MDM_T02|M1|P|2.8.2",
                     "EVN|T02|20240101", "PID|1||1^^^H^MR||DOE^J", "PV1|1|I"] + (deviate ? ["AL1|1||A^Allergy^L"] : [])
            + ["ORC|RE", "TQ1|1", fields("OBR", [1: "1", 4: "C^Code^L", 32: "1^DOE", 35: "1^DOE"]),
               "ORC|RE", "TQ1|1", fields("OBR", [1: "2", 4: "C^Code^L", 32: "1^DOE", 35: "1^DOE"]),
               fields("TXA", [1: "1", 2: "CN", 3: "TX", 11: "1^DOE^J", 22: person]), "OBX|1|TX|1^Note||text"]
        return try Parser().parse(lines.joined(separator: "\r") + "\r")
    }

    @Test("Every OBR of a two-order MDM, with or without group spans (P09, #69)")
    func everyOrder() throws {
        for deviate in [false, true] {
            let message = try Self.twoOrders(deviate: deviate)
            let spans: Bool = { if case .spans = Validator().scoped(message).groupScoping { return true }; return false }()
            #expect(spans == !deviate, "deviate \(deviate)")
            let found = Validator().validate(message).issues
                .filter { $0.code == .conditionalFieldProhibited && $0.location.segmentID == "OBR" }
                .map(\.location.pathDescription)
            #expect(found.sorted() == ["OBR[1]-32", "OBR[1]-35", "OBR[2]-32", "OBR[2]-35"], "deviate \(deviate)")
        }
    }

    @Test("Outside an MDM, an OBR reads its own order's TXA, with or without group spans (P09, #69)")
    func ownOrderOutsideMDM() throws {
        for deviate in [false, true] {
            // Order 1 carries a document (TXA-22 valued); order 2 has none.
            func flagged(obr1: String, obr2: String) throws -> [String] {
                let lines = ["MSH|^~\\&|HIS|FAC|HOSPITAL|FAC|20240101120000||ORU^R01^ORU_R01|M1|P|2.8.2",
                             "PID|1||1^^^H^MR||DOE^J", "PV1|1|O"] + (deviate ? ["AL1|1||A^Allergy^L"] : [])
                    + ["ORC|RE", "OBX|1|TX|DOC^Document||text", Self.fields("TXA", [1: "1", 2: "CN", 3: "TX", 22: Self.person]),
                       Self.fields("OBR", [1: "1", 4: "C^Code^L", 32: obr1]), "OBX|1|ST|C^Code||x",
                       "ORC|RE", Self.fields("OBR", [1: "2", 4: "C^Code^L", 32: obr2]), "OBX|1|ST|C^Code||y"]
                return Validator().validate(try Parser().parse(lines.joined(separator: "\r") + "\r")).issues
                    .filter { $0.code == .conditionalFieldProhibited && $0.location.segmentID == "OBR" }
                    .map(\.location.pathDescription)
            }
            #expect(try flagged(obr1: "", obr2: "1^DOE").isEmpty, "order 2 has no TXA, deviate \(deviate)")
            #expect(try flagged(obr1: "1^DOE", obr2: "") == ["OBR[1]-32"], "deviate \(deviate)")
        }
    }

    /// A v2.8.2 EHC_E13 with a REQUEST per entry: its OBR's fields, and a RESPONSE per TXA field list. With
    /// `deviate`, an AL1 the structure has no place for, so the message has no group spans.
    static func ehc(_ requests: [(obr: [Int: String], txas: [[Int: String]])], deviate: Bool,
                    msh9: String = "EHC^E13^EHC_E13") throws -> Message {
        var lines = ["MSH|^~\\&|HIS|FAC|PAYER|FAC|20240101120000||\(msh9)|M1|P|2.8.2",
                     "MSA|AA|1", "RFI|20240101", "IVC|1^A|2^B", "PSS|1^A", "PSG|1^A"] + (deviate ? ["AL1|1||A^Allergy^L"] : [])
        for (n, request) in requests.enumerated() {
            lines.append(fields("OBR", request.obr.merging([1: "\(n + 1)", 4: "C^Code^L"]) { a, _ in a }))
            for txa in request.txas {
                lines += ["OBX|1|TX|1^Note||text", fields("TXA", txa.merging([1: "1", 2: "CN", 3: "TX"]) { a, _ in a })]
            }
        }
        return try Parser().parse(lines.joined(separator: "\r") + "\r")
    }

    @Test("EHC_E13: an OBR reads the TXA of every RESPONSE in its REQUEST, and no other REQUEST's (#76)",
          arguments: [false, true])
    func everyResponse(deviate: Bool) throws {
        func flagged(_ requests: [(obr: [Int: String], txas: [[Int: String]])]) throws -> [String] {
            let message = try Self.ehc(requests, deviate: deviate)
            let spans: Bool = { if case .spans = Validator().scoped(message).groupScoping { return true }; return false }()
            #expect(spans == !deviate, "deviate \(deviate)")
            return Validator().validate(message).issues
                .filter { $0.code == .conditionalFieldProhibited && $0.location.segmentID == "OBR" }
                .map(\.location.pathDescription).sorted()
        }
        let obr = [32: "1^DOE", 35: "1^DOE"]
        let txa = [11: "1^DOE^J", 22: Self.person]
        // Several responses, the fields valued in the second only.
        #expect(try flagged([(obr, [[:], txa, [:]])]) == ["OBR[1]-32", "OBR[1]-35"], "deviate \(deviate)")
        // One response.
        #expect(try flagged([(obr, [txa])]) == ["OBR[1]-32", "OBR[1]-35"], "deviate \(deviate)")
        // The second request's document is not the first request's.
        #expect(try flagged([(obr, [[:], [:]]), ([:], [[:], txa])]).isEmpty, "deviate \(deviate)")
        #expect(try flagged([([:], [[:], txa]), (obr, [[:], [:]])]).isEmpty, "deviate \(deviate)")
    }

    @Test("Where the group is not known, OBR-32 and OBR-35 are not judged: an EHC whose structure does not resolve, an OUL without group spans (#76 review)")
    func groupNotKnown() throws {
        func flagged(_ message: Message) -> [String] {
            Validator().validate(message).issues
                .filter { $0.code == .conditionalFieldProhibited && $0.location.segmentID == "OBR" }
                .map(\.location.pathDescription).sorted()
        }
        let obr = [32: "1^DOE", 35: "1^DOE"]
        let txa = [11: "1^DOE^J", 22: Self.person]
        // The first request's documents are empty; the second's TXA is valued. With no structure, the walk cannot
        // tell the requests apart, so it would read the second request's document for the first.
        let unresolved = try Self.ehc([(obr, [[:], [:]]), ([:], [txa])], deviate: false, msh9: "EHC^E99^EHC_E99")
        let scopedEHC = Validator().scoped(unresolved)
        if case .spans = scopedEHC.groupScoping { Issue.record("an unresolved structure has no spans") }
        #expect(!scopedEHC.walkReadsOwnOrders)
        #expect(flagged(unresolved).isEmpty)
        // OUL_R22 prints ORDER { OBR [COMMON_ORDER { ORC [ORDER_DOCUMENT { OBX TXA }] }] }: the walk opens a group
        // at the ORC, so without spans the second OBR would read the first order's document.
        let oul = ["MSH|^~\\&|LAB|FAC|HIS|FAC|20240101120000||OUL^R22^OUL_R22|M1|P|2.8.2", "PID|1||1^^^H^MR||DOE^J",
                   "AL1|1||A^Allergy^L", "SPM|1",
                   Self.fields("OBR", [1: "1", 4: "C^Code^L", 32: "1^DOE", 35: "1^DOE"]), "ORC|RE", "OBX|1|TX|DOC^Document||text",
                   Self.fields("TXA", [1: "1", 2: "CN", 3: "TX", 11: "1^DOE^J", 22: Self.person]),
                   Self.fields("OBR", [1: "2", 4: "C^Code^L", 32: "1^DOE", 35: "1^DOE"]), "ORC|RE", "OBX|1|TX|DOC^Document||text",
                   Self.fields("TXA", [1: "1", 2: "CN", 3: "TX"])]
        let message = try Parser().parse(oul.joined(separator: "\r") + "\r")
        guard case .gated = Validator().scoped(message).groupScoping else {
            Issue.record("an OUL without spans takes the former gate"); return
        }
        #expect(flagged(message).isEmpty)
    }

    @Test("Nothing when the TXA field is empty, or on v2.7.1")
    func notProhibited() throws {
        #expect(try Self.prohibited(obr: [32: "1^DOE", 35: "1^DOE"], txa: [:]).isEmpty)
        #expect(try Self.prohibited(obr: [32: "1^DOE", 35: "1^DOE"], txa: [11: "1^DOE^J", 22: Self.person], version: "2.7.1").isEmpty)
    }

    @Test("The two rules are v2.8.2 data")
    func coverage() {
        #expect(SegmentGrammarTable.v2_8_2["OBR"]?.field(32)?.prohibitedWhen
                == "messageCode = MDM AND anySegment(TXA).TXA-22 populated OR messageCode != MDM AND messageCode != OMQ AND anyInGroup(TXA).TXA-22 populated")
        #expect(SegmentGrammarTable.v2_8_2["OBR"]?.field(35)?.prohibitedWhen
                == "messageCode = MDM AND anySegment(TXA).TXA-11 populated OR messageCode != MDM AND messageCode != OMQ AND anyInGroup(TXA).TXA-11 populated")
        #expect(SegmentGrammarTable.v2_8_2["OBR"]?.field(32)?.prohibitedSeverity == .warning)
        #expect(SegmentGrammarTable.v2_7_1["OBR"]?.field(32)?.prohibitedWhen == nil)
    }
}
