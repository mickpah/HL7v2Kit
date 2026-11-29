// EffectiveDataTypeTests.swift
// DataTypeGrammarTable.effectiveDataType: the data type a field is read as, the printed type or
// the one its governing field names (#57). OBX-2 names OBX-5's (v2.5.1 section 7.4.2.2); MFE-5
// names each repetition of MFE-4's and MFA-6 each of MFA-5's (v2.5.1 sections 8.5.2.4, 8.5.3.5).

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Effective data type of a field")
struct EffectiveDataTypeTests {
    static func segment(_ line: String, version: Version) throws -> Segment {
        let message = try Parser().parse("MSH|^~\\&|A|B|C|D|20260101||ORU^R01|1|P|\(version.rawValue)\r\(line)\r")
        return message.segments[1]
    }

    static func read(_ line: String, field: Int, repetition: Int = 1, version: Version = .v2_5_1) throws -> String? {
        DataTypeGrammarTable.effectiveDataType(in: try segment(line, version: version), field: field,
                                               repetition: repetition, version: version)
    }

    @Test("OBX-5 is the type OBX-2 names; its grammar is that type's, and an unknown code is nil",
          arguments: [("NM", false), ("CE", true), ("CWE", true), ("ST", false), ("ED", true)])
    func observationValue(code: String, composite: Bool) throws {
        let type = try Self.read("OBX|1|\(code)|X||value", field: 5)
        #expect(type == code)
        #expect((DataTypeGrammarTable.grammar(code, version: .v2_5_1) != nil) == composite)
    }

    @Test("An OBX-2 that names no data type of the version gives nil")
    func unknownCodes() throws {
        #expect(try Self.read("OBX|1|ZZ|X||value", field: 5) == nil)
        #expect(try Self.read("OBX|1||X||value", field: 5) == nil)                 // empty
        #expect(try Self.read("OBX|1|CE^x|X||value", field: 5) == nil)             // not a single value
        #expect(try Self.read("OBX|1|nm|X||value", field: 5) == nil)               // case counts
        #expect(try Self.read("OBX|1|CWE|X||value", field: 5, version: .v2_3) == nil)   // v2.3 defines no CWE
        #expect(try Self.read("OBX|1|NM |X||1", field: 5, version: .v2_8_2) == nil)
        #expect(try Self.read("OBX|1|NM |X||1", field: 5, version: .v2_9) == "NM")     // v2.9 drops a trailing blank
    }

    @Test("A type the version defines is read though OBX-2's table does not list it (CSU on v2.7.1)")
    func definedButNotInTable0125() throws {
        #expect(HL7TableRegistry.table("0125", version: .v2_7_1)?.contains("CSU") == false)
        #expect(try Self.read("OBX|1|CSU|X||value", field: 5, version: .v2_7_1) == "CSU")
    }

    @Test("Every other field is its printed type")
    func printedType() throws {
        #expect(try Self.read("OBX|1|NM|X||1", field: 3) == "CE")
        #expect(try Self.read("PID|1||MRN", field: 5) == "XPN")
        #expect(try Self.read("OBX|1|NM|X||1", field: 99) == nil)                  // past the segment
        #expect(try Self.read("ZZZ|1", field: 1) == nil)                           // no grammar
    }

    @Test("Each repetition of MFE-4 is the type the same repetition of MFE-5 names")
    func masterFileEntry() throws {
        let mfe = "MFE|MAD|1|20260101|ROOM1^^^WARD~LAB^Laboratory|PL~CE"
        #expect(try Self.read(mfe, field: 4, repetition: 1) == "PL")
        #expect(try Self.read(mfe, field: 4, repetition: 2) == "CE")
        #expect(try Self.read(mfe, field: 4, repetition: 3) == nil)                // MFE-5 has no third
        // Table 0355 may be extended locally with other HL7 data types (v2.5.1 section 8.5.2.5).
        #expect(try Self.read("MFE|MAD|1|20260101|12345|CX", field: 4) == "CX")
        #expect(try Self.read("MFE|MAD|1|20260101|12345|ZZ", field: 4) == nil)
        // v2.3 prints MFE-4 as varying but has no MFE-5 to name its type.
        #expect(try Self.read("MFE|MAD|1|20260101|12345", field: 4, version: .v2_3) == nil)
    }

    @Test("MFA-5 is the type MFA-6 names; v2.4 prints it as CE")
    func masterFileAcknowledgment() throws {
        #expect(try Self.read("MFA|MAD|1|20260101|S^ok|12345|CE", field: 5) == "CE")
        #expect(try Self.read("MFA|MAD|1|20260101|S^ok|12345|CX", field: 5) == "CX")
        #expect(try Self.read("MFA|MAD|1|20260101|S^ok|12345|ZZ", field: 5, version: .v2_4) == "CE")
    }

    // MARK: - The validator reads the same type (ruling of 29 Nov 2026)

    static func issues(_ lines: String, version: Version, options: ValidationOptions = ValidationOptions(),
                       at segmentID: String, field: Int) throws -> [ValidationIssue] {
        let message = try Parser().parse("MSH|^~\\&|A|B|C|D|20260101||ORU^R01|1|P|\(version.rawValue)\r\(lines)\r")
        return Validator(options: options).validate(message).issues
            .filter { $0.location.segmentID == segmentID && $0.location.fieldIndex == field }
    }

    @Test("A CF version-ID rule reaches OBX-5 when OBX-2 is CF (v2.7.1 and v2.8.2 CF.7)", arguments: [Version.v2_7_1, .v2_8_2])
    func codedWithFormattedValues(version: Version) throws {
        var advisory = ValidationOptions(); advisory.conformanceConditionSeverity = .info
        // CF.3 names LN, no HL7 table, so CF.7 Coding System Version ID is required.
        let missing = try Self.issues("OBX|1|CF|X||1234-5^text^LN", version: version, options: advisory, at: "OBX", field: 5)
            .filter { $0.code == .conformanceConditionMissing }
        #expect(missing.map(\.location.componentIndex) == [7])
        let given = try Self.issues("OBX|1|CF|X||1234-5^text^LN^^^^2.72", version: version, options: advisory, at: "OBX", field: 5)
        #expect(!given.contains { $0.code == .conformanceConditionMissing })
        // Read as the placeholder, as before, nothing would be checked: an OBX-2 naming no type.
        #expect(try Self.issues("OBX|1|ZZ|X||1234-5^text^LN", version: version, options: advisory, at: "OBX", field: 5)
                    .filter { $0.code == .conformanceConditionMissing }.isEmpty)
    }

    @Test("Required components of OBX-5 follow OBX-2's type")
    func requiredComponentsOfTheValue() throws {
        let missing = try Self.issues("OBX|1|CX|X||^^^AUTH", version: .v2_5_1, at: "OBX", field: 5)
            .filter { $0.code == .requiredComponentMissing }
        #expect(missing.count == 1 && missing.first?.location.componentIndex == 1)
        #expect(missing.first?.message.contains("in CX field") == true)
        #expect(try Self.issues("OBX|1|ST|X||^^^AUTH", version: .v2_5_1, at: "OBX", field: 5)
                    .filter { $0.code == .requiredComponentMissing }.isEmpty)
    }

    @Test("Each repetition of MFE-4 is checked as the type its own MFE-5 repetition names")
    func masterFileRepetitionsApart() throws {
        let line = "MFE|MAD|1|20260101|^text~^^^AUTH|CE~CX"
        let missing = try Self.issues(line, version: .v2_5_1, at: "MFE", field: 4).filter { $0.code == .requiredComponentMissing }
        #expect(missing.map(\.location.repetitionIndex) == [2])
        #expect(missing.map(\.location.componentIndex) == [1])
        let both = try Self.issues("MFE|MAD|1|20260101|^text~^^^AUTH|CX~CX", version: .v2_5_1, at: "MFE", field: 4)
            .filter { $0.code == .requiredComponentMissing }
        #expect(both.map(\.location.repetitionIndex) == [1, 2])
    }

    /// Messages whose varying fields draw component findings: OBX-5 typed CX and ED, MFE-4
    /// typed CE then CX, MFA-5 typed CX.
    static let firing = [
        "MSH|^~\\&|A|B|C|D|20260101||ORU^R01|1|P|2.5.1\rOBX|1|CX|X||^^^AUTH\r",
        "MSH|^~\\&|A|B|C|D|20260101||ORU^R01|1|P|2.7.1\rOBX|1|ED|X||abc\r",
        "MSH|^~\\&|A|B|C|D|20260101||MFN^M02|1|P|2.5.1\rMFE|MAD|1|20260101|^text~^^^AUTH|CE~CX\r",
        "MSH|^~\\&|A|B|C|D|20260101||MFK^M01|1|P|2.5.1\rMFA|MAD|1|20260101|S^ok|^^^AUTH|CX\r",
    ]

    @Test("Agreement: a varying field's component findings name the type the read gives, repetition by repetition")
    func agreesWithTheValidator() throws {
        let corpus = try FixtureCorpus.validFixtureURLs().map { try Data(contentsOf: $0) }
        var checked = 0
        for data in Self.firing.map({ Data($0.utf8) }) + corpus {
            let message = try Parser().parse(data)
            let issues = Validator().validate(message).issues
            var occurrence: [String: Int] = [:]
            for segment in message.segments {
                occurrence[segment.segmentID, default: 0] += 1
                guard let field = ["OBX": 5, "MFE": 4, "MFA": 5][segment.segmentID] else { continue }
                let n = occurrence[segment.segmentID] ?? 1
                for issue in issues where issue.location.segmentID == segment.segmentID && issue.location.segmentIndex == n
                    && issue.location.fieldIndex == field && issue.code == .requiredComponentMissing {
                    let type = DataTypeGrammarTable.effectiveDataType(in: segment, field: field,
                                                                      repetition: issue.location.repetitionIndex ?? 1,
                                                                      version: message.version)
                    #expect(type.map { issue.message.contains("in \($0) field") } == true, "\(issue.message)")
                    checked += 1
                }
            }
        }
        #expect(checked >= 6)   // CX.1 at OBX-5; ED.2, .4 and .5; CX.1 at MFE-4~2; CX.1 at MFA-5; and any fixture's
    }

    @Test("A placeholder with no governing field in its segment resolves to nothing (RDT-1, OMC-9)")
    func noGoverningField() throws {
        #expect(try Self.read("RDT|value", field: 1) == nil)
        #expect(try Self.read("OMC|1|A|^x||||Y||NM", field: 9, version: .v2_8_2) == nil)
    }
}
