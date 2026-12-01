// BaseProseRuleTests.swift
// P09 (#69): rules the prose states on fields printed O, read from each version's print.
// Synthetic messages, no patient data.

import Testing
@testable import HL7v2Kit

@Suite("Prose rules on fields printed O (P09, #69)")
struct BaseProseRuleTests {
    static func segment(_ id: String, _ values: [Int: String]) -> String {
        id + "|" + (1...(values.keys.max() ?? 1)).map { values[$0] ?? "" }.joined(separator: "|")
    }

    /// The findings of `code` at `segmentID`-`field` once `lines` follow an MSH of `type` and `version`.
    static func findings(_ code: IssueCode, at segmentID: String, _ field: Int, in lines: [String],
                         type: String, version: String) throws -> [ValidationIssue] {
        let wire = (["MSH|^~\\&|SND|FAC|RCV|FAC|20261201120000||\(type)|P09|P|\(version)"] + lines)
            .joined(separator: "\r") + "\r"
        return Validator().validate(try Parser().parse(wire)).issues.filter {
            $0.code == code && $0.location.segmentID == segmentID && $0.location.fieldIndex == field
        }
    }

    // MARK: - CON-20 (CH09: "must be populated when CON-11 - Consent Status is B – Bypassed")

    @Test("CON-20 is required when CON-11 is B (bypassed)", arguments: ["2.5.1", "2.6", "2.7.1", "2.8.2", "2.9", "2.9.1"])
    func consentBypassReason(version: String) throws {
        func missing(_ status: String, _ reason: String) throws -> Int {
            try Self.findings(.conditionalFieldMissing, at: "CON", 20,
                              in: [Self.segment("CON", [1: "1", 11: status, 20: reason])],
                              type: "MDM^T02^MDM_T02", version: version).count
        }
        #expect(try missing("B", "") == 1)
        #expect(try missing("A", "") == 0)
        #expect(try missing("B", "E^Emergency^HL70499") == 0)
    }

    // MARK: - OMC-11 to OMC-13 (CH08 8.8.16: "valued only if OMC-9 is valued ...")

    static let omcVersions = ["2.8.2", "2.9", "2.9.1"]

    /// Findings of `code` at OMC-`field` for an OMC whose OMC-9 is `answerType` and OMC-`field` is `value`.
    static func omc(_ code: IssueCode, _ field: Int, answerType: String, value: String, version: String) throws -> Int {
        let values: [Int: String] = [1: "1", 4: "Q1^Question^L", 9: answerType, field: value]
        return try findings(code, at: "OMC", field, in: [segment("OMC", values)], type: "MFN^M15^MFN_M15", version: version).count
    }

    @Test("OMC-11 is valued only if OMC-9 is CWE or CNE", arguments: omcVersions)
    func answerChoices(version: String) throws {
        let choice = "Y^Yes^HL70136"
        for answerType in ["CWE", "CNE"] {
            #expect(try Self.omc(.conditionalFieldProhibited, 11, answerType: answerType, value: choice, version: version) == 0)
        }
        for answerType in ["NM", "ST", ""] {
            #expect(try Self.omc(.conditionalFieldProhibited, 11, answerType: answerType, value: choice, version: version) == 1,
                    "OMC-9 '\(answerType)'")
        }
        #expect(try Self.omc(.conditionalFieldProhibited, 11, answerType: "NM", value: "", version: version) == 0)
    }

    @Test("OMC-12 is required for NM, SN, TX and FT, allowed for ST, and valued only for those five", arguments: omcVersions)
    func characterLimit(version: String) throws {
        for answerType in ["NM", "SN", "TX", "FT"] {
            #expect(try Self.omc(.conditionalFieldMissing, 12, answerType: answerType, value: "", version: version) == 1,
                    "OMC-9 '\(answerType)'")
            #expect(try Self.omc(.conditionalFieldProhibited, 12, answerType: answerType, value: "80", version: version) == 0)
        }
        #expect(try Self.omc(.conditionalFieldMissing, 12, answerType: "ST", value: "", version: version) == 0)
        #expect(try Self.omc(.conditionalFieldProhibited, 12, answerType: "ST", value: "80", version: version) == 0)
        for answerType in ["CWE", ""] {
            #expect(try Self.omc(.conditionalFieldMissing, 12, answerType: answerType, value: "", version: version) == 0)
            #expect(try Self.omc(.conditionalFieldProhibited, 12, answerType: answerType, value: "80", version: version) == 1,
                    "OMC-9 '\(answerType)'")
        }
    }

    @Test("OMC-13 is valued only if OMC-9 is NM or SN", arguments: omcVersions)
    func numberOfDecimals(version: String) throws {
        for answerType in ["NM", "SN"] {
            #expect(try Self.omc(.conditionalFieldProhibited, 13, answerType: answerType, value: "2", version: version) == 0)
        }
        for answerType in ["TX", ""] {
            #expect(try Self.omc(.conditionalFieldProhibited, 13, answerType: answerType, value: "2", version: version) == 1,
                    "OMC-9 '\(answerType)'")
        }
        #expect(try Self.omc(.conditionalFieldProhibited, 13, answerType: "TX", value: "", version: version) == 0)
    }
}

// MARK: - TXA-14 and TXA-15 (CH09 9.7.3.14 and 9.7.3.15, v2.8.2 to v2.9.1)

extension BaseProseRuleTests {
    typealias Order = (orc: String, obr: String)

    /// A v`version` MDM^T02: an order group per entry of `orders` (ORC-`number`, OBR-`number`), TXA-`field` holding
    /// `txa`, and, with `deviate`, an AL1 the structure has no place for, so the message has no group spans.
    static func mdm(field: Int, orders: [Order], txa: String, deviate: Bool, version: String) throws -> Message {
        let number = field - 12
        var lines = ["MSH|^~\\&|SND|FAC|RCV|FAC|20261201120000||MDM^T02^MDM_T02|P09|P|\(version)",
                     "EVN||20261201", "PID|1||1^^^H^MR||DOE^J", "PV1|1|I"] + (deviate ? ["AL1|1||A^Allergy^L"] : [])
        for (n, order) in orders.enumerated() {
            lines += [segment("ORC", [1: "RE", number: order.orc]), "TQ1|1",
                      segment("OBR", [1: String(n + 1), number: order.obr, 4: "C^Code^L"])]
        }
        lines += [segment("TXA", [1: "1", 2: "CN", 3: "TX", 12: "DOC1", 17: "AU", field: txa]), "OBX|1|TX|1^Note^L||text"]
        return try Parser().parse(lines.joined(separator: "\r") + "\r")
    }

    static func txaProhibited(_ field: Int, orders: [Order], txa: String = "D1^SYS", deviate: Bool, version: String) throws -> [ValidationIssue] {
        let message = try mdm(field: field, orders: orders, txa: txa, deviate: deviate, version: version)
        let spans: Bool = { if case .spans = Validator().scoped(message).groupScoping { return true }; return false }()
        #expect(spans == !deviate, "v\(version) deviate \(deviate): the reading under test")
        return Validator().validate(message).issues.filter {
            $0.code == .conditionalFieldProhibited && $0.location.segmentID == "TXA" && $0.location.fieldIndex == field
        }
    }

    @Test("In an MDM, TXA-14 and TXA-15 are blank when any order holds the number, with or without group spans",
          arguments: ["2.5.1", "2.6", "2.7.1", "2.8.2", "2.9", "2.9.1"], [14, 15])
    func documentOrderNumbers(version: String, field: Int) throws {
        for deviate in [false, true] {
            let holding: [[Order]] = [[("P1", "")], [("", "P1")], [("P1", ""), ("", "")], [("", ""), ("", "P2")]]
            for orders in holding {
                let found = try Self.txaProhibited(field, orders: orders, deviate: deviate, version: version)
                #expect(found.count == 1 && found.first?.severity == .warning, "\(orders), deviate \(deviate)")
            }
            #expect(try Self.txaProhibited(field, orders: [("", ""), ("", "")], deviate: deviate, version: version).isEmpty)
            #expect(try Self.txaProhibited(field, orders: [("P1", "P1")], txa: "", deviate: deviate, version: version).isEmpty)
        }
        let none = try Self.mdm(field: field, orders: [], txa: "D1^SYS", deviate: false, version: version)
        #expect(Validator().validate(none).issues.filter { $0.code == .conditionalFieldProhibited && $0.location.segmentID == "TXA" }.isEmpty)
    }

    @Test("v2.4 prints neither CH09 9.6's bullets nor the Condition sentence: TXA-14 and TXA-15 stay unconditioned")
    func documentOrderNumbersOnV24() throws {
        for field in [14, 15] {
            let message = try Self.mdm(field: field, orders: [("P1", "P1")], txa: "D1^SYS", deviate: false, version: "2.4")
            #expect(Validator().validate(message).issues.filter { $0.code == .conditionalFieldProhibited && $0.location.segmentID == "TXA" }.isEmpty)
        }
    }

    /// A v`version` ORU^R01 with two orders, the second carrying a document (ORDER_DOCUMENT: OBX, TXA) inside its
    /// COMMON_ORDER; ORC-`number` and OBR-`number` per order, TXA-`field` holding `txa`. With `deviate`, an AL1.
    static func oru(field: Int, _ first: Order, _ second: Order, txa: String = "D1^SYS", deviate: Bool, version: String) throws -> Message {
        let number = field - 12
        var lines = ["MSH|^~\\&|SND|FAC|RCV|FAC|20261201120000||ORU^R01^ORU_R01|P09|P|\(version)",
                     "PID|1||1^^^H^MR||DOE^J", "PV1|1|O"] + (deviate ? ["AL1|1||A^Allergy^L"] : [])
        lines += [segment("ORC", [1: "RE", number: first.orc]), segment("OBR", [1: "1", number: first.obr, 4: "C^Code^L"]),
                  "OBX|1|ST|C^Code^L||x"]
        lines += [segment("ORC", [1: "RE", number: second.orc]), "OBX|1|TX|DOC^Document^L||text",
                  segment("TXA", [1: "1", 2: "CN", 3: "TX", 12: "DOC1", 17: "AU", field: txa]),
                  segment("OBR", [1: "2", number: second.obr, 4: "C^Code^L"]), "OBX|1|ST|C^Code^L||y"]
        return try Parser().parse(lines.joined(separator: "\r") + "\r")
    }

    @Test("Outside an MDM, TXA-14 and TXA-15 read their own order only, with or without group spans",
          arguments: ["2.8.2", "2.9", "2.9.1"], [14, 15])
    func documentOrderNumbersOwnOrder(version: String, field: Int) throws {
        var readings = Set<Bool>()
        for deviate in [false, true] {
            func warnings(_ first: Order, _ second: Order) throws -> Int {
                let message = try Self.oru(field: field, first, second, deviate: deviate, version: version)
                readings.insert({ if case .spans = Validator().scoped(message).groupScoping { return true }; return false }())
                return Validator().validate(message).issues.filter {
                    $0.code == .conditionalFieldProhibited && $0.location.segmentID == "TXA" && $0.location.fieldIndex == field
                }.count
            }
            #expect(try warnings(("P1", "P1"), ("", "")) == 0, "the other order's number, deviate \(deviate)")
            #expect(try warnings(("", ""), ("P2", "")) == 1, "its ORC, deviate \(deviate)")
            #expect(try warnings(("", ""), ("", "P2")) == 1, "its OBR, deviate \(deviate)")
        }
        #expect(readings.contains(false), "the walk is exercised")
    }
}

// MARK: - v2.9's readings on the earlier versions that print the same words (P09-3)

extension BaseProseRuleTests {
    /// SPM-11's definition: "If the specimen role value is "G" then the Grouped Specimen Count (SPM-13) must be valued".
    @Test("SPM-13 is required when SPM-11 has a G repetition", arguments: ["2.5.1", "2.6", "2.7.1", "2.8.2"])
    func groupedSpecimenCount(version: String) throws {
        func missing(_ role: String, _ count: String) throws -> Int {
            try Self.findings(.conditionalFieldMissing, at: "SPM", 13,
                              in: [Self.segment("SPM", [1: "1", 4: "BLD^Blood^HL70487", 11: role, 13: count])],
                              type: "OUL^R22^OUL_R22", version: version).count
        }
        #expect(try missing("G^Group^HL70369", "") == 1)
        #expect(try missing("P^Patient^HL70369~G^Group^HL70369", "") == 1)
        #expect(try missing("P^Patient^HL70369", "") == 0)
        #expect(try missing("G^Group^HL70369", "3") == 0)
    }

    /// CH05 5.5.2.1: "If it is valued, the responding system is required to echo it back as the first field in the
    /// query acknowledgment segment (QAK)"; the query definition segment is echoed back in the response.
    @Test("QAK-1 is required when the echoed QPD-2 is valued", arguments: ["2.4", "2.5.1", "2.6", "2.7.1", "2.8.2"])
    func queryTag(version: String) throws {
        func missing(_ tag: String, _ echoed: String) throws -> Int {
            try Self.findings(.conditionalFieldMissing, at: "QAK", 1,
                              in: ["MSA|AA|1", Self.segment("QAK", [1: echoed, 2: "OK"]),
                                   Self.segment("QPD", [1: "Q22^Find Candidates^HL7nnnn", 2: tag])],
                              type: "RSP^K22^RSP_K21", version: version).count
        }
        #expect(try missing("Q0001", "") == 1)
        #expect(try missing("Q0001", "Q0001") == 0)
        #expect(try missing("", "") == 0)
    }

    static func orderNumbersMissing(type: String, version: String) throws -> [String] {
        let lines = ["PID|1||1^^^H^MR||DOE^J", segment("OBR", [1: "1", 4: "C^Code^L"]), "OBX|1|ST|C^Code^L||x"]
        return try [2, 3].flatMap {
            try findings(.conditionalFieldMissing, at: "OBR", $0, in: lines, type: type, version: version)
        }.map(\.location.pathDescription)
    }

    /// CH04 names ORU alone ("when results are transmitted in an ORU message ... the ORC is not required"), and
    /// CH07 prints QRY/ORF withdrawn as of v2.7.
    @Test("Without an ORC, OBR-2 and OBR-3 are required in an ORU, not in the withdrawn ORF", arguments: ["2.7.1", "2.8.2"])
    func orderNumbersWithoutORC(version: String) throws {
        #expect(try Self.orderNumbersMissing(type: "ORU^R01^ORU_R01", version: version) == ["OBR[1]-2", "OBR[1]-3"])
        #expect(try Self.orderNumbersMissing(type: "ORF^R04^ORF_R04", version: version).isEmpty)
    }

    @Test("v2.6 defines ORF, and keeps it in the ORC-absent leg")
    func orderNumbersORFOnV26() throws {
        #expect(try Self.orderNumbersMissing(type: "ORF^R04^ORF_R04", version: "2.6") == ["OBR[1]-2", "OBR[1]-3"])
    }
}

// MARK: - OMQ: the order's own ORC; the OBRs are prior results' (P09 re-review)

extension BaseProseRuleTests {
    /// A v`version` OMQ: one ORDER (ORC-`number` = `orc`, its OBX and TXA-`field` = `txa`) and one PRIOR_RESULT whose
    /// ORDER_PRIOR OBR-`number` is `priorOBR` (OBR-32 = `priorOBR32`); TXA-22 = `txa22`. With `deviate`, an AL1 the
    /// structure has no place for.
    static func omq(field: Int, orc: String, txa: String, priorOBR: String, priorOBR32: String = "", txa22: String = "",
                    deviate: Bool, version: String) throws -> Message {
        let number = field - 12
        let type = version == "2.8.2" ? "OMQ^O42^OMQ_O42" : "OMQ^O57^OMQ_O57"
        let lines = ["MSH|^~\\&|SND|FAC|RCV|FAC|20261201120000||\(type)|P09|P|\(version)",
                     "PID|1||1^^^H^MR||DOE^J", "PV1|1|O"] + (deviate ? ["ROL|1"] : [])
            + [segment("ORC", [1: "NW", number: orc]), "OBX|1|ST|C^Code^L||x",
               segment("TXA", [1: "1", 2: "CN", 3: "TX", 12: "DOC1", 17: "AU", field: txa, 22: txa22]),
               "ORC|RE", segment("OBR", [1: "1", number: priorOBR, 4: "C^Code^L", 32: priorOBR32]), "OBX|1|ST|C^Code^L||y"]
        return try Parser().parse(lines.joined(separator: "\r") + "\r")
    }

    @Test("In an OMQ, TXA-14 and TXA-15 read the order's own ORC, not a prior result's OBR",
          arguments: ["2.8.2", "2.9", "2.9.1"], [14, 15])
    func documentOrderNumbersInOMQ(version: String, field: Int) throws {
        var readings = Set<Bool>()
        for deviate in [false, true] {
            func warnings(orc: String, priorOBR: String) throws -> Int {
                let message = try Self.omq(field: field, orc: orc, txa: "D1^SYS", priorOBR: priorOBR, deviate: deviate, version: version)
                readings.insert({ if case .spans = Validator().scoped(message).groupScoping { return true }; return false }())
                return Validator().validate(message).issues.filter {
                    $0.code == .conditionalFieldProhibited && $0.location.segmentID == "TXA" && $0.location.fieldIndex == field
                }.count
            }
            #expect(try warnings(orc: "", priorOBR: "P0") == 0, "a prior result's number, deviate \(deviate)")
            #expect(try warnings(orc: "P1", priorOBR: "") == 1, "the order's own ORC, deviate \(deviate)")
        }
        #expect(readings == [true, false], "both readings are exercised")
    }

    @Test("In a v2.8.2 OMQ, a prior result's OBR-32 does not read the order's TXA-22")
    func priorResultInterpreterInOMQ() throws {
        for deviate in [false, true] {
            let message = try Self.omq(field: 14, orc: "", txa: "", priorOBR: "", priorOBR32: "1^DOE",
                                       txa22: "1^DOE^J^^^^^^^^^^^^20240101", deviate: deviate, version: "2.8.2")
            #expect(Validator().validate(message).issues.filter {
                $0.code == .conditionalFieldProhibited && $0.location.segmentID == "OBR"
            }.isEmpty, "deviate \(deviate)")
        }
    }
}
