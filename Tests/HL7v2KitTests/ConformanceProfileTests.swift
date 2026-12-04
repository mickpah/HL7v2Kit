// ConformanceProfileTests.swift
// #89, P18-2: a caller's conformance profile built in code: each rule kind fires and is silent, the faults a
// profile is refused for, and how it compiles to layers. Synthetic messages only.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("A conformance profile a caller builds (#89)")
struct ConformanceProfileTests {
    typealias Rule = ConformanceProfile.Rule
    static func field(_ text: String) -> ConformanceProfile.FieldReference { ConformanceProfile.FieldReference(text)! }

    static func wire(_ version: String = "2.5.1", _ body: String) -> String {
        "MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||ORU^R01|MSG00001|P|\(version)\r" + body
    }
    static let good = "PID|1||MRN12345678^^^HOSP^MR||DOE^JOHN||19800101|F\rOBR|1|||GLU^Glucose^L\rOBX|1|ST|A^a^L||x||||||F\rOBX|2|ST|B^b^L||y||||||F\r"

    /// The findings a profile of `rules` adds to `body`, as (rule, path) pairs.
    static func found(_ rules: [Rule], _ body: String, version: String = "2.5.1", versions: [Version] = [.v2_5_1]) throws -> [String] {
        let profile = try ConformanceProfile(id: "lab", versions: versions, rules: rules)
        let message = try Parser().parse(wire(version, body))
        let base = Validator().validate(message).issues
        let all = Validator(layers: profile.layers(for: message.version)).validate(message).issues
        #expect(base.allSatisfy(all.contains), "a profile removed a finding")
        return all.filter { !base.contains($0) }.map { issue in
            let rule: String = switch issue.code {
            case .profileConstraintViolation(let rule): rule
            default: String(String(describing: issue.code).prefix { $0 != "(" })
            }
            return "\(rule) \(issue.location.pathDescription)"
        }
    }

    struct KindCase: Sendable, CustomTestStringConvertible {
        let rule: Rule
        let failing: String
        let expected: [String]
        init(_ rule: Rule, _ failing: String, _ expected: [String]) { self.rule = rule; self.failing = failing; self.expected = expected }
        var testDescription: String { rule.id }
    }
    static let kindCases: [KindCase] = [
        KindCase(Rule(id: "R1", .required(field("PID-8"))), "PID|1||MRN12345678^^^HOSP^MR||DOE^JOHN\r", ["R1 PID[1]-8"]),
        KindCase(Rule(id: "R2", .prohibited(field("PID-19"))), "PID|1||MRN12345678^^^HOSP^MR||DOE^JOHN||||||||||||||123456789\r", ["R2 PID[1]-19"]),
        KindCase(Rule(id: "R3", .requiredComponents(field("OBR-4"), components: [1, 3])), "OBR|1|||GLU^Glucose\r", ["R3 OBR[1]-4~1.3"]),
        KindCase(Rule(id: "R4", .valueSet(field("OBX-11"), values: ["F", "C"])), "OBX|1|ST|A^a^L||x||||||P\r", ["R4 OBX[1]-11~1.1"]),
        KindCase(Rule(id: "R5", .valueSet(field("OBX-3"), component: 3, values: ["L", "LN"])), "OBX|1|ST|A^a^XX||x||||||F\r", ["R5 OBX[1]-3~1.3"]),
        KindCase(Rule(id: "R6", .valueSetFromTable(field("PID-8"), table: "0001")), "PID|1||MRN12345678^^^HOSP^MR||DOE^JOHN||19800101|QQ\r", ["R6 PID[1]-8~1.1"]),
        KindCase(Rule(id: "R7", .pattern(field("PID-3"), component: 1, prefix: "MRN", digits: 8)), "PID|1||12345678^^^HOSP^MR||DOE^JOHN\r", ["R7 PID[1]-3~1.1"]),
        KindCase(Rule(id: "R8", .length(field("OBX-5"), max: 5)), "OBX|1|ST|A^a^L||sixsix||||||F\r", ["R8 OBX[1]-5~1"]),
        KindCase(Rule(id: "R9", .length(field("PID-5"), component: 1, max: 3)), "PID|1||MRN12345678^^^HOSP^MR||LONGNAME^JO\r", ["R9 PID[1]-5~1.1"]),
        KindCase(Rule(id: "R10", .cardinality(segment: "OBX", within: .message, min: 2)), "PID|1||MRN12345678^^^HOSP^MR||DOE^JOHN\rOBR|1|||GLU^Glucose^L\rOBX|1|ST|A^a^L||x||||||F\r", ["segmentCardinalityBelowMinimum MSH[1]"]),
        KindCase(Rule(id: "R11", .cardinality(segment: "OBX", within: .observationGroup, max: 1)), good, ["segmentCardinalityAboveMaximum OBR[1]"]),
        KindCase(Rule(id: "R12", .cardinality(segment: "OBX", matching: "OBX-11 = P", max: 0)), "OBR|1|||GLU^Glucose^L\rOBX|1|ST|A^a^L||x||||||P\r", ["segmentCardinalityAboveMaximum MSH[1]"]),
    ]

    @Test("Each rule kind is silent on a message that meets it and fires on one that does not", arguments: kindCases)
    func kinds(_ c: KindCase) throws {
        // R11 caps OBX at one per OBR group: the good message, with two, is its failing case.
        #expect(try Self.found([c.rule], Self.good) == (c.rule.id == "R11" ? c.expected : []), "\(c.rule.id) on the good message")
        if c.rule.id != "R11" { #expect(try Self.found([c.rule], c.failing) == c.expected, "\(c.rule.id)") }
    }

    @Test("A rule's condition scopes it: true fires, false and unknown are silent")
    func conditions() throws {
        let missing = "PID|1||MRN12345678^^^HOSP^MR||DOE^JOHN\r"
        #expect(try Self.found([Rule(id: "R1", .required(Self.field("PID-8")), when: "messageCode = ORU")], missing) == ["R1 PID[1]-8"])
        #expect(try Self.found([Rule(id: "R1", .required(Self.field("PID-8")), when: "messageCode = ADT")], missing) == [])
        #expect(try Self.found([Rule(id: "R1", .required(Self.field("PID-8")), when: "PV1-2 = I")], missing) == [])
        #expect(try Self.found([Rule(id: "R2", .prohibited(Self.field("PID-5")), when: "triggerEvent = R01")], missing) == ["R2 PID[1]-5"])
        #expect(try Self.found([Rule(id: "R4", .valueSet(Self.field("PID-8"), values: ["F"]), when: "messageCode = ADT")],
                               "PID|1||MRN12345678^^^HOSP^MR||DOE^JOHN||19800101|M\r") == [])
    }

    @Test("Two rules on one field both apply, in the order given")
    func twoRulesOneField() throws {
        let rules = [Rule(id: "A", .valueSet(Self.field("OBX-11"), values: ["F"])),
                     Rule(id: "B", .length(Self.field("OBX-11"), max: 1)),
                     Rule(id: "C", .pattern(Self.field("OBX-11"), prefix: "F", digits: 2))]
        #expect(try Self.found(rules, "OBX|1|ST|A^a^L||x||||||PP\r") == ["A OBX[1]-11~1.1", "B OBX[1]-11~1", "C OBX[1]-11~1.1"])
        let profile = try ConformanceProfile(id: "lab", versions: [.v2_5_1], rules: rules)
        #expect(profile.layers(for: .v2_5_1).count == 2)   // the two overrides on OBX-11; the length rides the first
    }

    @Test("A finding carries the rule's severity and the profile's citation, and never says AU")
    func findingShape() throws {
        let rule = Rule(id: "LAB-001", .required(Self.field("PID-8")), severity: .warning, section: "4.2", page: "17",
                        summary: "Sex is required on results")
        let profile = try ConformanceProfile(id: "example.lab", versions: [.v2_5_1], rules: [rule])
        let message = try Parser().parse(Self.wire("2.5.1", "PID|1||MRN12345678^^^HOSP^MR||DOE^JOHN\r"))
        let issue = try #require(Validator(layers: profile.layers(for: .v2_5_1)).validate(message).issues.first {
            $0.code == .profileConstraintViolation(localeRule: "LAB-001")
        })
        #expect(issue.severity == .warning)
        #expect(issue.citation == IssueCitation(source: .profile("example.lab"), rules: ["LAB-001"], section: "4.2", page: "17",
                                                summary: "Sex is required on results"))
        #expect(issue.message == "Profile rule violated at PID[1]-8: field is profile-required (example.lab usage = R) but missing (LAB-001)")
    }

    @Test("A profile applies to the versions it lists and to no others; 2.7 names the version it is validated as")
    func versions() throws {
        let rule = Rule(id: "R1", .required(Self.field("PID-8")))
        let missing = "PID|1||MRN12345678^^^HOSP^MR||DOE^JOHN\r"
        #expect(try Self.found([rule], missing, version: "2.5.1", versions: [.v2_5_1]) == ["R1 PID[1]-8"])
        #expect(try Self.found([rule], missing, version: "2.4", versions: [.v2_5_1]) == [])
        #expect(try Self.found([rule], missing, version: "2.7", versions: [.v2_7_1]) == ["R1 PID[1]-8"])
        #expect(try Self.found([rule], missing, version: "2.7.1", versions: [.v2_7]) == ["R1 PID[1]-8"])
    }

    @Test("A table rule admits the caller's local extension of that table")
    func tableExtension() throws {
        let profile = try ConformanceProfile(id: "lab", versions: [.v2_5_1], rules: [Rule(id: "R6", .valueSetFromTable(Self.field("PID-8"), table: "0001"))])
        let message = try Parser().parse(Self.wire("2.5.1", "PID|1||MRN12345678^^^HOSP^MR||DOE^JOHN||19800101|QQ\r"))
        var options = ValidationOptions()
        options.localTableExtensions = ["0001": ["QQ"]]
        let rules = Validator(options: options, layers: profile.layers(for: .v2_5_1)).validate(message).issues
            .filter { $0.code == .profileConstraintViolation(localeRule: "R6") }
        #expect(rules.isEmpty)
    }

    struct Refusal: Sendable, CustomTestStringConvertible {
        let error: ConformanceProfileError
        let id: String
        let versions: [Version]
        let rules: [Rule]
        init(_ error: ConformanceProfileError, _ id: String, _ versions: [Version], _ rules: [Rule]) {
            self.error = error; self.id = id; self.versions = versions; self.rules = rules
        }
        var testDescription: String { String(describing: error).prefix(60).description }
    }
    static let refusals: [Refusal] = [
        Refusal(.invalidIdentifier("bad id"), "bad id", [.v2_5_1], [Rule(id: "R1", .required(field("PID-8")))]),
        Refusal(.invalidIdentifier(""), "lab", [.v2_5_1], [Rule(id: "", .required(field("PID-8")))]),
        Refusal(.noVersions, "lab", [], [Rule(id: "R1", .required(field("PID-8")))]),
        Refusal(.duplicateRule(id: "R1"), "lab", [.v2_5_1], [Rule(id: "R1", .required(field("PID-8"))), Rule(id: "R1", .prohibited(field("PID-9")))]),
        Refusal(.conditionUnreadable(rule: "R1", atom: "PID-8 is nonsense"), "lab", [.v2_5_1], [Rule(id: "R1", .required(field("PID-8")), when: "PID-8 is nonsense")]),
        Refusal(.conditionUnreadable(rule: "R1", atom: "bogus"), "lab", [.v2_5_1], [Rule(id: "R1", .cardinality(segment: "OBX", matching: "bogus", max: 0))]),
        Refusal(.ruleInconsistent(rule: "R1", reason: "no components"), "lab", [.v2_5_1], [Rule(id: "R1", .requiredComponents(field("OBR-4"), components: []))]),
        Refusal(.ruleInconsistent(rule: "R1", reason: "component 0 is not 1 to 999"), "lab", [.v2_5_1], [Rule(id: "R1", .valueSet(field("OBX-3"), component: 0, values: ["L"]))]),
        Refusal(.ruleInconsistent(rule: "R1", reason: "no values"), "lab", [.v2_5_1], [Rule(id: "R1", .valueSet(field("OBX-3"), values: []))]),
        Refusal(.ruleInconsistent(rule: "R1", reason: "neither prefix nor digits"), "lab", [.v2_5_1], [Rule(id: "R1", .pattern(field("PID-3")))]),
        Refusal(.ruleInconsistent(rule: "R1", reason: "max 0 is below 1"), "lab", [.v2_5_1], [Rule(id: "R1", .length(field("OBX-5"), max: 0))]),
        Refusal(.ruleInconsistent(rule: "R1", reason: "'obx' is not a segment identifier"), "lab", [.v2_5_1], [Rule(id: "R1", .cardinality(segment: "obx", max: 0))]),
        Refusal(.ruleInconsistent(rule: "R1", reason: "min 3 and max 1 are not a range"), "lab", [.v2_5_1], [Rule(id: "R1", .cardinality(segment: "OBX", min: 3, max: 1))]),
        Refusal(.ruleInconsistent(rule: "R1", reason: "neither a minimum above 0 nor a maximum"), "lab", [.v2_5_1], [Rule(id: "R1", .cardinality(segment: "OBX"))]),
        Refusal(.tableNotDefined(rule: "R1", table: "9999", version: .v2_5_1), "lab", [.v2_5_1], [Rule(id: "R1", .valueSetFromTable(field("PID-8"), table: "9999"))]),
        Refusal(.tooLarge(what: "R1 values", limit: 2_000), "lab", [.v2_5_1], [Rule(id: "R1", .valueSet(field("PID-8"), values: Array(repeating: "A", count: 2_001)))]),
        Refusal(.tooLarge(what: "R1 condition", limit: 2_000), "lab", [.v2_5_1], [Rule(id: "R1", .required(field("PID-8")), when: String(repeating: "PID-8 populated AND ", count: 120) + "PID-8 populated")]),
    ]

    @Test("A profile with a fault is refused, with the fault", arguments: refusals)
    func refused(_ c: Refusal) {
        #expect(throws: c.error) { try ConformanceProfile(id: c.id, versions: c.versions, rules: c.rules) }
    }

    @Test("A field reference is SEG-n and nothing else")
    func fieldReference() {
        #expect(ConformanceProfile.FieldReference("PID-8") == ConformanceProfile.FieldReference(segment: "PID", field: 8))
        #expect(ConformanceProfile.FieldReference("ZA1-12")?.field == 12)
        for bad in ["PID", "PID-", "PID-0", "pid-8", "PID-8.1", "PIDX-8", "PID-1000", "PID--8", "PID-٣", "1ID-8", ""] {
            #expect(ConformanceProfile.FieldReference(bad) == nil, "\(bad)")
        }
    }

    @Test("The same profile is equal; a profile with no rules compiles to one empty layer and adds nothing")
    func equalityAndEmpty() throws {
        let rule = Rule(id: "R1", .required(Self.field("PID-8")))
        #expect(try ConformanceProfile(id: "lab", versions: [.v2_5_1], rules: [rule]) == ConformanceProfile(id: "lab", versions: [.v2_5_1], rules: [rule]))
        #expect(try Self.found([], Self.good) == [])
    }
}
