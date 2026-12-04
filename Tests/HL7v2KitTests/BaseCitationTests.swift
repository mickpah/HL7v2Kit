// BaseCitationTests.swift
// #87, P17-3: every finding carries a citation. A base field finding cites its segment's attribute table in the
// version the message is validated against; a check whose message names a section cites that; a field of a
// caller's Z grammar cites the caller's grammar; anything else the version alone. Synthetic messages only.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Base findings carry citations (#87)")
struct BaseCitationTests {
    static func wire(_ version: String, _ rest: String = "PID|1\r") -> String {
        "MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||ORU^R01|MSG00001|P|\(version)\r" + rest
    }
    static func issues(_ wire: String, options: ValidationOptions = ValidationOptions()) throws -> [ValidationIssue] {
        Validator(options: options).validate(try Parser().parse(wire)).issues
    }

    @Test("The package's own section wording, read", arguments: [
        ("Segment ID 'PIDX' is not three characters (v2.5.1 section 2.5.2)", Version.v2_5_1, "2.5.2", nil as String?),
        ("is not defined by HL7 v2.9.1 (section 2.6)", .v2_9_1, "2.6", nil),
        ("differ (HL7 v2.4 §4.5.1; v2.8.2 §4.5.3)", .v2_4, "4.5.1", nil),
        ("x (HL7 v2.5.1 Chapter 3, section 3.3.19 QRY/ADR - Patient Query (Event A19), pp 3-27 to 3-28.)", .v2_5_1, "3.3.19", "3-27"),
        ("HL7 v2.7.1 Appendix A (p A-8) lists QRD as 'withdrawn'; CH05 section 5.10.2 (p 107)", .v2_7_1, "Appendix A", "A-8"),
        ("v2.7.1 Chapter 4A, section 4A.4.7 RXA, p 88", .v2_7_1, "4A.4.7", "88"),
        ("may add components (v2.5.1 sections 2.8.1 and 2.11.5 c)", .v2_5_1, "2.8.1", nil),
        ("v2.9 section 2.C.2.1, p 12", .v2_9, "2.C.2.1", "12"),
    ])
    func reading(_ text: String, _ version: Version, _ section: String, _ page: String?) {
        #expect(IssueCitation.hl7(reading: text) == IssueCitation(source: .hl7(version), section: section, page: page))
    }

    @Test("Wording with no version and section gives none")
    func readingNothing() {
        #expect(IssueCitation.hl7(reading: "Field PID-3 is required but empty") == nil)
        #expect(IssueCitation.hl7(reading: "see section 2.7") == nil)
    }

    @Test("A required field cites its segment's attribute table in the message's version", arguments: [
        ("2.4", Version.v2_4, "3.4.2", "3-63"), ("2.5.1", .v2_5_1, "3.4.2", "3-72"),
        ("2.7", .v2_7_1, "3.4.2", "59"), ("2.9.1", .v2_9_1, "3.4.2", "118"),
    ])
    func requiredField(_ declared: String, _ version: Version, _ section: String, _ page: String) throws {
        let missing = try Self.issues(Self.wire(declared)).filter {
            $0.code == .requiredFieldMissing && $0.location.segmentID == "PID"
        }
        #expect(!missing.isEmpty)
        #expect(missing.allSatisfy { $0.citation == IssueCitation(source: .hl7(version), section: section, page: page) },
                "\(missing.map { String(describing: $0.citation) })")
    }

    @Test("Length, table and repetition findings cite the attribute table too")
    func otherFieldFindings() throws {
        let long = String(repeating: "9", count: 300)
        let found = try Self.issues(Self.wire("2.5.1", "PID|1||123^^^HOSP^MR||DOE^JOHN||19800101|QQ\rOBX|1|ZZ|\(long)||x\r"))
            .filter { $0.location.fieldIndex != nil && $0.code != .requiredFieldMissing }
        #expect(!found.isEmpty)
        #expect(Set(found.map(\.location.segmentID)) == ["MSH", "PID", "OBX"])
        let tables = ["MSH": IssueCitation(source: .hl7(.v2_5_1), section: "2.15.9", page: "2-74"),
                      "PID": IssueCitation(source: .hl7(.v2_5_1), section: "3.4.2", page: "3-72"),
                      "OBX": IssueCitation(source: .hl7(.v2_5_1), section: "7.4.2", page: "7-42")]
        for issue in found { #expect(issue.citation == tables[issue.location.segmentID], "\(issue.message)") }
    }

    // The review's finding: a citation was read out of the message, which quotes the wire. Each value here is
    // shaped like the package's own wording; none may reach the citation.
    @Test("A wire value shaped like a citation does not become one")
    func wireValuesAreNotCitations() throws {
        let pid = "PID|1||123^^^HOSP^MR||DOE^JOHN\r"
        func citations(_ rest: String, version: String = "2.5.1", _ keep: (ValidationIssue) -> Bool) throws -> [IssueCitation?] {
            let found = try Self.issues(Self.wire(version, rest)).filter(keep).map(\.citation)
            #expect(!found.isEmpty, "\(rest)")
            return found
        }
        let obx = IssueCitation(source: .hl7(.v2_5_1), section: "7.4.2", page: "7-42")
        #expect(try citations(pid + "v2.4 §9.9|x\r") { $0.code == .segmentIDMalformed }
            .allSatisfy { $0 == IssueCitation(source: .hl7(.v2_5_1), section: "2.5.2") })
        #expect(try citations(pid + "OBX|1|v2.6 section 7|A||x\r") { $0.location.segmentID == "OBX" && $0.location.fieldIndex == 2 }
            .allSatisfy { $0 == obx })
        #expect(try citations(pid + "OBX|1|ST|A||x||||||v2.3.1 Appendix Z\r") { $0.location.segmentID == "OBX" && $0.location.fieldIndex == 11 }
            .allSatisfy { $0 == obx })
        #expect(try citations("PID|1||123^^^HOSP^MR||DOE\\v2.3 section 9.9\\^JOHN\r") { $0.code == .escapeSequenceUndefined }
            .allSatisfy { $0 == IssueCitation(source: .hl7(.v2_5_1), section: "2.7") })
        #expect(try citations("PID|1^v2.3 section 9.9||123^^^HOSP^MR||DOE^JOHN\r") { $0.code == .extraComponentsInPrimitiveField }
            .allSatisfy { $0 == IssueCitation(source: .hl7(.v2_5_1), section: "2.6.2") })
        let mismatch = try citations(pid + "ORC|RE|v2.3 section 9.9|F1\rOBR|1|P2|F1|GLU^Glucose\r", version: "2.8.2") {
            if case .pairedFieldMismatch = $0.code { return true } else { return false }
        }
        let obr = try #require(SegmentSections.printed("OBR", in: .v2_8_2))
        #expect(obr.section == "4.5.3")
        #expect(mismatch.allSatisfy { $0 == IssueCitation(source: .hl7(.v2_8_2), section: obr.section, page: obr.page) })
    }

    @Test("A version the package does not model, quoted from MSH-12, cites the version validated against and no section")
    func unrecognisedVersion() throws {
        let found = try Self.issues("MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||ORU^R01|MSG00001|P|v2.4 §3.3\rPID|1||1^^^H^MR||DOE^JOHN\r")
        let issue = try #require(found.first { if case .versionNotRecognised = $0.code { return true } else { return false } })
        #expect(issue.citation?.section == nil && issue.citation?.page == nil && issue.citation?.rules.isEmpty == true)
    }

    @Test("A field of a segment with no grammar at all does not cite a caller's grammar")
    func noGrammarNoCallerCitation() throws {
        // A character the declared set cannot encode is checked in every segment, defined or not.
        var builder = MessageBuilder(version: .v2_5_1, characterEncoding: .ascii)
        builder.msh(messageType: ("ADT", "A01"), messageControlID: "C1")
        builder.appendSegment(id: "QQQ", fields: [.scalar("Ren\u{E9}e")])
        builder.appendSegment(id: "ZZZ", fields: [.scalar("Ren\u{E9}e")])
        let message = try builder.build()
        let found = Validator().validate(message).issues.filter { ["QQQ", "ZZZ"].contains($0.location.segmentID) && $0.location.fieldIndex != nil }
        #expect(Set(found.map(\.location.segmentID)) == ["QQQ", "ZZZ"])
        #expect(found.allSatisfy { $0.citation == IssueCitation(source: .hl7(.v2_5_1)) }, "\(found.map { "\($0.message) \(String(describing: $0.citation))" })")
    }

    @Test("A caller's grammar scoped to a sender is cited only for that sender's messages")
    func scopedCallerGrammar() throws {
        func zpdFields(sender: String) throws -> [ValidationIssue] {
            var options = ValidationOptions()
            options.zSegmentGrammars = [ZSegmentGrammar(SegmentGrammar(segmentID: "ZPD", version: "2.5.1", fields: [
                FieldGrammar(index: 1, name: "Set ID", dataType: "SI", optionality: .required, repeatability: .single),
            ]), sendingApplications: [sender])]
            return try Self.issues(Self.wire("2.5.1", "PID|1||123^^^HOSP^MR||DOE^JOHN\rZPD||x\r"), options: options)
                .filter { $0.location.segmentID == "ZPD" && $0.location.fieldIndex != nil }
        }
        let own = try zpdFields(sender: "LAB")   // MSH-3 of Self.wire
        #expect(!own.isEmpty && own.allSatisfy { $0.citation == IssueCitation(source: .callerGrammar) })
        #expect(try zpdFields(sender: "OTHER").isEmpty)   // not this message's grammar: its fields are not checked
        // The lookup the citation uses honours the scope.
        var options = ValidationOptions()
        options.zSegmentGrammars = [ZSegmentGrammar(SegmentGrammar(segmentID: "ZPD", version: "2.5.1", fields: []),
                                                    sendingApplications: ["OTHER"])]
        let message = try Parser().parse(Self.wire("2.5.1", "PID|1\rZPD||x\r"))
        #expect(Validator(options: options).callerSegments(in: message).isEmpty)
        options.zSegmentGrammars = [ZSegmentGrammar(SegmentGrammar(segmentID: "ZPD", version: "2.5.1", fields: []),
                                                    sendingApplications: ["LAB"])]
        #expect(Validator(options: options).callerSegments(in: message) == ["ZPD"])
    }

    @Test("An undefined escape cites the escape section of the message's version", arguments: [
        ("2.5.1", Version.v2_5_1, "2.7"), ("2.4", .v2_4, "2.10"), ("2.9.1", .v2_9_1, "2.6"),
    ])
    func escapes(_ declared: String, _ version: Version, _ section: String) throws {
        let found = try Self.issues(Self.wire(declared, "PID|1||123^^^HOSP^MR||DOE\\Q\\^JOHN\r")).filter {
            $0.code == .escapeSequenceUndefined
        }
        #expect(!found.isEmpty)
        #expect(found.allSatisfy { $0.citation == IssueCitation(source: .hl7(version), section: section) })
    }

    @Test("A segment-level finding cites the version alone; a malformed ID the section its message names")
    func segmentLevel() throws {
        let found = try Self.issues(Self.wire("2.5.1", "PID|1||123^^^HOSP^MR||DOE^JOHN\rQQQ|1\rPIDX|1\r"))
        let unknown = try #require(found.first { $0.code == .segmentNotInVersionGrammar })
        #expect(unknown.citation == IssueCitation(source: .hl7(.v2_5_1)))
        let malformed = try #require(found.first { $0.location.segmentID == "PIDX" })
        #expect(malformed.citation == IssueCitation(source: .hl7(.v2_5_1), section: "2.5.2"))
    }

    @Test("A withdrawn segment cites Appendix A of the version that lists it")
    func withdrawn() throws {
        let found = try Self.issues(Self.wire("2.7.1", "PID|1||123^^^HOSP^MR||DOE^JOHN\rQRD|20260101\r"))
        let issue = try #require(found.first { $0.code == .segmentWithdrawnInVersion })
        #expect(issue.citation == IssueCitation(source: .hl7(.v2_7_1), section: "Appendix A", page: "A-8"))
    }

    @Test("Every withdrawn segment's citation reads to Appendix A and its page", arguments: Version.allCases)
    func everyWithdrawnCitation(_ version: Version) {
        for (segmentID, withdrawn) in MessageStructureTable.withdrawnSegments(for: version) {
            let citation = IssueCitation.hl7(reading: withdrawn.citation)
            #expect(citation?.source == .hl7(version.grammarVersion) && citation?.section == "Appendix A" && citation?.page != nil,
                    "\(version.rawValue) \(segmentID)")
        }
    }

    @Test("A field of a caller's Z grammar cites the caller's grammar")
    func callerGrammar() throws {
        var options = ValidationOptions()
        options.zSegmentGrammars = [ZSegmentGrammar(SegmentGrammar(segmentID: "ZPD", version: "2.5.1", fields: [
            FieldGrammar(index: 1, name: "Set ID", dataType: "SI", optionality: .required, repeatability: .single),
        ]))]
        let found = try Self.issues(Self.wire("2.5.1", "PID|1||123^^^HOSP^MR||DOE^JOHN\rZPD||x\r"), options: options)
            .filter { $0.location.segmentID == "ZPD" && $0.location.fieldIndex != nil }
        #expect(!found.isEmpty)
        #expect(found.allSatisfy { $0.citation == IssueCitation(source: .callerGrammar) }, "\(found.map(\.message))")
    }

    @Test("A structure finding cites the section and page its structure is printed on")
    func structure() throws {
        var options = ValidationOptions()
        options.messageStructureSeverity = .error
        let found = try Self.issues(Self.wire("2.5.1", "OBX|1|ST|A||x\r"), options: options).filter {
            if case .messageStructureSegmentMissing = $0.code { return true } else { return false }
        }
        let issue = try #require(found.first)
        #expect(issue.citation?.source == .hl7(.v2_5_1))
        #expect(issue.citation?.section?.hasPrefix("7.") == true && issue.citation?.page?.hasPrefix("7-") == true,
                "\(issue.message) \(String(describing: issue.citation))")
    }

    @Test("Every finding over every fixture, in both locales and with segments dropped, has a citation")
    func everyFixtureFinding() throws {
        var seen = 0
        var options = ValidationOptions()
        options.messageStructureSeverity = .warning
        for url in try FixtureCorpus.validFixtureURLs() + FixtureCorpus.malformedFixtureURLs() {
            guard let wire = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for variant in [wire] + ["PID", "OBR", "OBX"].map({ segment in
                wire.split(separator: "\r").filter { !$0.hasPrefix(segment) }.joined(separator: "\r") + "\r"
            }) {
                for locale in [HL7Locale.international, .auLocalisation] {
                    guard let message = try? Parser(locale: locale).parse(variant) else { continue }
                    for issue in Validator(options: options, locale: locale).validate(message).issues {
                        seen += 1
                        #expect(issue.citation != nil, "\(url.lastPathComponent) \(issue.message)")
                    }
                }
            }
        }
        #expect(seen > 100)
    }

    @Test("Every batch finding has a citation, and a count mismatch cites the trailer's table")
    func batch() throws {
        let message = "MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||ORU^R01|1|P|2.5.1\rPID|1\r"
        let wire = "FHS|^~\\&|LAB\rBHS|^~\\&|LAB\r" + message + "BTS|7\rFTS|9\r"
        // A batch's count mismatch is cited by its own version, not the file's first.
        let later = "MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||ORU^R01|2|P|2.4\rPID|1\r"
        let mixed = try BatchParser().parse("FHS|^~\\&|LAB\rBHS|^~\\&|LAB\r" + message + "BTS|1\rBHS|^~\\&|LAB\r" + later + "BTS|5\rFTS|2\r")
        let second = try #require(BatchValidator().validate(mixed).batchIssues.first {
            if case .batchCountMismatch = $0.code { return $0.location.segmentID == "BTS" } else { return false }
        })
        #expect(second.citation?.source == .hl7(.v2_4), "\(String(describing: second.citation))")
        // So is a batch header whose delimiters cannot be read.
        let unreadable = try BatchParser().parse("FHS|^~\\&|LAB\rBHS|^~\\&|LAB\r" + message + "BTS|1\rBHS|^^^^|LAB\r" + later + "BTS|1\rFTS|2\r")
        let header = try #require(BatchValidator().validate(unreadable).batchIssues.first {
            if case .batchEnvelopeMalformed = $0.code { return $0.location.segmentID == "BHS" } else { return false }
        })
        #expect(header.citation?.source == .hl7(.v2_4), "\(String(describing: header.citation))")
        for locale in [HL7Locale.international, .auLocalisation] {
            let report = BatchValidator(locale: locale).validate(try BatchParser().parse(wire))
            #expect(!report.batchIssues.isEmpty)
            #expect(report.batchIssues.allSatisfy { $0.citation != nil })
            let count = try #require(report.batchIssues.first { $0.location.segmentID == "BTS" && $0.location.fieldIndex == 1 })
            let printed = try #require(SegmentSections.printed("BTS", in: .v2_5_1))
            #expect(count.citation == IssueCitation(source: .hl7(.v2_5_1), section: printed.section, page: printed.page))
        }
        for url in try FixtureCorpus.batchFixtureURLs() {
            guard let file = try? BatchParser().parse(Data(contentsOf: url)) else { continue }
            let report = BatchValidator(locale: .auLocalisation).validate(file)
            #expect((report.batchIssues + report.messageReports.flatMap(\.issues)).allSatisfy { $0.citation != nil })
        }
    }
}
