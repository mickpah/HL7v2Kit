// ConformanceProfileFixtureTests.swift
// #89, P18-5: the two profile documents under Tests/Fixtures/Profiles. The sample profile has one rule or more
// of each kind, each shown silent and firing. The AU slice is the format's proof: a few of the built-in AU
// rules written in the format must report what the built-in profile reports, over the AU fixtures.

import Foundation
import Testing
import HL7v2Kit

@Suite("The conformance profile fixtures (#89)")
struct ConformanceProfileFixtureTests {
    static func profile(_ name: String) throws -> ConformanceProfile {
        try ConformanceProfile(json: Data(contentsOf: FixtureCorpus.fixturesDirectory().appendingPathComponent("Profiles/\(name).profile.json")))
    }

    /// The rules of a caller's profile a message breaks, sorted.
    static func rulesFired(_ report: ValidationReport) -> [String] {
        report.issues.compactMap { issue in
            guard case .profile? = issue.citation?.source else { return nil }
            return issue.citation?.rules.first
        }.sorted()
    }

    // MARK: The sample profile

    /// A segment from its numbered fields.
    static func segment(_ id: String, _ fields: [Int: String]) -> String {
        ([id] + (1...(fields.keys.max() ?? 1)).map { fields[$0] ?? "" }).joined(separator: "|")
    }
    static let good: [String: String] = [
        "PID": segment("PID", [1: "1", 3: "MRN12345678^^^HOSP^MR", 5: "DOE^JOHN", 7: "19800101", 8: "F"]),
        "PV1": "PV1|1|I",
        "OBR": "OBR|1|||GLU^Glucose^L",
        "OBX": "OBX|1|ST|A^a^L||x||||||F",
    ]
    static func wire(_ segments: [String: String]) -> String {
        (["MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||ORU^R01|MSG00001|P|2.5.1"] + ["PID", "PV1", "OBR", "OBX"].compactMap { segments[$0] })
            .joined(separator: "\r") + "\r"
    }

    struct Break: Sendable, CustomTestStringConvertible {
        let rule: String
        let segment: String
        let line: String?
        var testDescription: String { rule }
    }
    static let breaks: [Break] = [
        Break(rule: "LAB-001", segment: "PID", line: segment("PID", [1: "1", 3: "MRN12345678^^^HOSP^MR", 5: "DOE^JOHN"])),
        Break(rule: "LAB-002", segment: "PID", line: segment("PID", [1: "1", 3: "MRN12345678^^^HOSP^MR", 5: "DOE^JOHN", 8: "F", 19: "123456789"])),
        Break(rule: "LAB-003", segment: "OBR", line: "OBR|1|||GLU^Glucose"),
        Break(rule: "LAB-004", segment: "OBX", line: "OBX|1|ST|A^a^L||x||||||X"),
        Break(rule: "LAB-005", segment: "PV1", line: "PV1|1|QQ"),
        Break(rule: "LAB-006", segment: "PID", line: segment("PID", [1: "1", 3: "12345678^^^HOSP^MR", 5: "DOE^JOHN", 8: "F"])),
        Break(rule: "LAB-007", segment: "OBX", line: "OBX|1|ST|A^a^L||\(String(repeating: "x", count: 4001))||||||F"),
        Break(rule: "LAB-008", segment: "OBX", line: nil),
        Break(rule: "LAB-009", segment: "OBX", line: "OBX|1|ST|A^a^L||x||||||P"),
        Break(rule: "LAB-010", segment: "OBX", line: "OBX|1|ST|A^a^XX||x||||||F"),
        Break(rule: "LAB-011", segment: "PID", line: segment("PID", [1: "1", 3: "MRN12345678^^^HOSP^MR", 5: "DOE^JOHN", 8: "F", 18: "12345"])),
        Break(rule: "LAB-012", segment: "PID", line: segment("PID", [1: "1", 3: "MRN12345678^^^HOSP^MR", 5: "\(String(repeating: "N", count: 31))^JOHN", 8: "F"])),
    ]

    @Test("The sample profile is silent on a message that meets every rule, and has a break for each rule")
    func sampleSilent() throws {
        let profile = try Self.profile("sample-lab")
        #expect(Self.rulesFired(Validator(profiles: [profile]).validate(try Parser().parse(Self.wire(Self.good)))) == [])
        #expect(profile.rules.map(\.id) == Self.breaks.map(\.rule))
    }

    @Test("Each rule of the sample profile fires alone on the message that breaks it", arguments: breaks)
    func sampleFires(_ change: Break) throws {
        var segments = Self.good
        segments[change.segment] = change.line
        let report = Validator(profiles: [try Self.profile("sample-lab")]).validate(try Parser().parse(Self.wire(segments)))
        #expect(Self.rulesFired(report) == [change.rule])
    }

    // MARK: The AU slice

    /// Each rule of the slice and the start of the built-in AU rule it restates.
    static let slice: [String: String] = [
        "AU-000041-R": "HL7au:000041 (r2) — MSH-17 country required",
        "AU-000041-V": "HL7au:000041 (r2) — MSH-17 country must be",
        "AU-000042-R": "HL7au:000042 — MSH-19 language required",
        "AU-000042-1": "HL7au:000042 — MSH-19.1",
        "AU-000042-2": "HL7au:000042 — MSH-19.2",
        "AU-000042-3": "HL7au:000042 — MSH-19.3",
        "AU-00049": "HL7au:00049.2/.3 —",
        "AU-P-1": "ADRM-prose:P-1 —",
        "AU-P-14": "ADRM-prose:P-14 —",
        "AU-P-15": "ADRM-prose:P-15 —",
        "AU-P-16": "ADRM-prose:P-16 —",
        "AU-P-20": "ADRM-prose:P-20 —",
    ]

    /// `wire` with field `field` of every `segment` set to `value`.
    static func setting(_ segment: String, _ field: Int, to value: String, in wire: String) -> String {
        wire.split(separator: "\r", omittingEmptySubsequences: false).map { line -> String in
            guard line.hasPrefix(segment + "|") else { return String(line) }
            var fields = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            let index = segment == "MSH" ? field - 1 : field
            while fields.count <= index { fields.append("") }
            fields[index] = value
            return fields.joined(separator: "|")
        }.joined(separator: "\r")
    }

    /// Each AU fixture as it is, and with each field the slice speaks of emptied or given a wrong value.
    static func variants(of wire: String) -> [(String, String)] {
        let type = wire.split(separator: "|", omittingEmptySubsequences: false).dropFirst(8).first.map(String.init) ?? ""
        let changes: [(String, String, Int, String)] = [
            ("no MSH-17", "MSH", 17, ""), ("MSH-17 NZL", "MSH", 17, "NZL"), ("no MSH-19", "MSH", 19, ""),
            ("MSH-19 fr", "MSH", 19, "fr^French^ISO"), ("MSH-9 code only", "MSH", 9, String(type.prefix(3))),
            ("no PID-1", "PID", 1, ""), ("no PV1-1", "PV1", 1, ""), ("no RF1-1", "RF1", 1, ""), ("no RF1-7", "RF1", 7, ""),
            ("no OBR-1", "OBR", 1, ""),
        ]
        return [("as it is", wire)] + changes.map { ($0.0, setting($0.1, $0.2, to: $0.3, in: wire)) }
    }

    @Test("The AU slice, written in the format, reports what the built-in AU profile reports for those rules")
    func auEquivalence() throws {
        let caller = Validator(profiles: [try Self.profile("au-slice")])
        let builtIn = Validator(locale: .auLocalisation)
        var seen = Set<String>()
        let urls = try FixtureCorpus.validFixtureURLs().filter { $0.lastPathComponent.hasPrefix("au_") }
        #expect(urls.count >= 9)
        for url in urls {
            for (name, wire) in Self.variants(of: try String(contentsOf: url, encoding: .utf8)) {
                let message = try Parser().parse(wire)
                let fromCaller = caller.validate(message).issues.compactMap { issue -> String? in
                    guard case .profile("test.au-slice")? = issue.citation?.source, let rule = issue.citation?.rules.first else { return nil }
                    return "\(rule) \(issue.location.pathDescription)"
                }
                let fromBuiltIn = builtIn.validate(message).issues.compactMap { issue -> String? in
                    guard case .profileConstraintViolation(let text) = issue.code,
                          let rule = Self.slice.first(where: { text.hasPrefix($0.value) })?.key else { return nil }
                    return "\(rule) \(issue.location.pathDescription)"
                }
                #expect(fromCaller.sorted() == fromBuiltIn.sorted(), "\(url.lastPathComponent), \(name)")
                seen.formUnion(fromCaller.map { String($0.prefix { $0 != " " }) })
            }
        }
        #expect(seen == Set(Self.slice.keys), "a rule of the slice never fired, so it was not compared")
    }
}
