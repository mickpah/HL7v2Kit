// ConformanceProfileValidatorTests.swift
// #89, P18-4: a caller's profiles passed to the public validators: the versions a profile applies to, a rule
// scoped by message type, a profile beside the AU localisation, what a finding carries, and batch files.
// Synthetic messages only.

import Foundation
import Testing
import HL7v2Kit

@Suite("A validator given a caller's conformance profiles (#89)")
struct ConformanceProfileValidatorTests {
    typealias Rule = ConformanceProfile.Rule
    static func field(_ text: String) -> ConformanceProfile.FieldReference { ConformanceProfile.FieldReference(text)! }

    static func wire(_ version: String = "2.5.1", type: String = "ORU^R01", _ body: String = "PID|1||MRN12345678^^^HOSP^MR||DOE^JOHN\r") -> String {
        "MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||\(type)|MSG00001|P|\(version)\r" + body
    }
    static func profile(id: String = "lab", versions: [Version] = [.v2_5_1], _ rules: [Rule]) throws -> ConformanceProfile {
        try ConformanceProfile(id: id, versions: versions, rules: rules)
    }
    static let sexRequired = Rule(id: "R1", .required(field("PID-8")), section: "4.2", page: "17", summary: "Sex is required")

    /// The findings that cite a caller's profile, as "profile rule path".
    static func profileFindings(_ issues: [ValidationIssue]) -> [String] {
        issues.compactMap { issue in
            guard case .profile(let id)? = issue.citation?.source else { return nil }
            return "\(id) \(issue.citation?.rules.joined(separator: ",") ?? "") \(issue.location.pathDescription)"
        }
    }
    static func findings(_ profiles: [ConformanceProfile], _ wire: String, locale: HL7Locale = .international) throws -> [String] {
        profileFindings(Validator(locale: locale, profiles: profiles).validate(try Parser().parse(wire)).issues)
    }

    @Test("A profile applies to a message of a version it lists and to no other")
    func versionScope() throws {
        let profile = try Self.profile([Self.sexRequired])
        #expect(try Self.findings([profile], Self.wire("2.5.1")) == ["lab R1 PID[1]-8"])
        #expect(try Self.findings([profile], Self.wire("2.4")) == [])
        #expect(try Self.findings([profile], Self.wire("2.6")) == [])
        // 2.7 is validated as 2.7.1, so a profile that lists either applies to both.
        #expect(try Self.findings([Self.profile(versions: [.v2_7_1], [Self.sexRequired])], Self.wire("2.7")) == ["lab R1 PID[1]-8"])
        #expect(try Self.findings([Self.profile(versions: [.v2_4, .v2_5_1], [Self.sexRequired])], Self.wire("2.4")) == ["lab R1 PID[1]-8"])
    }

    @Test("One validator serves messages of different versions, each with the profiles that list its version")
    func oneValidatorManyVersions() throws {
        let validator = Validator(profiles: [
            try Self.profile(id: "old", versions: [.v2_4], [Self.sexRequired]),
            try Self.profile(id: "new", versions: [.v2_5_1], [Self.sexRequired]),
        ])
        #expect(Self.profileFindings(validator.validate(try Parser().parse(Self.wire("2.4"))).issues) == ["old R1 PID[1]-8"])
        #expect(Self.profileFindings(validator.validate(try Parser().parse(Self.wire("2.5.1"))).issues) == ["new R1 PID[1]-8"])
        #expect(validator.profiles.map(\.id) == ["old", "new"])
    }

    @Test("A rule scoped to a message type is silent on another")
    func messageTypeScope() throws {
        let profile = try Self.profile([Rule(id: "R1", .required(Self.field("PID-8")), when: "messageCode = ORU")])
        #expect(try Self.findings([profile], Self.wire(type: "ORU^R01")) == ["lab R1 PID[1]-8"])
        #expect(try Self.findings([profile], Self.wire(type: "ADT^A01")) == [])
    }

    @Test("Profiles apply in the order given, and two may share a field")
    func order() throws {
        let first = try Self.profile(id: "first", [Self.sexRequired])
        let second = try Self.profile(id: "second", [Rule(id: "S1", .required(Self.field("PID-8"))), Rule(id: "S2", .required(Self.field("PID-7")))])
        #expect(try Self.findings([first, second], Self.wire()) == ["second S2 PID[1]-7", "first R1 PID[1]-8", "second S1 PID[1]-8"])
        #expect(try Self.findings([second, first], Self.wire()) == ["second S2 PID[1]-7", "second S1 PID[1]-8", "first R1 PID[1]-8"])
    }

    @Test("A finding carries the rule's code, severity, and a citation of the caller's own document")
    func finding() throws {
        let profile = try Self.profile(id: "example.lab", [
            Self.sexRequired, Rule(id: "R2", .prohibited(Self.field("PID-5")), severity: .warning),
        ])
        let issues = Validator(profiles: [profile]).validate(try Parser().parse(Self.wire())).issues
        let required = try #require(issues.first { $0.code == .profileConstraintViolation(localeRule: "R1") })
        #expect(required.severity == .error)
        #expect(required.citation == IssueCitation(source: .profile("example.lab"), rules: ["R1"], section: "4.2", page: "17", summary: "Sex is required"))
        #expect(required.message == "Profile rule violated at PID[1]-8: field is profile-required (example.lab usage = R) but missing (R1)")
        #expect(!required.message.contains("AU"))
        let prohibited = try #require(issues.first { $0.code == .profileConstraintViolation(localeRule: "R2") })
        #expect(prohibited.severity == .warning)
        #expect(prohibited.citation == IssueCitation(source: .profile("example.lab"), rules: ["R2"]))
    }

    @Test("No profiles, or none for the version, gives exactly the findings of a validator without them")
    func nothingAdded() throws {
        let profile = try Self.profile(versions: [.v2_9], [Self.sexRequired])
        for locale in [HL7Locale.international, .auLocalisation] {
            let message = try Parser().parse(Self.wire("2.4"))
            let plain = Validator(locale: locale).validate(message)
            #expect(Validator(locale: locale, profiles: []).validate(message) == plain)
            #expect(Validator(locale: locale, profiles: [profile]).validate(message) == plain)
        }
    }

    @Test("Beside the AU localisation, the AU findings are unchanged and the caller's are added")
    func besideTheAULocalisation() throws {
        let profile = try Self.profile(id: "site", versions: [.v2_4], [Self.sexRequired, Rule(id: "R2", .length(Self.field("PID-5"), component: 1, max: 2))])
        let message = try Parser().parse(Self.wire("2.4"))
        let au = Validator(locale: .auLocalisation).validate(message).issues
        let both = Validator(locale: .auLocalisation, profiles: [profile]).validate(message).issues
        #expect(au.contains { $0.citation?.source == .adrm2021 }, "the message draws no AU finding, so the test shows nothing")
        #expect(both.filter { issue in if case .profile? = issue.citation?.source { false } else { true } } == au)
        #expect(Self.profileFindings(both) == ["site R2 PID[1]-5~1.1", "site R1 PID[1]-8"])
    }

    // MARK: Batch files

    static func batch(_ version: String, bhs: String = "BHS|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101") -> String {
        ["FHS|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101", bhs, wire(version).dropLast().description, "BTS|1", "FTS|1"].joined(separator: "\r") + "\r"
    }

    @Test("A batch validator applies the profiles to each message and to the envelope's fields")
    func batchFiles() throws {
        let profile = try Self.profile([Self.sexRequired, Rule(id: "B1", .required(Self.field("BHS-11")))])
        let validator = BatchValidator(profiles: [profile])
        #expect(validator.profiles == [profile])
        let report = validator.validate(try BatchParser().parse(Self.batch("2.5.1")))
        #expect(report.messageReports.map { Self.profileFindings($0.issues) } == [["lab R1 PID[1]-8"]])
        #expect(Self.profileFindings(report.batchIssues) == ["lab B1 BHS[1]-11"])
        let other = try BatchParser().parse(Self.batch("2.4"))
        #expect(validator.validate(other) == BatchValidator().validate(other))
    }
}
