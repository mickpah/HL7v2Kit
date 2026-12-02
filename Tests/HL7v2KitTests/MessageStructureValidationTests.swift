// MessageStructureValidationTests.swift
// ADR-019: the abstract-message-syntax check inside Validator.validate(_:),
// opt-in through ValidationOptions.messageStructureSeverity.

import Testing
import Foundation
@testable import HL7v2Kit

// Shared by the test target: P8b-18 tests that are about another rule set structure findings aside.
extension IssueCode {
    var isMessageStructure: Bool {
        switch self {
        case .messageStructureSegmentMissing, .messageStructureSegmentUnexpected,
             .messageStructureMismatch, .messageStructureNotModelled:
            return true
        default:
            return false
        }
    }
}

@Suite("Message structure validation")
struct MessageStructureValidationTests {

    static let evn = "EVN|A01|20240101120000"
    static let pid = "PID|1||123456^^^HOSP^MR||Smith^John"
    static let pv1 = "PV1|1|I"

    static func wire(_ msh9: String, version: String = "2.5.1", msh14: String? = nil, _ body: [String]) -> String {
        let tail = msh14.map { "||\($0)" } ?? ""
        return (["MSH|^~\\&|SND|SFAC|RCV|RFAC|20240101120000||\(msh9)|MSG00001|P|\(version)\(tail)"] + body)
            .joined(separator: "\r")
    }

    private func structureIssues(_ wire: String, severity: IssueSeverity? = .error,
                                 parser: Parser = Parser()) throws -> [ValidationIssue] {
        var options = ValidationOptions.default
        options.messageStructureSeverity = severity
        return Validator(options: options).validate(try parser.parse(wire)).issues.filter(\.code.isMessageStructure)
    }

    private func fixtureIssues(_ name: String) throws -> [ValidationIssue] {
        let url = FixtureCorpus.fixturesDirectory().appendingPathComponent(name)
        var options = ValidationOptions.default
        options.messageStructureSeverity = .error
        let report = Validator(options: options).validate(try Parser().parse(Data(contentsOf: url)))
        return report.issues.filter(\.code.isMessageStructure)
    }

    // MARK: - Gating and presets

    @Test("Off when the severity is nil (.lenient): an ADT_A01 with no EVN raises no structure issue")
    func offWhenNil() throws {
        let message = try Parser().parse(Self.wire("ADT^A01^ADT_A01", [Self.pid, Self.pv1]))
        #expect(Validator(options: .lenient).validate(message).issues.filter(\.code.isMessageStructure).isEmpty)
    }

    @Test("Presets per decision G2 (b), P8b-18: .default warning, .strict error, .lenient off")
    func presets() {
        #expect(ValidationOptions.default.messageStructureSeverity == .warning)
        #expect(ValidationOptions().messageStructureSeverity == .warning)
        #expect(ValidationOptions.strict.messageStructureSeverity == .error)
        #expect(ValidationOptions.lenient.messageStructureSeverity == nil)
    }

    @Test("Default and strict presets report a missing EVN at their severity (P8b-18)")
    func presetsReport() throws {
        let message = try Parser().parse(Self.wire("ADT^A01^ADT_A01", [Self.pid, Self.pv1]))
        for (options, severity) in [(ValidationOptions.default, IssueSeverity.warning), (.strict, .error)] {
            let found = Validator(options: options).validate(message).issues.filter(\.code.isMessageStructure)
            #expect(found.map(\.severity) == [severity], "\(found.map(\.message))")
        }
    }

    @Test("The configured severity is used")
    func severityFollowsOption() throws {
        let issues = try structureIssues(Self.wire("ADT^A01^ADT_A01", [Self.pid, Self.pv1]), severity: .warning)
        #expect(issues.map(\.severity) == [.warning])
    }

    // MARK: - ADT_A01

    @Test("A complete ADT_A01 raises nothing")
    func adtComplete() throws {
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", [Self.evn, Self.pid, Self.pv1])).isEmpty)
    }

    @Test("Missing EVN: one error at the segment it was expected before")
    func adtMissingEVN() throws {
        let issues = try structureIssues(Self.wire("ADT^A01^ADT_A01", [Self.pid, Self.pv1]))
        #expect(issues.map(\.code) == [.messageStructureSegmentMissing(structure: "ADT_A01", segmentID: "EVN", group: nil)])
        #expect(issues.first?.location.pathDescription == "PID[1]")
        #expect(issues.first?.severity == .error)
    }

    @Test("Missing PV1 at the end is anchored on the last segment")
    func adtMissingPV1() throws {
        let issues = try structureIssues(Self.wire("ADT^A01^ADT_A01", [Self.evn, Self.pid]))
        #expect(issues.map(\.code) == [.messageStructureSegmentMissing(structure: "ADT_A01", segmentID: "PV1", group: nil)])
        #expect(issues.first?.location.pathDescription == "PID[1]")
    }

    @Test("A second PID is unexpected and located at PID[2]")
    func adtSecondPID() throws {
        let issues = try structureIssues(Self.wire("ADT^A01^ADT_A01", [Self.evn, Self.pid, Self.pid, Self.pv1]))
        #expect(issues.map(\.code) == [.messageStructureSegmentUnexpected(structure: "ADT_A01", segmentID: "PID")])
        #expect(issues.first?.location.pathDescription == "PID[2]")
    }

    // MARK: - Transparent segments and locations

    @Test("Z-segments are left to the Z-segment policy, wherever they sit")
    func zSegmentsIgnored() throws {
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", [Self.evn, "ZAU|1", Self.pid, Self.pv1, "ZIN|x"])).isEmpty)
    }

    @Test("ADD continuations are skipped")
    func addIgnored() throws {
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", [Self.evn, Self.pid, "ADD|more", Self.pv1])).isEmpty)
    }

    @Test("Locations count the skipped Z and ADD segments")
    func locationsAfterSkippedSegments() throws {
        let missing = try structureIssues(Self.wire("ADT^A01^ADT_A01", ["ZAU|1", "ADD|x", Self.pid, Self.pv1]))
        #expect(missing.map(\.code) == [.messageStructureSegmentMissing(structure: "ADT_A01", segmentID: "EVN", group: nil)])
        #expect(missing.first?.location.pathDescription == "PID[1]")
        let extra = try structureIssues(Self.wire("ADT^A01^ADT_A01", [Self.evn, Self.pid, "ZAU|1", Self.pid, Self.pv1]))
        #expect(extra.map(\.location.pathDescription) == ["PID[2]"])
    }

    @Test("Missing at the end points at the last segment, a trailing Z-segment included")
    func missingAtEndAfterZ() throws {
        let issues = try structureIssues(Self.wire("ADT^A01^ADT_A01", [Self.evn, Self.pid, "ZIN|x"]))
        #expect(issues.map(\.code) == [.messageStructureSegmentMissing(structure: "ADT_A01", segmentID: "PV1", group: nil)])
        #expect(issues.first?.location.pathDescription == "ZIN[1]")
    }

    @Test("A segment the version grammar lacks is reported once, by segmentNotInVersionGrammar")
    func notInGrammarNotReportedTwice() throws {
        var options = ValidationOptions.default
        options.messageStructureSeverity = .error
        let message = try Parser().parse(Self.wire("ADT^A01^ADT_A01", [Self.evn, "QQQ|1", Self.pid, Self.pv1]))
        let issues = Validator(options: options).validate(message).issues
        #expect(issues.filter(\.code.isMessageStructure).isEmpty)
        #expect(issues.filter { $0.code == .segmentNotInVersionGrammar }.count == 1)
    }

    // MARK: - ORU_R01 and ACK

    @Test("ORU_R01 fixture oru_r01_chemistry.hl7 conforms")
    func oruFixture() throws {
        #expect(try fixtureIssues("oru_r01_chemistry.hl7").isEmpty)
    }

    @Test("ORU_R01 with ORC but no OBR: OBR missing in ORDER_OBSERVATION, at OBX[1]")
    func oruMissingOBR() throws {
        let issues = try structureIssues(Self.wire("ORU^R01^ORU_R01", [Self.pid, "ORC|NW", "OBX|1|NM|GLU^Glucose||5.4"]))
        #expect(issues.map(\.code) == [.messageStructureSegmentMissing(structure: "ORU_R01", segmentID: "OBR", group: "ORDER_OBSERVATION")])
        #expect(issues.first?.location.pathDescription == "OBX[1]")
    }

    @Test("ACK with no MSA: MSA missing, anchored on MSH")
    func ackMissingMSA() throws {
        let issues = try structureIssues(Self.wire("ACK^A01^ACK", []))
        #expect(issues.map(\.code) == [.messageStructureSegmentMissing(structure: "ACK", segmentID: "MSA", group: nil)])
        #expect(issues.first?.location.pathDescription == "MSH[1]")
    }

    @Test("ACK fixture ack_application_accept.hl7 conforms")
    func ackFixture() throws {
        #expect(try fixtureIssues("ack_application_accept.hl7").isEmpty)
    }

    // MARK: - Resolution

    @Test("Two-component MSH-9 resolves through the trigger (ADT^A01 -> ADT_A01)")
    func resolvesFromTrigger() throws {
        let issues = try structureIssues(Self.wire("ADT^A01", [Self.pid, Self.pv1]))
        #expect(issues.map(\.code) == [.messageStructureSegmentMissing(structure: "ADT_A01", segmentID: "EVN", group: nil)])
    }

    @Test("MSH-9.3 naming a structure the trigger does not map to: the mismatch alone, no body match")
    func declaredForAnotherTrigger() throws {
        let issues = try structureIssues(Self.wire("ADT^A02^ADT_A01", [Self.pid]), severity: .warning)
        #expect(issues.map(\.code) == [.messageStructureMismatch(declared: "ADT_A01", trigger: "ADT^A02")])
        #expect(issues.first?.location.pathDescription == "MSH[1]-9~1.3")
        #expect(issues.first?.severity == .warning)
    }

    // P8b-9: MFN_M01 is registered as not modelled (CH08 8.4.1 prints a master file template;
    // PGL_PC6, the example until S3-3, and MFN_M03, until S4-1, are modelled since).
    @Test("An unmodelled structure is an info issue, never a silent pass")
    func notModelledStructure() throws {
        let issues = try structureIssues(Self.wire("MFN^M01^MFN_M01", []))
        #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: "MFN_M01")])
        #expect(issues.first?.severity == .info)
        #expect(issues.first?.location.pathDescription == "MSH[1]-9")
        #expect(issues.first?.message.contains("8.4.1") == true)
    }

    @Test("An unmodelled two-component MSH-9 reports the trigger")
    func notModelledTrigger() throws {
        #expect(try structureIssues(Self.wire("MFN^M01", [])).map(\.code) == [.messageStructureNotModelled(structure: "MFN^M01")])
    }

    // ADR-019 lookup rule 1: v2.5.1 is complete (P8b-9), so an MSH-9.3 ID that
    // is neither loaded nor registered as not modelled is a mismatch, with no
    // body match; on an incomplete version it stays info (synthetic tests below).
    @Test("ADT^A04^ADT_A04 on the complete v2.5.1: the mismatch alone, no body match (rule 1)")
    func a04DeclaredWrongly() throws {
        let issues = try structureIssues(Self.wire("ADT^A04^ADT_A04", [Self.pid]))
        #expect(issues.map(\.code) == [.messageStructureMismatch(declared: "ADT_A04", trigger: "ADT^A04")])
        #expect(issues.first?.severity == .error)
        #expect(issues.first?.message.contains("whose structures are all modelled") == true)
        // Unchanged by the flip: ADT^A01 and ORU^R01 resolve and match as before.
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A04", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ORU^R01^ORU_R01", [Self.pid, "OBR|1", "OBX|1"])).isEmpty)
    }

    // ADR-019 lookup rule 1 on v2.6 (P8b-10): complete, so an unknown MSH-9.3 ID is a
    // mismatch with no body match; a registered one is info with its reason; ADT^A01 and
    // ORU^R01 resolve and match as on v2.5.1.
    @Test("v2.6 complete (P8b-10): an unknown MSH-9.3 is a mismatch, a registered one info, ADT^A01 and ORU^R01 unchanged")
    func v26RuleOne() throws {
        let unknown = try structureIssues(Self.wire("ADT^A04^ADT_A04", version: "2.6", [Self.pid]))
        #expect(unknown.map(\.code) == [.messageStructureMismatch(declared: "ADT_A04", trigger: "ADT^A04")])
        #expect(unknown.first?.severity == .error)
        #expect(unknown.first?.message.contains("whose structures are all modelled") == true, "\(unknown.map(\.message))")
        let registered = try structureIssues(Self.wire("QBP^Q13^QBP_Q13", version: "2.6", ["QPD|1", "RCP|I"]))
        #expect(registered.map(\.code) == [.messageStructureNotModelled(structure: "QBP_Q13")])
        #expect(registered.first?.severity == .info)
        #expect(registered.first?.message.contains("query template") == true, "\(registered.map(\.message))")
        let placeholder = try structureIssues(Self.wire("MFN^M01", version: "2.6", []))
        #expect(placeholder.map(\.code) == [.messageStructureNotModelled(structure: "MFN^M01")])
        #expect(MessageStructureTable.isComplete(.v2_6))
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.6", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A04", version: "2.6", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ORU^R01^ORU_R01", version: "2.6", [Self.pid, "OBR|1", "OBX|1"])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.6", [Self.pid, Self.pv1])).map(\.code)
                == [.messageStructureSegmentMissing(structure: "ADT_A01", segmentID: "EVN", group: nil)])
    }

    // ADR-019 lookup rule 1 on v2.8.2 (P8b-11): complete, so an unknown MSH-9.3 ID is a
    // mismatch (the CH02 examples' ADT^A04^ADT_A04 is a genuine example defect); registered
    // IDs (a template, a Table 0354 row marked Deprecated; UDM_Q05 is modelled since S2-2) are
    // info with their reason; a Z trigger declaring a printed structure is matched; ADT^A01
    // and ORU^R01 resolve and match as on v2.5.1 and v2.6.
    @Test("v2.8.2 complete (P8b-11): an unknown MSH-9.3 is a mismatch, a registered one info, ADT^A01 and ORU^R01 unchanged")
    func v282RuleOne() throws {
        #expect(MessageStructureTable.isComplete(.v2_8_2))
        let unknown = try structureIssues(Self.wire("ADT^A04^ADT_A04", version: "2.8.2", [Self.evn, Self.pid, Self.pv1]))
        #expect(unknown.map(\.code) == [.messageStructureMismatch(declared: "ADT_A04", trigger: "ADT^A04")])
        #expect(unknown.first?.severity == .error)
        #expect(unknown.first?.message.contains("whose structures are all modelled") == true, "\(unknown.map(\.message))")
        for (msh9, id, text) in [("QBP^Q11^QBP_Q11", "QBP_Q11", "query template"),
                                 ("ORM^O01^ORM_O01", "ORM_O01", "marks it Deprecated")] {
            let issues = try structureIssues(Self.wire(msh9, version: "2.8.2", ["QPD|1", "RCP|I"]))
            #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: id)], "\(msh9): \(issues.map(\.message))")
            #expect(issues.first?.severity == .info)
            #expect(issues.first?.message.contains(text) == true, "\(msh9): \(issues.map(\.message))")
        }
        let zBody = ["MSA|AA|1", "QAK|1|OK", "QPD|Z84", "PID|1"]
        #expect(try structureIssues(Self.wire("RSP^Z84^RSP_K23", version: "2.8.2", zBody)).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.8.2", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A04", version: "2.8.2", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ORU^R01^ORU_R01", version: "2.8.2", [Self.pid, "OBR|1", "OBX|1"])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.8.2", [Self.pid, Self.pv1])).map(\.code)
                == [.messageStructureSegmentMissing(structure: "ADT_A01", segmentID: "EVN", group: nil)])
    }

    // ADR-018: a 2.8 wire message reads through the v2.8.2 grammar (Version.grammarVersion),
    // so it is checked against the v2.8.2 structures and v2.8.2's completeness.
    @Test("A 2.8 wire message is checked against the v2.8.2 structures (grammarVersion)")
    func v28WireUsesV282() throws {
        #expect(MessageStructureTable.isComplete(.v2_8))
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.8", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.8", [Self.pid, Self.pv1])).map(\.code)
                == [.messageStructureSegmentMissing(structure: "ADT_A01", segmentID: "EVN", group: nil)])
        let unknown = try structureIssues(Self.wire("ADT^A04^ADT_A04", version: "2.8", [Self.evn, Self.pid, Self.pv1]))
        #expect(unknown.map(\.code) == [.messageStructureMismatch(declared: "ADT_A04", trigger: "ADT^A04")])
        let orl = try structureIssues(Self.wire("ORL^O22^ORL_O41", version: "2.8", ["MSA|AA|1", "ORC|OK"]))
        #expect(orl.isEmpty, "\(orl.map(\.message))")
    }

    // P8b-11 fix-round ruling: a structure accepts every trigger Table 0354 of its version
    // maps to it. v2.8.2 Table 0354 maps M01 to M11 to MFK_M01; CH08 8.8.2 marks M03
    // withdrawn, the table still maps it, and no caption prints MFK^M03. The
    // spec's own CH08 and CH02 examples send MFK^M03^MFK_M01: matched, with or without MSH-9.3.
    @Test("v2.8.2 MFK^M03^MFK_M01 (a Table 0354 trigger no caption prints) is matched, not a mismatch")
    func tableTriggerAccepted() throws {
        let body = ["MSA|AA|1", "MFI|OMA", "MFA|MUP"]
        #expect(try structureIssues(Self.wire("MFK^M03^MFK_M01", version: "2.8.2", body)).isEmpty)
        #expect(try structureIssues(Self.wire("MFK^M03", version: "2.8.2", body)).isEmpty)
        let noMFI = try structureIssues(Self.wire("MFK^M03^MFK_M01", version: "2.8.2", ["MSA|AA|1", "MFA|MUP"]))
        #expect(noMFI.map(\.code) == [.messageStructureSegmentMissing(structure: "MFK_M01", segmentID: "MFI", group: nil)],
                "\(noMFI.map(\.message))")
        let structure = try #require(MessageStructureTable.structure("MFK_M01", version: .v2_8_2))
        #expect(structure.triggers.contains("MFK^M03") && structure.citation.contains("Table 0354"))
    }

    // v2.8.2 CH04 prints ORL^O22 under ORL_O22 (4.4.7.1, patient required) and ORL_O41
    // (4.4.7.2, patient optional), a declared shared trigger: without MSH-9.3 the trigger is
    // ambiguous (not modelled, naming both); with it, the named structure is matched.
    @Test("v2.8.2 ORL^O22 is ambiguous without MSH-9.3 and matched against ORL_O41 or ORL_O22 with it")
    func orlSharedTriggerV282() throws {
        let bare = try structureIssues(Self.wire("ORL^O22", version: "2.8.2", ["MSA|AA|1"]))
        #expect(bare.map(\.code) == [.messageStructureNotModelled(structure: "ORL^O22")])
        #expect(bare.first?.message.contains("ORL_O22 and ORL_O41") == true, "\(bare.map(\.message))")
        let noPatient = ["MSA|AA|1", "ORC|OK"]
        #expect(try structureIssues(Self.wire("ORL^O22^ORL_O41", version: "2.8.2", noPatient)).isEmpty)
        // ORL_O22 requires PID first in RESPONSE: the same body is a finding there.
        #expect(try !structureIssues(Self.wire("ORL^O22^ORL_O22", version: "2.8.2", noPatient)).isEmpty)
    }

    // P8b-10 corpus misfires fixed: a locally defined message (a Z trigger, or a Z
    // structure for a trigger the version prints under no structure) is not modelled,
    // never a mismatch; a Z structure for a printed trigger stays a mismatch; the CH08
    // 8.4.3 acknowledgment MFK^M14^MFK_M01 is read (only the MFN_Znn template is excluded).
    @Test("Complete v2.6: a locally defined message is info, not a mismatch; MFK^M14^MFK_M01 is modelled")
    func locallyDefinedOnCompleteVersion() throws {
        for msh9 in ["QBP^Z73^QBP_Z73", "RTB^Z74^RTB_Z74", "MFN^M14^MFN_Z99"] {
            let issues = try structureIssues(Self.wire(msh9, version: "2.6", ["MFI|1"]))
            #expect(issues.count == 1 && issues.first?.severity == .info, "\(msh9): \(issues.map(\.message))")
            #expect(issues.first?.message.contains("locally defined") == true, "\(msh9): \(issues.map(\.message))")
        }
        let printed = try structureIssues(Self.wire("ADT^A01^ADT_Z99", version: "2.6", [Self.evn, Self.pid, Self.pv1]))
        #expect(printed.map(\.code) == [.messageStructureMismatch(declared: "ADT_Z99", trigger: "ADT^A01")])
        #expect(try structureIssues(Self.wire("MFK^M14^MFK_M01", version: "2.6", ["MSA|AA|1", "MFI|1"])).isEmpty)
        #expect(try structureIssues(Self.wire("MFK^M14^MFK_M01", version: "2.5.1", ["MSA|AA|1", "MFI|1"])).isEmpty)
    }

    // P8b-10 review: a locally defined (Z) trigger may declare a printed structure (CH02
    // reserves Z events for local definition; CH05 prints RSP^Z84^RSP_K11 and similar).
    // A loaded ID: no mismatch, the body is matched. A registered ID: info with its reason.
    // A non-Z trigger the structure does not print, and a Z structure for a printed trigger,
    // stay mismatches.
    @Test("Complete v2.6: a Z trigger declaring a printed structure is matched (loaded) or info (registered)")
    func localTriggerDeclaringPrintedStructure() throws {
        let body = ["MSA|AA|1", "QAK|1|OK", "QPD|Z84", "PID|1"]
        #expect(try structureIssues(Self.wire("RSP^Z84^RSP_K23", version: "2.6", body)).isEmpty)
        let noMSA = try structureIssues(Self.wire("RSP^Z84^RSP_K23", version: "2.6", Array(body.dropFirst())))
        #expect(noMSA.map(\.code) == [.messageStructureSegmentMissing(structure: "RSP_K23", segmentID: "MSA", group: nil)],
                "\(noMSA.map(\.message))")
        for (msh9, id) in [("QBP^Z73^QBP_Q13", "QBP_Q13"), ("RSP^Z84^RSP_K11", "RSP_K11")] {
            let issues = try structureIssues(Self.wire(msh9, version: "2.6", ["QPD|Z73", "RCP|I"]))
            #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: id)], "\(msh9): \(issues.map(\.message))")
            #expect(issues.first?.severity == .info)
            #expect(issues.first?.message.contains("query template") == true, "\(msh9): \(issues.map(\.message))")
        }
        let wrong = try structureIssues(Self.wire("ADT^A02^ADT_A01", version: "2.6", [Self.evn, Self.pid, Self.pv1]))
        #expect(wrong.map(\.code) == [.messageStructureMismatch(declared: "ADT_A01", trigger: "ADT^A02")])
        let zID = try structureIssues(Self.wire("ADT^A01^ADT_Z99", version: "2.6", [Self.evn, Self.pid, Self.pv1]))
        #expect(zID.map(\.code) == [.messageStructureMismatch(declared: "ADT_Z99", trigger: "ADT^A01")])
    }

    // P8b-9: v2.5.1 is complete, so the near miss is a mismatch that names the loaded ID.
    @Test("An MSH-9.3 differing from a modelled ID only by case or whitespace: a mismatch on the complete v2.5.1, named as such",
          arguments: ["ADT_A01 ", "adt_a01"])
    func nearMissStructureID(declared: String) throws {
        let issues = try structureIssues(Self.wire("ADT^A01^\(declared)", [Self.pid]))
        #expect(issues.map(\.code) == [.messageStructureMismatch(declared: declared, trigger: "ADT^A01")])
        #expect(issues.first?.severity == .error)
        #expect(issues.first?.message.contains("it differs from ADT_A01 only by case or whitespace") == true,
                "\(issues.map(\.message))")
    }

    @Test("A two-component ACK resolves through ACK^* whatever the event")
    func ackTwoComponents() throws {
        #expect(try structureIssues(Self.wire("ACK^R01", ["MSA|AA|MSG00001"])).isEmpty)
        #expect(try structureIssues(Self.wire("ACK^R01^ACK", [])).map(\.code)
            == [.messageStructureSegmentMissing(structure: "ACK", segmentID: "MSA", group: nil)])
    }

    static func synthetic(_ id: String) -> MessageStructure {
        MessageStructure(id: id, version: "2.5.1", triggers: ["ZZZ^Z01"], citation: "synthetic",
                         elements: [.segment("MSH", min: 1, max: 1), .segment("PID", min: 1, max: 1)])
    }

    @Test("A trigger printed under two loaded structures is ambiguous: not modelled, naming both (B6)")
    func ambiguousTrigger() throws {
        let table = ["ZZZ_Z01": Self.synthetic("ZZZ_Z01"), "ZZZ_Z02": Self.synthetic("ZZZ_Z02")]
        let message = try Parser().parse(Self.wire("ZZZ^Z01", [Self.pid]))
        let resolved = Validator().resolveStructure(message, severity: .error, structures: table)
        #expect(resolved.structure == nil)
        #expect(resolved.issues.map(\.code) == [.messageStructureNotModelled(structure: "ZZZ^Z01")])
        #expect(resolved.issues.first?.message.contains("ambiguous") == true)
        #expect(resolved.issues.first?.message.contains("ZZZ_Z01 and ZZZ_Z02") == true)
        #expect(resolved.issues.first?.message.contains("no v2.5.1 abstract message syntax") == false)

        let declared = try Parser().parse(Self.wire("ZZZ^Z01^ZZZ_Z02", [Self.pid]))
        let named = Validator().resolveStructure(declared, severity: .error, structures: table)
        #expect(named.structure?.id == "ZZZ_Z02")
        #expect(named.issues.isEmpty)
    }

    // P8b-9: a declared shared trigger (overrides.json sharedTriggers) whose other
    // structure is registered as not modelled (v2.5.1 MFR^M04 under MFR_M01 and MFR_M04).
    @Test("A trigger shared with a registered not-modelled structure is ambiguous without MSH-9.3 (rule 2)")
    func ambiguousWithRegisteredGap() throws {
        let table = ["ZZZ_Z01": Self.synthetic("ZZZ_Z01")]
        let gaps = ["ZZZ_Z00": NotModelledStructure(triggers: ["ZZZ^Z00", "ZZZ^Z01"], reason: "a template (synthetic)")]
        let message = try Parser().parse(Self.wire("ZZZ^Z01", [Self.pid]))
        let resolved = Validator().resolveStructure(message, severity: .error, structures: table, complete: [.v2_5_1], gaps: gaps)
        #expect(resolved.structure == nil)
        #expect(resolved.issues.map(\.code) == [.messageStructureNotModelled(structure: "ZZZ^Z01")])
        #expect(resolved.issues.first?.severity == .info)
        #expect(resolved.issues.first?.message.contains("ambiguous, printed under ZZZ_Z00 and ZZZ_Z01") == true,
                "\(resolved.issues.map(\.message))")

        let declared = try Parser().parse(Self.wire("ZZZ^Z01^ZZZ_Z01", [Self.pid]))
        let named = Validator().resolveStructure(declared, severity: .error, structures: table, complete: [.v2_5_1], gaps: gaps)
        #expect(named.structure?.id == "ZZZ_Z01")
        #expect(named.issues.isEmpty)
    }

    // P8b-9 ruling: CH03 prints RSP_K21 twice with different syntax (3.3.56 for K21, one
    // QUERY_RESPONSE with QRI required; 3.3.57 for K22, repeating, QRI optional). The looser
    // 3.3.57 print is the structure, so the chapter's own K22 example (three responses) and a
    // compliant K21 response both match cleanly.
    @Test("RSP_K21 takes its looser print: the CH03 K22 example's shape and a K21 response match cleanly")
    func rspK22UnderK21() throws {
        let head = ["MSA|AA|8699", "QAK|7|OK|Q22^Find Candidates^HL7nnn", "QPD|Q22^Find Candidates^HL7nnn|7"]
        let k22 = head + [Self.pid, "QRI|95", Self.pid, "QRI|90", Self.pid, "QRI|85"]
        #expect(try structureIssues(Self.wire("RSP^K22^RSP_K21", k22)).isEmpty)
        let k21 = ["MSA|AA|8699", "QAK|7|OK|Q21^Get Person Demographics^HL7nnn", "QPD|Q21^Get Person Demographics^HL7nnn|7",
                   Self.pid, "QRI|100"]
        #expect(try structureIssues(Self.wire("RSP^K21^RSP_K21", k21)).isEmpty)
        let structure = try #require(MessageStructureTable.structure("RSP_K21", version: .v2_5_1))
        #expect(structure.citation.contains("3.3.56") && structure.citation.contains("3.3.57"))
    }

    // P8b-10 ruling, applied in P8b-11 as a union; per-trigger since S6-1 (ADR-019 S6): on v2.6
    // the two RSP_K21 prints are incomparable (3.3.56: one QUERY_RESPONSE with [{ARV}] and QRI
    // required; 3.3.57: repeating, QRI optional, no ARV), and each governs its own trigger.
    @Test("v2.6 RSP_K21: each of its two incomparable prints governs its own trigger (variantPrints)")
    func rspK21PerTriggerOnV26() throws {
        let head = ["MSA|AA|8699", "QAK|7|OK", "QPD|Q22^Find Candidates^HL7nnn|7"]
        let both = head + [Self.pid, "ARV|1", "QRI|95", Self.pid, "ARV|1", Self.pid]
        #expect(try !structureIssues(Self.wire("RSP^K21^RSP_K21", version: "2.6", both)).isEmpty)
        #expect(try !structureIssues(Self.wire("RSP^K22^RSP_K21", version: "2.6", both)).isEmpty)
        #expect(try structureIssues(Self.wire("RSP^K21^RSP_K21", version: "2.6", head + [Self.pid, "ARV|1", "QRI|95"])).isEmpty)
        #expect(try structureIssues(Self.wire("RSP^K22^RSP_K21", version: "2.6", head + [Self.pid, Self.pid, "QRI|95"])).isEmpty)
        let noPID = head + ["ARV|1", "QRI|95"]
        #expect(try !structureIssues(Self.wire("RSP^K21^RSP_K21", version: "2.6", noPID)).isEmpty)
        let structure = try #require(MessageStructureTable.structure("RSP_K21", version: .v2_6))
        #expect(structure.citation.contains("3.3.56") && structure.citation.contains("3.3.57")
                && structure.variants.map(\.triggers) == [["RSP^K21"]])
    }

    @Test("A registered not-modelled structure is info on a complete version, a mismatch only for a trigger it does not print")
    func registeredGapOnCompleteVersion() throws {
        let table = ["ZZZ_Z01": Self.synthetic("ZZZ_Z01")]
        let gaps = ["ZZZ_Z00": NotModelledStructure(triggers: ["ZZZ^Z00"], reason: "a template (synthetic)"),
                    "ZZZ_Z09": NotModelledStructure(triggers: [], reason: "Table 0354 only (synthetic)")]
        func resolve(_ msh9: String) throws -> [ValidationIssue] {
            let message = try Parser().parse(Self.wire(msh9, [Self.pid]))
            return Validator().resolveStructure(message, severity: .error, structures: table, complete: [.v2_5_1], gaps: gaps).issues
        }
        let byID = try resolve("ZZZ^Z00^ZZZ_Z00")
        #expect(byID.map(\.code) == [.messageStructureNotModelled(structure: "ZZZ_Z00")])
        #expect(byID.first?.severity == .info)
        #expect(byID.first?.message.contains("a template (synthetic)") == true)
        let byTrigger = try resolve("ZZZ^Z00")
        #expect(byTrigger.map(\.code) == [.messageStructureNotModelled(structure: "ZZZ^Z00")])
        #expect(byTrigger.first?.message.contains("under ZZZ_Z00, which is not modelled: a template (synthetic)") == true)
        let tableOnly = try resolve("ZZZ^Z01^ZZZ_Z09")
        #expect(tableOnly.map(\.code) == [.messageStructureNotModelled(structure: "ZZZ_Z09")])
        let wrongEvent = try resolve("ZZZ^Z01^ZZZ_Z00")
        #expect(wrongEvent.map(\.code) == [.messageStructureMismatch(declared: "ZZZ_Z00", trigger: "ZZZ^Z01")])
        #expect(wrongEvent.first?.severity == .error)
    }

    // P8b-1: lookup rule 1's complete-version branch, proven on a synthetic
    // complete version (no version is complete yet).
    @Test("Rule 1: an MSH-9.3 naming no loaded structure is a mismatch on a complete version, info otherwise")
    func unknownIDOnCompleteVersion() throws {
        let table = ["ZZZ_Z01": Self.synthetic("ZZZ_Z01")]
        let message = try Parser().parse(Self.wire("ZZZ^Z01^ZZZ_Z99", [Self.pid]))
        let complete = Validator().resolveStructure(message, severity: .error, structures: table, complete: [.v2_5_1])
        #expect(complete.structure == nil)
        #expect(complete.issues.map(\.code) == [.messageStructureMismatch(declared: "ZZZ_Z99", trigger: "ZZZ^Z01")])
        #expect(complete.issues.first?.severity == .error)

        let incomplete = Validator().resolveStructure(message, severity: .error, structures: table, complete: [])
        #expect(incomplete.issues.map(\.code) == [.messageStructureNotModelled(structure: "ZZZ_Z99")])
        #expect(incomplete.issues.first?.severity == .info)

        let otherComplete = Validator().resolveStructure(message, severity: .error, structures: table, complete: [.v2_6])
        #expect(otherComplete.issues.map(\.code) == [.messageStructureNotModelled(structure: "ZZZ_Z99")])
    }

    @Test("Rule 1 on a complete version: an ID differing only by case is a mismatch, naming the modelled ID")
    func nearMissOnCompleteVersion() throws {
        let table = ["ZZZ_Z01": Self.synthetic("ZZZ_Z01")]
        let message = try Parser().parse(Self.wire("ZZZ^Z01^zzz_z01", [Self.pid]))
        let resolved = Validator().resolveStructure(message, severity: .warning, structures: table, complete: [.v2_5_1])
        #expect(resolved.issues.map(\.code) == [.messageStructureMismatch(declared: "zzz_z01", trigger: "ZZZ^Z01")])
        #expect(resolved.issues.first?.severity == .warning)
        #expect(resolved.issues.first?.message.contains("ZZZ_Z01") == true, "\(resolved.issues.map(\.message))")
    }

    @Test("A 2.8 message on a complete v2.8.2 uses rule 1 (pre-flight C3)")
    func substitutedVersionUsesRuleOne() throws {
        let table = ["ZZZ_Z01": Self.synthetic("ZZZ_Z01")]
        let message = try Parser().parse(Self.wire("ZZZ^Z01^ZZZ_Z99", version: "2.8", [Self.pid]))
        #expect(message.version.grammarVersion == .v2_8_2)
        let resolved = Validator().resolveStructure(message, severity: .error, structures: table, complete: [.v2_8_2])
        #expect(resolved.issues.map(\.code) == [.messageStructureMismatch(declared: "ZZZ_Z99", trigger: "ZZZ^Z01")])
        let known = try Parser().parse(Self.wire("ZZZ^Z01^ZZZ_Z01", version: "2.8", [Self.pid]))
        #expect(Validator().resolveStructure(known, severity: .error, structures: table, complete: [.v2_8_2]).structure?.id == "ZZZ_Z01")
    }

    @Test("Default: v2.5.1 is complete (P8b-9), so an unknown MSH-9.3 on v2.5.1 is a mismatch")
    func defaultCompletenessUnchanged() throws {
        let issues = try structureIssues(Self.wire("ADT^A01^ADT_Z99", [Self.evn, Self.pid, Self.pv1]))
        #expect(issues.map(\.code) == [.messageStructureMismatch(declared: "ADT_Z99", trigger: "ADT^A01")])
    }

    @Test("ADT^A02^ADT_A01 contradicts v2.5.1 (ADT_A01 is printed for A01, A04, A08, A13 only)")
    func a02UnderA01() throws {
        let issues = try structureIssues(Self.wire("ADT^A02^ADT_A01", [Self.evn, Self.pid, Self.pv1]))
        #expect(issues.map(\.code) == [.messageStructureMismatch(declared: "ADT_A01", trigger: "ADT^A02")])
    }

    @Test("ADT^A08^ADT_A01 agrees with the print")
    func a08UnderA01() throws {
        #expect(try structureIssues(Self.wire("ADT^A08^ADT_A01", [Self.evn, Self.pid, Self.pv1])).isEmpty)
    }

    @Test("MSH-9 of just ACK resolves to the ACK structure (event varies)")
    func ackCodeOnly() throws {
        #expect(try structureIssues(Self.wire("ACK", ["MSA|AA|MSG00001"])).isEmpty)
    }

    @Test("ADT^A01^ACK: ACK^* accepts only message code ACK, so the mismatch alone")
    func ackStructureUnderADT() throws {
        let issues = try structureIssues(Self.wire("ADT^A01^ACK", [Self.evn, Self.pid, Self.pv1]), severity: .warning)
        #expect(issues.map(\.code) == [.messageStructureMismatch(declared: "ACK", trigger: "ADT^A01")])
        #expect(issues.first?.severity == .warning)
    }

    // P8b-9: ADT_A02 is modelled from CH03 3.3.2.
    @Test("A valid ADT^A02^ADT_A02 gets no structure issue")
    func a02UnderA02() throws {
        #expect(try structureIssues(Self.wire("ADT^A02^ADT_A02", [Self.evn, Self.pid, Self.pv1]), severity: .warning).isEmpty)
    }

    // MARK: - Version rule

    // Every version has structure data since P8b-15; the empty table is the synthetic seam's. On
    // v2.3 the issue names the trigger, never MSH-9.3 (lookup rule 3).
    @Test("A recognised version with no structure data is an info issue; on v2.3 it names MSH-9.1^9.2")
    func notModelledVersion() throws {
        for (version, named) in [("2.5.1", "ADT_A01"), ("2.3", "ADT^A01")] {
            let message = try Parser().parse(Self.wire("ADT^A01^ADT_A01", version: version, [Self.evn, Self.pid, Self.pv1]))
            let resolved = Validator().resolveStructure(message, severity: .error, structures: [:], complete: [], gaps: [:])
            #expect(resolved.structure == nil)
            #expect(resolved.issues.map(\.code) == [.messageStructureNotModelled(structure: named)], "\(version)")
            #expect(resolved.issues.first?.severity == .info)
        }
    }

    // ADR-019 lookup rule 1 on v2.3.1 (P8b-14): complete, so an unknown MSH-9.3 ID is a mismatch,
    // including a structure ID Table 0354 v2.3.1 lists only through a misprint (PIN_107, read as
    // PIN_I07 through a cited erratum); registered IDs (a CH12 placeholder, a Table 0354 row with
    // no print, the CH04 order-detail placeholder) are info with their reason; ADT^A04 (Table 0354:
    // ADT_A01) and ORU^R01 resolve and match; a Z trigger declaring a printed structure is matched.
    @Test("v2.3.1 complete (P8b-14): an unknown MSH-9.3 is a mismatch, a registered one info, ADT^A04 and ORU^R01 matched")
    func v231RuleOne() throws {
        #expect(MessageStructureTable.isComplete(.v2_3_1))
        let unknown = try structureIssues(Self.wire("ADT^A04^ADT_A04", version: "2.3.1", [Self.evn, Self.pid, Self.pv1]))
        #expect(unknown.map(\.code) == [.messageStructureMismatch(declared: "ADT_A04", trigger: "ADT^A04")])
        #expect(unknown.first?.severity == .error)
        let misprint = try structureIssues(Self.wire("PIN^I07^PIN_107", version: "2.3.1", ["PRD|1", "PID|1", "IN1|1"]))
        // The literally printed Table 0354 misprint is registered (P8b-final ruling F-I1): info.
        #expect(misprint.map(\.code) == [.messageStructureNotModelled(structure: "PIN_107")])
        #expect(try structureIssues(Self.wire("PIN^I07^PIN_I07", version: "2.3.1", ["PRD|1", "PID|1", "IN1|1"])).isEmpty)
        // PPR_PC1 and ORM_O01, here until S3-3, are modelled with the open slot since.
        for (msh9, id, text) in [("ORU^W01^ORU_W01", "ORU_W01", "Table 0354 only"),
                                 ("MFN^M02^MFN_M02", "MFN_M02", "MFN^M01-M06")] {
            let issues = try structureIssues(Self.wire(msh9, version: "2.3.1", ["MFI|1", "PID|1"]))
            #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: id)], "\(msh9): \(issues.map(\.message))")
            #expect(issues.first?.message.contains(text) == true, "\(msh9): \(issues.map(\.message))")
        }
        #expect(try structureIssues(Self.wire("ADT^A04", version: "2.3.1", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ORU^R01^ORU_R01", version: "2.3.1", [Self.pid, "OBR|1", "OBX|1"])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^Z99^ADT_A01", version: "2.3.1", [Self.evn, Self.pid, Self.pv1])).isEmpty)
    }

    // ADR-019 lookup rule 1 on v2.4 (P8b-13): complete, so an unknown MSH-9.3 ID is a mismatch;
    // registered IDs (a template, a CH12 placeholder, a Table 0354 row with no print, a 'see
    // Chapter 5' caption) are info with their reason; a Z trigger declaring a printed structure is
    // matched; ADT^A01 (V24-A01: PV1 required, CH03 3.3.1) and ORU^R01 resolve and match; ORM^O01's
    // order-detail choice takes any one alternative.
    @Test("v2.4 complete (P8b-13): an unknown MSH-9.3 is a mismatch, a registered one info, ADT^A01, ORU^R01 and ORM^O01 matched")
    func v24RuleOne() throws {
        #expect(MessageStructureTable.isComplete(.v2_4))
        let unknown = try structureIssues(Self.wire("ADT^A04^ADT_A04", version: "2.4", [Self.evn, Self.pid, Self.pv1]))
        #expect(unknown.map(\.code) == [.messageStructureMismatch(declared: "ADT_A04", trigger: "ADT^A04")])
        #expect(unknown.first?.severity == .error)
        for (msh9, id, text) in [("QBP^Q11^QBP_Q11", "QBP_Q11", "query template"),
                                 ("MFN^M01^MFN_M01", "MFN_M01", "master file template"),
                                 ("ORU^W01^ORU_W01", "ORU_W01", "Table 0354 only"),
                                 ("DSR^P04^DSR_P04", "DSR_P04", "see Chapter 5")] {
            let issues = try structureIssues(Self.wire(msh9, version: "2.4", ["QPD|1", "RCP|I"]))
            #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: id)], "\(msh9): \(issues.map(\.message))")
            #expect(issues.first?.message.contains(text) == true, "\(msh9): \(issues.map(\.message))")
        }
        #expect(try structureIssues(Self.wire("RSP^Z84^RSP_K23", version: "2.4", ["MSA|AA|1", "QAK|1|OK", "QPD|Z84", "PID|1"])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.4", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A04", version: "2.4", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.4", [Self.evn, Self.pid])).map(\.code)
                == [.messageStructureSegmentMissing(structure: "ADT_A01", segmentID: "PV1", group: nil)])
        #expect(try structureIssues(Self.wire("ORU^R01^ORU_R01", version: "2.4", [Self.pid, "OBR|1", "OBX|1"])).isEmpty)
        for detail in ["OBR|1", "RXO|1", "ODS|1"] {
            #expect(try structureIssues(Self.wire("ORM^O01^ORM_O01", version: "2.4", [Self.pid, "ORC|NW", detail])).isEmpty, "\(detail)")
        }
        #expect(try !structureIssues(Self.wire("ORM^O01^ORM_O01", version: "2.4", [Self.pid, "ORC|NW", "OBR|1", "RXO|1"])).isEmpty)
    }

    @Test("An unresolved MSH-12 is not matched, only the info issue", arguments: ["2.8.1", "2.9.2"])
    func unresolvedVersion(_ version: String) throws {
        let issues = try structureIssues(Self.wire("ADT^A01^ADT_A01", version: version, [Self.pid]))
        #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: "ADT_A01")])
        #expect(issues.first?.severity == .info)
    }

    // ADR-019 lookup rule 1 on v2.7.1 (P8b-16): complete, so an unknown MSH-9.3 ID is a
    // mismatch; registered IDs (a template, a Table 0354 row marked Deprecated; UDM_Q05 and
    // RQC_I05, which print withdrawn segments, are modelled since S2-2) are info with their
    // reason; a Z trigger
    // declaring a printed structure is matched; ADT^A01 and ORU^R01 resolve and match as on
    // the other complete versions.
    @Test("v2.7.1 complete (P8b-16): an unknown MSH-9.3 is a mismatch, a registered one info, ADT^A01 and ORU^R01 unchanged")
    func v271RuleOne() throws {
        #expect(MessageStructureTable.isComplete(.v2_7_1))
        let unknown = try structureIssues(Self.wire("ADT^A04^ADT_A04", version: "2.7.1", [Self.evn, Self.pid, Self.pv1]))
        #expect(unknown.map(\.code) == [.messageStructureMismatch(declared: "ADT_A04", trigger: "ADT^A04")])
        #expect(unknown.first?.severity == .error)
        #expect(unknown.first?.message.contains("whose structures are all modelled") == true, "\(unknown.map(\.message))")
        for (msh9, id, text) in [("QBP^Q11^QBP_Q11", "QBP_Q11", "query template"),
                                 ("ORM^O01^ORM_O01", "ORM_O01", "marks it Deprecated")] {
            let issues = try structureIssues(Self.wire(msh9, version: "2.7.1", ["QPD|1", "RCP|I"]))
            #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: id)], "\(msh9): \(issues.map(\.message))")
            #expect(issues.first?.severity == .info)
            #expect(issues.first?.message.contains(text) == true, "\(msh9): \(issues.map(\.message))")
        }
        let zBody = ["MSA|AA|1", "QAK|1|OK", "QPD|Z84", "PID|1"]
        #expect(try structureIssues(Self.wire("RSP^Z84^RSP_K23", version: "2.7.1", zBody)).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.7.1", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A04", version: "2.7.1", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ORU^R01^ORU_R01", version: "2.7.1", [Self.pid, "OBR|1", "OBX|1"])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.7.1", [Self.pid, Self.pv1])).map(\.code)
                == [.messageStructureSegmentMissing(structure: "ADT_A01", segmentID: "EVN", group: nil)])
    }

    // ADR-018: a 2.7 wire message reads through the v2.7.1 grammar (Version.grammarVersion),
    // so it is checked against the v2.7.1 structures and v2.7.1's completeness.
    @Test("A 2.7 wire message is checked against the v2.7.1 structures (grammarVersion)")
    func v27WireUsesV271() throws {
        #expect(MessageStructureTable.isComplete(.v2_7))
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.7", [Self.evn, Self.pid, Self.pv1])).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.7", [Self.pid, Self.pv1])).map(\.code)
                == [.messageStructureSegmentMissing(structure: "ADT_A01", segmentID: "EVN", group: nil)])
        let unknown = try structureIssues(Self.wire("ADT^A04^ADT_A04", version: "2.7", [Self.evn, Self.pid, Self.pv1]))
        #expect(unknown.map(\.code) == [.messageStructureMismatch(declared: "ADT_A04", trigger: "ADT^A04")])
    }

    // P8b-11 fix round: Table 0354 maps RPI^I04 to RPI_I01 as well as the RPI_I04 that CH11
    // 11.3.4 prints (v2.5.1, v2.6, v2.7.1, v2.8.2), and the v2.5.1 table maps ADT^A12 to
    // ADT_A09 as well as the printed ADT_A12: declared shared triggers, so without MSH-9.3 the
    // trigger is ambiguous (info naming both); with MSH-9.3 the named structure is matched.
    @Test("RPI^I04 and v2.5.1 ADT^A12 are ambiguous without MSH-9.3 and resolve cleanly with it",
          arguments: ["2.5.1", "2.6", "2.7.1", "2.8.2"])
    func table0354SharedTriggers(_ version: String) throws {
        let rpi = ["MSA|AA|1", "PRD|RP", "PID|1"]
        let bare = try structureIssues(Self.wire("RPI^I04", version: version, rpi))
        #expect(bare.map(\.code) == [.messageStructureNotModelled(structure: "RPI^I04")], "\(version)")
        #expect(bare.first?.severity == .info)
        #expect(bare.first?.message.contains("RPI_I01 and RPI_I04") == true, "\(version): \(bare.map(\.message))")
        #expect(try structureIssues(Self.wire("RPI^I04^RPI_I04", version: version, rpi)).isEmpty, "\(version)")
        guard version == "2.5.1" else { return }
        let adt = [Self.evn, Self.pid, Self.pv1]
        let a12 = try structureIssues(Self.wire("ADT^A12", version: version, adt))
        #expect(a12.map(\.code) == [.messageStructureNotModelled(structure: "ADT^A12")])
        #expect(a12.first?.message.contains("ADT_A09 and ADT_A12") == true, "\(a12.map(\.message))")
        #expect(try structureIssues(Self.wire("ADT^A12^ADT_A12", version: version, adt)).isEmpty)
        #expect(try structureIssues(Self.wire("ADT^A12^ADT_A09", version: version, adt)).isEmpty)
    }

    @Test("An empty MSH-12 is not matched, only the info issue")
    func emptyVersion() throws {
        let issues = try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "", [Self.pid]))
        #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: "ADT_A01")])
    }

    @Test("A message whose version differs from the wire reading (versionOverride) is not matched")
    func overriddenVersion() throws {
        let parser = Parser(options: ParserOptions(versionOverride: .v2_5_1))
        let issues = try structureIssues(Self.wire("ADT^A01^ADT_A01", version: "2.4", [Self.pid]), parser: parser)
        #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: "ADT_A01")])
    }

    // MARK: - Fragments

    @Test("A populated MSH-14 marks a fragment: info issue, no body match")
    func continuationFragment() throws {
        let issues = try structureIssues(Self.wire("ADT^A01^ADT_A01", msh14: "CONT0001", [Self.pid]))
        #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: "ADT_A01")])
        #expect(issues.first?.severity == .info)
    }

    @Test("A last DSC the structure does not define marks a fragment")
    func dscFragment() throws {
        let issues = try structureIssues(Self.wire("ADT^A01^ADT_A01", [Self.evn, Self.pid, "DSC|CONT0001"]))
        #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: "ADT_A01")])
        let empty = try structureIssues(Self.wire("ADT^A01^ADT_A01", [Self.evn, Self.pid, Self.pv1, "DSC"]))
        #expect(empty.map(\.code) == [.messageStructureNotModelled(structure: "ADT_A01")])
    }

    @Test("ORU first fragment (PID then DSC with a continuation pointer): the info issue only")
    func oruFirstFragment() throws {
        let issues = try structureIssues(Self.wire("ORU^R01^ORU_R01", [Self.pid, "DSC|CP001|F"]))
        #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: "ORU_R01")])
        #expect(issues.first?.severity == .info)
    }

    @Test("A complete ORU ending in a DSC with an empty DSC-1 is matched as usual")
    func dscEmptyPointerMatched() throws {
        let body = [Self.pid, "OBR|1||F1|GLU^Glucose", "OBX|1|NM|GLU^Glucose||5.4", "DSC"]
        #expect(try structureIssues(Self.wire("ORU^R01^ORU_R01", body)).isEmpty)
        let missing = try structureIssues(Self.wire("ORU^R01^ORU_R01", [Self.pid, "DSC||F"]))
        #expect(missing.map(\.code) == [.messageStructureSegmentMissing(structure: "ORU_R01", segmentID: "OBR", group: "ORDER_OBSERVATION")])
    }

    @Test("A complete ORU ending in a DSC with a continuation pointer is not matched (the info issue only)")
    func dscPointerOnCompleteMessage() throws {
        let body = [Self.pid, "OBR|1||F1|GLU^Glucose", "OBX|1|NM|GLU^Glucose||5.4", "DSC|CP001", "ZIN|x"]
        #expect(try structureIssues(Self.wire("ORU^R01^ORU_R01", body)).map(\.code) == [.messageStructureNotModelled(structure: "ORU_R01")])
    }

    @Test("DSC-1 written with a trailing separator is populated, so the message is a fragment (#71)")
    func dscPointerTrailingSeparator() throws {
        let body = [Self.pid, "OBR|1||F1|GLU^Glucose", "OBX|1|NM|GLU^Glucose||5.4", "DSC|CP001^", "ZIN|x"]
        #expect(try structureIssues(Self.wire("ORU^R01^ORU_R01", body)).map(\.code) == [.messageStructureNotModelled(structure: "ORU_R01")])
    }

    @Test("An empty MSH-9 gets a clear info issue")
    func emptyMSH9() throws {
        let issues = try structureIssues(Self.wire("", [Self.pid]))
        #expect(issues.map(\.code) == [.messageStructureNotModelled(structure: "")])
        #expect(issues.first?.message.contains("MSH-9 is empty") == true)
        #expect(issues.first?.message.contains("for :") == false)
    }

    // MARK: - Lint

    /// `MSH {G: NTE [{Q: NTE OBX}]}`: fails the lint (Q's NTE against G's re-entry).
    private static let lintFailing: [StructureElement] = [
        .segment("MSH", min: 1, max: 1),
        .group("G", min: 1, max: nil, elements: [
            .segment("NTE", min: 1, max: 1),
            .group("Q", min: 0, max: nil, elements: [.segment("NTE", min: 1, max: 1), .segment("OBX", min: 1, max: 1)]),
        ]),
    ]

    @Test("A structure that fails the determinism lint is matched exactly, not reported as not modelled (P8b-12)")
    func lintFailureMatchedExactly() throws {
        #expect(!StructureMatcher.lint(Self.lintFailing).isDeterministic)
        let structure = MessageStructure(id: "ZZZ_Z01", version: "2.5.1", triggers: ["ZZZ^Z01"], citation: "synthetic", elements: Self.lintFailing)
        #expect(structure.requiresExactMatch)
        let good = try Parser().parse(Self.wire("ZZZ^Z01^ZZZ_Z01", ["NTE|1", "NTE|2", "OBX|1", "NTE|3", "NTE|4", "OBX|2"]))
        #expect(Validator().matchStructure(structure, message: good, severity: .error).isEmpty)
        let bad = try Parser().parse(Self.wire("ZZZ^Z01^ZZZ_Z01", ["NTE|1", "OBX|1"]))
        let issues = Validator().matchStructure(structure, message: bad, severity: .error)
        #expect(issues.map(\.code) == [.messageStructureSegmentUnexpected(structure: "ZZZ_Z01", segmentID: "OBX")])
        #expect(issues.first?.location == IssueLocation(segmentID: "OBX", segmentIndex: 1))
        let empty = try Parser().parse(Self.wire("ZZZ^Z01^ZZZ_Z01", []))
        #expect(Validator().matchStructure(structure, message: empty, severity: .error).map(\.code)
                == [.messageStructureSegmentMissing(structure: "ZZZ_Z01", segmentID: "NTE", group: "G")])
    }

    @Test("The Validator selects the matcher by the structure's flag and never lints a message")
    func selectionByFlag() throws {
        // The same lint-failing structure with the flag forced off goes through the one-pass
        // matcher, which rejects the valid message: the flag, not a per-message lint, decides.
        let forced = MessageStructure(id: "ZZZ_Z01", version: "2.5.1", triggers: ["ZZZ^Z01"], citation: "synthetic",
                                      requiresExactMatch: false, elements: Self.lintFailing)
        let good = try Parser().parse(Self.wire("ZZZ^Z01^ZZZ_Z01", ["NTE|1", "NTE|2", "OBX|1", "NTE|3", "NTE|4", "OBX|2"]))
        let issues = Validator().matchStructure(forced, message: good, severity: .error)
        #expect(!issues.isEmpty)
        #expect(!issues.contains { if case .messageStructureNotModelled = $0.code { return true } else { return false } })
    }
}
