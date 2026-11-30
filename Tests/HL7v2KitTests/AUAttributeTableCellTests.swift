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
}
