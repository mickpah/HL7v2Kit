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
        #expect(FieldLengthRule.localised("16 MB") == .maximum(16_777_216))
        #expect(FieldLengthRule.localised("1 MB") == .maximum(1_048_576))
        #expect(FieldLengthRule.localised("250") == .maximum(250))
        #expect(FieldLengthRule.localised("MB") == nil)
        // Only a localisation's table reads megabytes: a grammar's LEN, a caller's Z grammar's
        // included, reads as before, and a figure too large to hold gives no rule, not a trap.
        #expect(FieldLengthRule.parse("16 MB", version: .v2_4) == nil)
        #expect(FieldLengthRule.localised("9999999999999 MB") == nil)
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

    // MARK: - The C cells (P06-3)

    static func asserted() -> ValidationOptions {
        var options = ValidationOptions.default
        options.auMessagingService = true
        return options
    }

    @Test("auMessagingService is a caller assertion, off by default")
    func messagingServiceAssertion() {
        #expect(ValidationOptions.default.auMessagingService == false)
        #expect(ConditionLanguage.parseReferent("auMessagingService") == .auMessagingService)
    }

    @Test("PV1-9 is required in an ORU sent by a messaging service, on the caller's assertion (p 76)")
    func consultingDoctor() throws {
        let result = try Self.message("ORU^R01", ["PID|1", "PV1|1|O", "OBR|1|P1"])
        let order = try Self.message("ORM^O01", ["PID|1", "PV1|1|O", "ORC|NW|P1", "OBR|1|P1"])
        let service = Validator(options: Self.asserted(), locale: .auLocalisation)
        #expect(Self.cited(Self.au.validate(result).issues, "ADRM-prose:P-18").isEmpty)
        #expect(Self.cited(service.validate(result).issues, "ADRM-prose:P-18").count == 1)
        #expect(Self.cited(service.validate(order).issues, "ADRM-prose:P-18").isEmpty)
    }

    @Test("PV1-10 is required for trigger events A01, A02, A05, A14 and A15 (p 80)")
    func hospitalService() throws {
        for (event, fires) in [("A01", true), ("A05", true), ("A15", true), ("A03", false)] {
            let visit = try Self.message("ADT^\(event)", ["EVN|\(event)", "PID|1", "PV1|1|I"])
            #expect(Self.cited(Self.au.validate(visit).issues, "ADRM-prose:P-19").count == (fires ? 1 : 0), "\(event)")
        }
        let admit = try Self.message("ADT^A01", ["EVN|A01", "PID|1", "PV1|1|I"])
        let read = HL7Locale.auLocalisation.fieldUsage(at: try Path("PV1-10"), in: admit)
        #expect(read?.usage == .required && read?.page == 80)
        #expect(read?.section == "2.2.2.10 PV1-10 Hospital service")
    }

    @Test("OBR-1 is required when more than one OBR is sent (p 210)")
    func observationSetID() throws {
        let two = try Self.message("ORM^O01", ["PID|1", "ORC|NW|P1||||||||||D1", "OBR||P1||||||||||||||D1", "ORC|NW|P2||||||||||D1", "OBR||P2||||||||||||||D1"])
        let one = try Self.message("ORM^O01", ["PID|1", "ORC|NW|P1||||||||||D1", "OBR||P1||||||||||||||D1"])
        #expect(Self.cited(Self.au.validate(two).issues, "ADRM-prose:P-20").count == 2)
        #expect(Self.cited(Self.au.validate(one).issues, "ADRM-prose:P-20").isEmpty)
        #expect(HL7Locale.auLocalisation.fieldUsage(at: try Path("OBR[2]-1"), in: two)?.usage == .required)
        #expect(HL7Locale.auLocalisation.fieldUsage(at: try Path("OBR-1"), in: one)?.usage == .conditional)
    }

    @Test("The ordering provider is in ORC-12 or the associated OBR-16, and in OBR-16 when an ORU has no ORC (p 223)")
    func orderingProvider() throws {
        func count(_ message: Message, _ segment: String) -> Int {
            Self.cited(Self.au.validate(message).issues, "ADRM-prose:P-21").filter { $0.location.segmentID == segment }.count
        }
        let noOrder = try Self.message("ORU^R01", ["PID|1", "OBR|1|P1"])
        #expect(count(noOrder, "OBR") == 1)
        let inOrder = try Self.message("ORU^R01", ["PID|1", "ORC|RE|P1||||||||||D1", "OBR|1|P1"])
        #expect(count(inOrder, "OBR") == 0 && count(inOrder, "ORC") == 0)
        let inRequest = try Self.message("ORM^O01", ["PID|1", "ORC|NW|P1", "OBR|1|P1||||||||||||||D1"])
        #expect(count(inRequest, "OBR") == 0 && count(inRequest, "ORC") == 0)
        let neither = try Self.message("ORM^O01", ["PID|1", "ORC|NW|P1", "OBR|1|P1"])
        #expect(count(neither, "OBR") == 1 && count(neither, "ORC") == 1)
        let referral = try Self.message("REF^I12", ["RF1|P|R|||||20261130", "PID|1", "OBR|1|P1"])
        #expect(count(referral, "OBR") == 0)
    }

    @Test("PRD-2 is required in the PRD that addresses a referral, PRD-1 IR (p 331)")
    func providerName() throws {
        let recipient = try Self.message("REF^I12", ["RF1|P|R|||||20261130", "PRD|IR", "PID|1"])
        let author = try Self.message("REF^I12", ["RF1|P|R|||||20261130", "PRD|AP", "PID|1"])
        let response = try Self.message("RRI^I12", ["RF1|P|R|||||20261130", "PRD|IR", "PID|1"])
        #expect(Self.cited(Self.au.validate(recipient).issues, "ADRM-prose:P-22").count == 1)
        #expect(Self.cited(Self.au.validate(author).issues, "ADRM-prose:P-22").isEmpty)
        #expect(Self.cited(Self.au.validate(response).issues, "ADRM-prose:P-22").isEmpty)
    }

    // MARK: - OBR-29, OBX-5 (P06-4)

    @Test("Under AU a child order does not need OBR-29, which the ADRM does not use (p 229); ORC-8 keeps its rule")
    func parentNotUsed() throws {
        let child = try Self.message("ORM^O01", ["PID|1", "ORC|CH|P1||||||||||D1", "OBR||P1" + String(repeating: "|", count: 14) + "D1"])
        func missing(_ validator: Validator, _ segment: String, _ field: Int) -> Int {
            validator.validate(child).issues.filter { $0.code == .conditionalFieldMissing
                && $0.location.segmentID == segment && $0.location.fieldIndex == field }.count
        }
        let base = Validator(locale: .international)
        #expect(missing(base, "OBR", 29) == 1 && missing(base, "ORC", 8) == 1)
        #expect(missing(Self.au, "OBR", 29) == 0)
        #expect(missing(Self.au, "ORC", 8) == 1)
    }

    @Test("OBX-5 may hold up to 16 MB, 16,777,216 characters, under AU (p 235)")
    func observationValueLength() throws {
        func result(_ count: Int) throws -> Message {
            try Self.message("ORU^R01", ["PID|1", "OBR|1|P1", "OBX|1|ST|C^Code^L||" + String(repeating: "a", count: count)])
        }
        func overLength(_ message: Message) -> [ValidationIssue] {
            Self.au.validate(message).issues.filter {
                if case .fieldLengthOutOfRange = $0.code { return $0.location.segmentID == "OBX" && $0.location.fieldIndex == 5 }
                return false
            }
        }
        // The boundary itself is pinned by `megabytes()` on a smaller field.
        #expect(Profile.auADRM2021.fieldOverrides.first { $0.segmentID == "OBX" && $0.fieldIndex == 5 }?.length == "16 MB")
        let found = overLength(try result(16_777_217))
        #expect(found.count == 1 && found.first?.message.contains("16 MB") == true)
        #expect(found.first?.severity == ValidationOptions.default.fieldLengthSeverity)
    }

    // MARK: - Review fixes (P06-5)

    static func deprecated(_ issues: [ValidationIssue], _ segment: String, _ field: Int) -> Int {
        issues.filter { $0.code == .fieldNotSupported && $0.location.segmentID == segment && $0.location.fieldIndex == field }.count
    }

    @Test("Where the localisation's table prints a field another code than v2.4's B, B gives way (PV1-9 C, p 76)")
    func tableCodeOverDeprecation() throws {
        let routed = try Self.message("ORU^R01", ["PID|1", "PV1|1|O|||||||D1", "OBR|1|P1"])
        #expect(Self.deprecated(Validator(locale: .international).validate(routed).issues, "PV1", 9) == 1)
        let service = Validator(options: Self.asserted(), locale: .auLocalisation).validate(routed).issues
        #expect(Self.deprecated(service, "PV1", 9) == 0)
        #expect(Self.cited(service, "ADRM-prose:P-18").isEmpty)
        // OBR-5, printed X, warns once under the profile: its own rule, not also v2.4's B.
        let urgent = try Self.message("ORU^R01", ["PID|1", "OBR|1|P1|||S"])
        #expect(Self.deprecated(Validator(locale: .international).validate(urgent).issues, "OBR", 5) == 1)
        let au = Self.au.validate(urgent).issues.filter { $0.location.segmentID == "OBR" && $0.location.fieldIndex == 5 }
        #expect(au.count == 1 && au.first?.message.contains("ADRM-prose:P-17") == true)
        // Where the ADRM repeats v2.4's code, a later version's own B stands: OBR-14 is C in the
        // ADRM and in v2.4, and B on v2.5.1 and v2.6.
        let received = try Self.message("ORU^R01", version: "2.5.1", ["PID|1", "OBR|1|P1" + String(repeating: "|", count: 12) + "20261130"])
        #expect(Self.deprecated(Self.au.validate(received).issues, "OBR", 14) == 1)
        // Outside the ADRM's messages its table does not speak, so the version's B stands there:
        // an OML on v2.5.1 (the ADRM uses no OML, p 278) still warns on a valued OBR-5.
        let lab = try Self.message("OML^O21", version: "2.5.1", ["PID|1", "ORC|NW|P1", "OBR|1|P1|||S"])
        #expect(Self.deprecated(Self.au.validate(lab).issues, "OBR", 5) == 1)
    }

    @Test("The read and the validator agree on OBR-16 and ORC-12, occurrence by occurrence")
    func readAgreesWithValidator() throws {
        let messages = [
            try Self.message("ORU^R01", ["PID|1", "OBR|1|P1"]),
            try Self.message("ORM^O01", ["PID|1", "ORC|NW|P1", "OBR|1|P1"]),
            try Self.message("ORU^R01", ["PID|1", "ORC|RE|P1||||||||||D1", "OBR|1|P1"]),
            try Self.message("ORU^R01", ["PID|1", "PV1|1|O", "ORC|RE|P1||||||||||D1", "OBR|1|P1",
                                         "OBX|1|ST|C^Code^L||x", "OBR|2|P2", "OBX|1|ST|C^Code^L||y"]),
            try Self.message("ORU^R01", ["PID|1", "ORC|RE|P1", "OBR|1|P1", "ORC|RE|P2||||||||||D1", "OBR|2|P2"]),
        ]
        var fired = 0
        for (n, message) in messages.enumerated() {
            let reported = Self.cited(Self.au.validate(message).issues, "ADRM-prose:P-21")
            for (segment, field) in [("OBR", 16), ("ORC", 12)] {
                let count = message.segments.filter { $0.segmentID == segment }.count
                for occurrence in stride(from: 1, through: count, by: 1) {
                    let flagged = reported.contains { $0.location.segmentID == segment && $0.location.segmentIndex == occurrence }
                    let read = HL7Locale.auLocalisation.fieldUsage(
                        at: Path(segmentID: segment, segmentIndex: occurrence, field: field), in: message)
                    // Required and empty is exactly what the validator reports missing.
                    let empty = message.segment(at: Path(segmentID: segment, segmentIndex: occurrence))?
                        .field(field)?.stringValue?.isEmpty ?? true
                    #expect((read?.usage == .required && empty) == flagged, "message \(n) \(segment)[\(occurrence)]")
                    if flagged { fired += 1 }
                }
            }
        }
        #expect(fired >= 4)
    }

    @Test("OBR-16's read lists the ORU statement only in an ORU")
    func orderingProviderStatements() throws {
        let order = try Self.message("ORM^O01", ["PID|1", "ORC|NW|P1", "OBR|1|P1"])
        let result = try Self.message("ORU^R01", ["PID|1", "OBR|1|P1"])
        #expect(HL7Locale.auLocalisation.fieldUsage(at: try Path("OBR-16"), in: order)?.statements.count == 1)
        #expect(HL7Locale.auLocalisation.fieldUsage(at: try Path("OBR-16"), in: result)?.statements.count == 2)
    }
}
