// ConformanceProfileReviewTests.swift
// #89, P18-7: what the review of the conformance profile work found, each held by a test that failed before
// its fix. Synthetic messages only.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Conformance profiles: review findings (#89)")
struct ConformanceProfileReviewTests {
    typealias Rule = ConformanceProfile.Rule
    static func field(_ text: String) -> ConformanceProfile.FieldReference { ConformanceProfile.FieldReference(text)! }
    static func wire(_ body: String, version: String = "2.5.1") -> String {
        "MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||ORU^R01|MSG00001|P|\(version)\r" + body
    }
    static func profile(id: String = "lab", versions: [Version] = [.v2_5_1], _ rules: [Rule]) throws -> ConformanceProfile {
        try ConformanceProfile(id: id, versions: versions, rules: rules)
    }
    /// The caller's findings as "profile rule path severity".
    static func cited(_ profiles: [ConformanceProfile], _ wire: String, locale: HL7Locale = .international) throws -> [String] {
        Validator(locale: locale, profiles: profiles).validate(try Parser().parse(wire)).issues.compactMap { issue in
            guard case .profile(let id)? = issue.citation?.source else { return nil }
            return "\(id) \(issue.citation?.rules.first ?? "") \(issue.location.pathDescription) \(issue.severity)"
        }
    }

    // MARK: Loading

    @Test("A deeply nested document is refused on a thread with a small stack, not a crash", arguments: ["{\"a\":", "[", "[{\"a\":"])
    func deepNesting(_ unit: String) async {
        let data = Data(String(repeating: unit, count: 100_000).utf8)
        let error = await withCheckedContinuation { (done: CheckedContinuation<ConformanceProfileError?, Never>) in
            let thread = Thread {
                do throws(ConformanceProfileError) { _ = try ConformanceProfile(json: data); done.resume(returning: nil) } catch { done.resume(returning: error) }
            }
            thread.stackSize = 512 * 1024
            thread.start()
        }
        #expect(error == .malformed(path: "", reason: "nested too deeply"))
    }

    @Test("Brackets inside a string do not count as nesting")
    func bracketsInStrings() throws {
        let title = String(repeating: "[{", count: 40) + "\\\"" + String(repeating: "[", count: 40)
        let json = "{\"format\":\"hl7v2kit-conformance-profile\",\"formatVersion\":1,\"id\":\"lab\",\"title\":\"\(title)\",\"versions\":[\"2.5.1\"],\"rules\":[]}"
        #expect(try ConformanceProfile(json: Data(json.utf8)).title?.count == 121)
    }

    @Test("A document in UTF-16 or UTF-32 is refused: the nesting count reads UTF-8", arguments: [String.Encoding.utf16LittleEndian, .utf16, .utf32LittleEndian])
    func otherEncodings(_ encoding: String.Encoding) throws {
        let json = "{\"format\":\"hl7v2kit-conformance-profile\",\"formatVersion\":1,\"id\":\"lab\",\"versions\":[\"2.5.1\"],\"rules\":[]}"
        #expect(try ConformanceProfile(json: Data(json.utf8)).id == "lab")
        #expect(throws: ConformanceProfileError.malformed(path: "", reason: "not UTF-8")) {
            try ConformanceProfile(json: try #require(json.data(using: encoding)))
        }
    }

    @Test("A quoted text is bounded in Unicode scalars, not characters")
    func quotedCombiningMarks() {
        do {
            _ = try Self.profile(id: "a" + String(repeating: "\u{301}", count: 1_000), [])
            Issue.record("an identifier of combining marks loaded")
        } catch {
            guard case .invalidIdentifier(let text) = error as? ConformanceProfileError else { Issue.record("\(error)"); return }
            #expect(text.unicodeScalars.count == 64)
        }
    }

    @Test("Two profiles of one identifier: a cardinality finding cites the profile that holds its rule")
    func sharedIdentifierCitation() throws {
        let body = "PID|1||1^^^H^MR||DOE^J\rOBR|1|||GLU^Glucose^L\rOBX|1|ST|A^a^L||x||||||F\rNTE|1||note\r"
        let first = try Self.profile(id: "p", [Rule(id: "C1", .cardinality(segment: "NTE", max: 0), section: "1")])
        let second = try Self.profile(id: "p", [Rule(id: "C2", .cardinality(segment: "OBX", max: 0), section: "2")])
        let issues = Validator(profiles: [first, second]).validate(try Parser().parse(Self.wire(body))).issues
        #expect(issues.compactMap { $0.citation }.filter { $0.source == .profile("p") }.map { "\($0.rules) \($0.section ?? "-")" }.sorted() == ["[\"C1\"] 1", "[\"C2\"] 2"])
    }

    @Test("An error quotes at most 64 characters, whichever it is")
    func quotedTextIsBounded() {
        let long = String(repeating: "x", count: 150)
        let condition = "PID-8 ~~ " + String(repeating: "y", count: 1_500)
        #expect(throws: ConformanceProfileError.conditionUnreadable(rule: "R1", atom: String(condition.prefix(64)))) {
            try Self.profile([Rule(id: "R1", .required(Self.field("PID-8")), when: condition)])
        }
        #expect(throws: ConformanceProfileError.tableNotDefined(rule: "R1", table: String(long.prefix(64)), version: .v2_5_1)) {
            try Self.profile([Rule(id: "R1", .valueSetFromTable(Self.field("PID-8"), table: long))])
        }
        #expect(throws: ConformanceProfileError.invalidIdentifier(String(long.prefix(64)))) { try Self.profile(id: long, []) }
        do {
            _ = try Self.profile([Rule(id: "R1", .cardinality(segment: long, max: 1))])
            Issue.record("a 150-character segment loaded")
        } catch { #expect(String(describing: error).count < 200) }
    }

    @Test("A rule on a field the listed version's segment does not define is refused")
    func fieldOutsideTheGrammar() throws {
        #expect(throws: ConformanceProfileError.fieldNotDefined(rule: "R1", field: "PID-45", version: .v2_5_1)) {
            try Self.profile([Rule(id: "R1", .required(Self.field("PID-45")))])
        }
        #expect(throws: ConformanceProfileError.fieldNotDefined(rule: "R1", field: "PID-39", version: .v2_3)) {
            try Self.profile(versions: [.v2_5_1, .v2_3], [Rule(id: "R1", .length(Self.field("PID-39"), max: 5))])
        }
        // A segment the version does not define at all (a Z-segment among them) is not refused: it is checked
        // where the caller supplies its grammar.
        _ = try Self.profile([Rule(id: "R1", .required(Self.field("ZZZ-45"))), Rule(id: "R2", .required(Self.field("PID-39")))])
    }

    @Test("At most 32 rules may speak of one field and 1,000 may count segments; the code initialiser bounds its versions")
    func limitsOnRules() throws {
        func rules(_ count: Int) -> [Rule] { (0..<count).map { Rule(id: "R\($0)", .length(Self.field("PID-5"), max: 10 + $0)) } }
        _ = try Self.profile(rules(32))
        #expect(throws: ConformanceProfileError.tooLarge(what: "rules on PID-5", limit: 32)) { try Self.profile(rules(33)) }
        let counts = (0..<1_001).map { (n: Int) in Rule(id: "C\(n)", .cardinality(segment: "OBX", max: n)) }
        _ = try Self.profile(Array(counts.dropLast()))
        #expect(throws: ConformanceProfileError.tooLarge(what: "cardinality rules", limit: 1_000)) { try Self.profile(counts) }
        #expect(throws: ConformanceProfileError.tooLarge(what: "versions", limit: Version.allCases.count)) {
            try Self.profile(versions: Version.allCases + [.v2_4], [])
        }
    }

    // MARK: Rules

    @Test("Cardinality rules of one shape each report, within a profile, across profiles and beside the AU rule")
    func cardinalityRulesOfOneShape() throws {
        let body = "PID|1||1^^^H^MR||DOE^J\rOBR|1|||GLU^Glucose^L\rOBX|1|ST|A^a^L||x||||||F\rNTE|1||note\r"
        let rules = [
            Rule(id: "C1", .cardinality(segment: "NTE", max: 0)), Rule(id: "C2", .cardinality(segment: "NTE", max: 0), severity: .warning),
            Rule(id: "C3", .cardinality(segment: "NTE", max: 0), when: "messageCode = ORU"),
            Rule(id: "C4", .cardinality(segment: "NTE", max: 0), when: "messageCode = ADT"),
        ]
        // A cardinality finding is an error whatever severity its rule gives.
        #expect(try Self.cited([Self.profile(rules)], Self.wire(body)) == ["lab C1 MSH[1] error", "lab C2 MSH[1] error", "lab C3 MSH[1] error"])
        let two = [try Self.profile(id: "a", [rules[0]]), try Self.profile(id: "b", [rules[0]])]
        #expect(try Self.cited(two, Self.wire(body)) == ["a C1 MSH[1] error", "b C1 MSH[1] error"])

        // HL7au:000023 forbids NTE in a result's observation group; a caller's rule of the same shape still reports.
        let grouped = try Self.profile(versions: [.v2_4], [Rule(id: "C1", .cardinality(segment: "NTE", within: .observationGroup, max: 0))])
        let message = try Parser().parse(Self.wire(body, version: "2.4"))
        let au = Validator(locale: .auLocalisation).validate(message).issues
        let both = Validator(locale: .auLocalisation, profiles: [grouped]).validate(message).issues
        #expect(au.contains { if case .segmentCardinalityAboveMaximum = $0.code { true } else { false } }, "the AU rule did not fire, so nothing is shown")
        #expect(both.filter { if case .profile? = $0.citation?.source { false } else { true } } == au)
        #expect(try Self.cited([grouped], Self.wire(body, version: "2.4"), locale: .auLocalisation) == ["lab C1 OBR[1] error"])
    }

    @Test("A minimum with no matching condition says nothing of matching")
    func minimumWording() throws {
        let report = Validator(profiles: [try Self.profile([Rule(id: "C5", .cardinality(segment: "OBX", min: 1))])])
            .validate(try Parser().parse(Self.wire("PID|1||1^^^H^MR||DOE^J\r")))
        let issue = try #require(report.issues.first { $0.citation?.rules == ["C5"] })
        #expect(issue.message == "Group requires at least 1 OBX segment(s); found 0 (C5)")
    }

    @Test("A count within each ORC group")
    func withinOrderGroup() throws {
        // The group is the one the version's message structure gives: in ORU^R01 an ORC heads one order, with
        // its OBR and that OBR's OBX.
        let rule = Rule(id: "C6", .cardinality(segment: "OBX", within: .orderGroup, max: 1))
        let obx = "OBX|1|ST|A^a^L||x||||||F\r"
        let body = "PID|1||1^^^H^MR||DOE^J\rORC|NW\rOBR|1|||A^a^L\r\(obx)ORC|NW\rOBR|1|||A^a^L\r\(obx)\(obx)"
        let profile = try Self.profile([rule])
        #expect(try Self.cited([profile], Self.wire(body)) == ["lab C6 ORC[2] error"])
    }

    @Test("A pattern's digits are ASCII digits, and allowEmpty admits an empty component of a populated field")
    func patterns() throws {
        let digits = Rule(id: "P1", .pattern(Self.field("PID-3"), component: 1, digits: 3))
        #expect(try Self.cited([Self.profile([digits])], Self.wire("PID|1||345^^^H^MR\r")) == [])
        #expect(try Self.cited([Self.profile([digits])], Self.wire("PID|1||\u{0663}\u{0664}\u{0665}^^^H^MR\r")) == ["lab P1 PID[1]-3~1.1 error"])
        let strict = Rule(id: "P2", .pattern(Self.field("PID-3"), component: 2, digits: 1))
        let lax = Rule(id: "P3", .pattern(Self.field("PID-3"), component: 2, digits: 1, allowEmpty: true))
        #expect(try Self.cited([Self.profile([strict, lax])], Self.wire("PID|1||345^^^H^MR\r")) == ["lab P2 PID[1]-3~1.2 error"])
        #expect(try Self.cited([Self.profile([strict, lax])], Self.wire("PID|1||345^7^^H^MR\r")) == [])
    }

    @Test("A value set reads the subcomponent it names, and an empty component of a populated field is outside the set")
    func valueSets() throws {
        let sub = Rule(id: "V1", .valueSet(Self.field("PID-3"), component: 4, subcomponent: 2, values: ["OID"]))
        #expect(try Self.cited([Self.profile([sub])], Self.wire("PID|1||345^^^H&OID&ISO^MR\r")) == [])
        #expect(try Self.cited([Self.profile([sub])], Self.wire("PID|1||345^^^OID&H&ISO^MR\r")).count == 1)
        let component = Rule(id: "V2", .valueSet(Self.field("PID-3"), component: 4, values: ["HOSP"]))
        #expect(try Self.cited([Self.profile([component])], Self.wire("PID|1||345\r")) == ["lab V2 PID[1]-3~1.4 error"])
    }

    // MARK: Cost

    @Test("A profile at its limits validates a long message in bounded time")
    func cost() throws {
        // A rule on every field of every segment v2.5.1 defines, 32 on one field, and 1,000 counts with a condition.
        var rules: [Rule] = []
        for (segment, grammar) in SegmentGrammarTable.table(for: .v2_5_1).sorted(by: { $0.key < $1.key }) {
            for field in grammar.fields where rules.count < 9_000 && field.index >= 3 {
                guard let reference = ConformanceProfile.FieldReference(segment: segment, field: field.index) else { continue }
                rules.append(Rule(id: "F\(rules.count)", .length(reference, max: 100_000), when: "messageCode = ORU"))
            }
        }
        rules += (0..<31).map { Rule(id: "P\($0)", .pattern(Self.field("OBX-5"), prefix: "x")) }
        rules += (0..<1_000).map { (n: Int) in Rule(id: "C\(n)", .cardinality(segment: "OBX", matching: "OBX-11 = P", max: n)) }
        let profile = try Self.profile(rules)
        let body = "PID|1||1^^^H^MR||DOE^J\rOBR|1|||GLU^Glucose^L\r" + (1...500).map { "OBX|\($0)|ST|A^a^L||x||||||F\r" }.joined()
        let message = try Parser().parse(Self.wire(body))
        let validator = Validator(profiles: [profile])
        let clock = ContinuousClock()
        let plain = clock.measure { _ = Validator().validate(message) }
        let layered = clock.measure { #expect(validator.validate(message).issues.contains { $0.citation?.source == .profile("lab") } == false) }
        // Before the fix this ratio was in the hundreds; the bound is loose so a busy machine does not fail it.
        #expect(layered < plain * 40 + .seconds(2), "plain \(plain), with the profile \(layered)")
    }
}
