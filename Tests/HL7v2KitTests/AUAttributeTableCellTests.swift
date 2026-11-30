// AUAttributeTableCellTests.swift
// #65: the ADRM 2021.1 attribute-table cells the AU profile enforces, and the model extensions
// they need. Synthetic messages, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("AU attribute-table cells (#65)")
struct AUAttributeTableCellTests {
    static let header = "MSH|^~\\&|SND|FAC|RCV|FAC|20261130120000||"

    static func message(_ type: String, version: String = "2.4", _ lines: [String]) throws -> Message {
        try Parser().parse(([header + "\(type)|P06|P|\(version)"] + lines).joined(separator: "\r") + "\r")
    }

    // A validator on a profile holding `overrides` alone, so each extension is seen on its own.
    static func validator(_ overrides: [FieldOverride], options: ValidationOptions = .default) -> Validator {
        Validator(options: options, locale: .auLocalisation,
                  testProfileOverride: Profile(locale: .auLocalisation, fieldOverrides: overrides))
    }

    static func cited(_ issues: [ValidationIssue], _ key: String) -> [ValidationIssue] {
        issues.filter { $0.message.contains(key) }
    }

    // MARK: - Model extensions (P06-1)

    @Test("count(<SEG>) reads how many segments of an ID the message holds")
    func segmentCount() throws {
        #expect(ConditionLanguage.parseAtom("count(OBR) > 1") == .success(.value(.segmentCount("OBR"), .greaterThan(1))))
        #expect(ConditionLanguage.parseReferent("count(obr)") == nil)
        let rule = FieldOverride(segmentID: "OBR", fieldIndex: 1, profileUsage: .required,
                                 condition: "count(OBR) > 1", specCitation: "TEST-COUNT")
        let two = try Self.message("ORM^O01", ["PID|1", "ORC|NW|P1", "OBR||P1", "ORC|NW|P2", "OBR||P2"])
        let one = try Self.message("ORM^O01", ["PID|1", "ORC|NW|P1", "OBR||P1"])
        #expect(Self.cited(Self.validator([rule]).validate(two).issues, "TEST-COUNT").count == 2)
        #expect(Self.cited(Self.validator([rule]).validate(one).issues, "TEST-COUNT").isEmpty)
    }

    @Test("A length printed in megabytes is that many times 1,048,576 characters")
    func megabytes() throws {
        #expect(FieldLengthRule.parse("16 MB", version: .v2_4) == .maximum(16_777_216))
        #expect(FieldLengthRule.parse("1 MB", version: .v2_4) == .maximum(1_048_576))
        #expect(FieldLengthRule.parse("MB", version: .v2_4) == nil)
        let rule = FieldOverride(segmentID: "NTE", fieldIndex: 3, length: "1 MB", lengthCitation: "TEST-MB")
        let at = try Self.message("ORU^R01", ["PID|1", "NTE|1||" + String(repeating: "a", count: 1_048_576)])
        let past = try Self.message("ORU^R01", ["PID|1", "NTE|1||" + String(repeating: "a", count: 1_048_577)])
        #expect(Self.cited(Self.validator([rule]).validate(at).issues, "TEST-MB").isEmpty)
        #expect(Self.cited(Self.validator([rule]).validate(past).issues, "TEST-MB").count == 1)
    }

    @Test("A profile override can lift the base conditional requirement on its field, where its condition holds")
    func liftedBaseCondition() throws {
        // v2.4: OBR-29 is required for a child order (ORC-1 = CH) whose ORC-8 is empty.
        let child = try Self.message("ORM^O01", ["PID|1", "ORC|CH|P1", "OBR||P1"])
        let missing: (Validator) -> Int = { v in
            v.validate(child).issues.filter { $0.code == .conditionalFieldMissing && $0.location.segmentID == "OBR"
                && $0.location.fieldIndex == 29 }.count
        }
        #expect(missing(Self.validator([])) == 1)
        let lifted = FieldOverride(segmentID: "OBR", fieldIndex: 29, condition: "messageCode = ORM",
                                   liftsBaseCondition: "TEST-LIFT")
        #expect(missing(Self.validator([lifted])) == 0)
        let elsewhere = FieldOverride(segmentID: "OBR", fieldIndex: 29, condition: "messageCode = ORU",
                                      liftsBaseCondition: "TEST-LIFT")
        #expect(missing(Self.validator([elsewhere])) == 1)
    }

    @Test("ORC absent reads the OBR's own group, so an ORU without an ORC is told apart")
    func associatedOrderAbsent() throws {
        let rule = FieldOverride(segmentID: "OBR", fieldIndex: 16, profileUsage: .required,
                                 condition: "messageCode = ORU AND ORC absent", specCitation: "TEST-NO-ORC")
        let without = try Self.message("ORU^R01", ["PID|1", "OBR|1|P1"])
        let with = try Self.message("ORU^R01", ["PID|1", "ORC|RE|P1", "OBR|1|P1"])
        #expect(Self.cited(Self.validator([rule]).validate(without).issues, "TEST-NO-ORC").count == 1)
        #expect(Self.cited(Self.validator([rule]).validate(with).issues, "TEST-NO-ORC").isEmpty)
    }

    // MARK: - The R and X cells (P06-2)

    static let au = Validator(locale: .auLocalisation)

    @Test("PV1-1 is required in the ADRM messages that carry PV1 (footnote, p 76)")
    func visitSetID() throws {
        let without = try Self.message("ORU^R01", ["PID|1", "PV1||O", "OBR|1|P1"])
        let with = try Self.message("ORU^R01", ["PID|1", "PV1|1|O", "OBR|1|P1"])
        let admit = try Self.message("ADT^A01", ["EVN|A01", "PID|1", "PV1||O"])
        let found = Self.cited(Self.au.validate(without).issues, "ADRM-prose:P-14")
        #expect(found.count == 1)
        #expect(found.first?.severity == .error && found.first?.location.fieldIndex == 1)
        #expect(Self.cited(Self.au.validate(with).issues, "ADRM-prose:P-14").isEmpty)
        #expect(Self.cited(Self.au.validate(admit).issues, "ADRM-prose:P-14").isEmpty)
    }

    @Test("RF1-1 and RF1-7 are required in a referral and its response (p 326, p 480)")
    func referralStatusAndDate() throws {
        for type in ["REF^I12", "RRI^I12"] {
            let without = try Self.message(type, ["RF1||R", "PID|1"])
            let with = try Self.message(type, ["RF1|P|R|||||20261130", "PID|1"])
            #expect(Self.cited(Self.au.validate(without).issues, "ADRM-prose:P-15").count == 1, "\(type)")
            #expect(Self.cited(Self.au.validate(without).issues, "ADRM-prose:P-16").count == 1, "\(type)")
            #expect(Self.cited(Self.au.validate(with).issues, "ADRM-prose:P-15").isEmpty, "\(type)")
            #expect(Self.cited(Self.au.validate(with).issues, "ADRM-prose:P-16").isEmpty, "\(type)")
        }
    }

    @Test("The referral fixtures carry RF1-7; without it the rule fires (ruling 3)")
    func referralFixtures() throws {
        for name in ["au_ref_i12", "au_ref_i12_simplified", "au_rri_i12"] {
            let message = try LocaleFieldUsageTests.fixture(name)
            #expect(Self.cited(Self.au.validate(message).issues, "ADRM-prose:P-16").isEmpty, "\(name)")
            var stripped = message
            try stripped.clear(at: Path("RF1-7"))
            #expect(Self.cited(Self.au.validate(stripped).issues, "ADRM-prose:P-16").count == 1, "\(name)")
        }
    }

    @Test("A valued OBR-5 or OBR-6 draws a warning, as printed X, struck through and deprecated (pp 207, 209, 213)")
    func supersededOrderFields() throws {
        for (field, value) in [(5, "S"), (6, "20261130")] {
            var obr = ["OBR", "1", "P1", "", "C^Code^L", "", ""]
            obr[field] = value
            let valued = try Self.message("ORU^R01", ["PID|1", obr.joined(separator: "|")])
            obr[field] = "\"\""
            let null = try Self.message("ORU^R01", ["PID|1", obr.joined(separator: "|")])
            let found = Self.cited(Self.au.validate(valued).issues, "ADRM-prose:P-17")
            #expect(found.count == 1 && found.first?.severity == .warning, "OBR-\(field)")
            #expect(found.first?.location.fieldIndex == field, "OBR-\(field)")
            #expect(Self.cited(Self.au.validate(null).issues, "ADRM-prose:P-17").isEmpty, "OBR-\(field)")
        }
    }

    @Test("The read of PV1-1, RF1-1 and RF1-7 is still the attribute table's cell and page")
    func requiredCellsReadFromTheTable() throws {
        let result = try Self.message("ORU^R01", ["PID|1", "PV1|1|O", "OBR|1|P1"])
        let referral = try Self.message("REF^I12", ["RF1|P|R|||||20261130", "PID|1"])
        for (message, path, page) in [(result, "PV1-1", 73), (referral, "RF1-1", 326), (referral, "RF1-7", 326)] {
            let read = HL7Locale.auLocalisation.fieldUsage(at: try Path(path), in: message)
            #expect(read?.usage == .required, "\(path)")
            #expect(read?.source == .attributeTable && read?.page == page, "\(path)")
        }
    }
}
