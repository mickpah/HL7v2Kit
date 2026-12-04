// ConformanceProfileJSONTests.swift
// #89, P18-3: a conformance profile loaded from the package's JSON format: the round trip, each document the
// loader refuses with its error, and the JSON Schema file held to the loader.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("A conformance profile loaded from JSON (#89)")
struct ConformanceProfileJSONTests {
    typealias Rule = ConformanceProfile.Rule
    static func field(_ text: String) -> ConformanceProfile.FieldReference { ConformanceProfile.FieldReference(text)! }

    static let example = """
    {
      "format": "hl7v2kit-conformance-profile",
      "formatVersion": 1,
      "id": "example.lab-results",
      "title": "Example laboratory results guide",
      "versions": ["2.5.1"],
      "rules": [
        { "id": "LAB-001", "kind": "required", "field": "PID-8",
          "when": "messageCode = ORU",
          "citation": { "section": "4.2", "page": "17", "summary": "Sex is required on results" } },
        { "id": "LAB-002", "kind": "prohibited", "field": "PID-19", "severity": "warning" },
        { "id": "LAB-003", "kind": "requiredComponents", "field": "OBR-4", "components": [1, 3] },
        { "id": "LAB-004", "kind": "valueSet", "field": "OBX-11", "values": ["F", "C", "P"] },
        { "id": "LAB-005", "kind": "valueSet", "field": "PV1-2", "table": "0004" },
        { "id": "LAB-006", "kind": "pattern", "field": "PID-3", "component": 1, "prefix": "MRN", "digits": 8 },
        { "id": "LAB-007", "kind": "length", "field": "OBX-5", "max": 4000 },
        { "id": "LAB-008", "kind": "cardinality", "segment": "OBX", "within": "OBR", "min": 1, "max": 50 },
        { "id": "LAB-009", "kind": "cardinality", "segment": "OBX", "matching": "OBX-11 = P", "max": 0, "severity": "info" },
        { "id": "LAB-010", "kind": "valueSet", "field": "OBX-3", "component": 3, "subcomponent": 1, "values": ["L"] },
        { "id": "LAB-011", "kind": "pattern", "field": "PID-18", "digits": 6, "allowEmpty": true },
        { "id": "LAB-012", "kind": "length", "field": "PID-5", "component": 1, "max": 30 }
      ]
    }
    """

    @Test("A document decodes to the profile the same parts build in code")
    func roundTrip() throws {
        let built = try ConformanceProfile(id: "example.lab-results", title: "Example laboratory results guide", versions: [.v2_5_1], rules: [
            Rule(id: "LAB-001", .required(Self.field("PID-8")), when: "messageCode = ORU", section: "4.2", page: "17", summary: "Sex is required on results"),
            Rule(id: "LAB-002", .prohibited(Self.field("PID-19")), severity: .warning),
            Rule(id: "LAB-003", .requiredComponents(Self.field("OBR-4"), components: [1, 3])),
            Rule(id: "LAB-004", .valueSet(Self.field("OBX-11"), values: ["F", "C", "P"])),
            Rule(id: "LAB-005", .valueSetFromTable(Self.field("PV1-2"), table: "0004")),
            Rule(id: "LAB-006", .pattern(Self.field("PID-3"), component: 1, prefix: "MRN", digits: 8)),
            Rule(id: "LAB-007", .length(Self.field("OBX-5"), max: 4000)),
            Rule(id: "LAB-008", .cardinality(segment: "OBX", within: .observationGroup, min: 1, max: 50)),
            Rule(id: "LAB-009", .cardinality(segment: "OBX", matching: "OBX-11 = P", max: 0), severity: .info),
            Rule(id: "LAB-010", .valueSet(Self.field("OBX-3"), component: 3, subcomponent: 1, values: ["L"])),
            Rule(id: "LAB-011", .pattern(Self.field("PID-18"), digits: 6, allowEmpty: true)),
            Rule(id: "LAB-012", .length(Self.field("PID-5"), component: 1, max: 30)),
        ])
        #expect(try ConformanceProfile(json: Data(Self.example.utf8)) == built)
    }

    // MARK: Refusals

    /// The smallest document the loader accepts, changed by `change`.
    static func document(_ change: (inout [String: Any]) -> Void = { _ in }) -> Data {
        var top: [String: Any] = [
            "format": "hl7v2kit-conformance-profile", "formatVersion": 1, "id": "lab", "versions": ["2.5.1"],
            "rules": [["id": "R1", "kind": "required", "field": "PID-8"]],
        ]
        change(&top)
        return try! JSONSerialization.data(withJSONObject: top)
    }
    /// The smallest document with its one rule replaced by `rule`.
    static func rule(_ rule: [String: Any]) -> Data { document { $0["rules"] = [rule] } }
    /// The smallest document's rule with `extra` keys set over it.
    static func ruleWith(_ extra: [String: Any]) -> Data {
        rule(["id": "R1", "kind": "required", "field": "PID-8"].merging(extra) { $1 })
    }

    struct Refusal: Sendable, CustomTestStringConvertible {
        let name: String
        let data: Data
        let error: ConformanceProfileError
        /// Whether the fault is one of form, which the JSON Schema must also refuse.
        let ofForm: Bool
        init(_ name: String, _ data: Data, _ error: ConformanceProfileError, ofForm: Bool = true) {
            self.name = name; self.data = data; self.error = error; self.ofForm = ofForm
        }
        var testDescription: String { name }
    }
    static func malformed(_ path: String, _ reason: String) -> ConformanceProfileError { .malformed(path: path, reason: reason) }

    static let refusals: [Refusal] = [
        Refusal("not JSON", Data("nope".utf8), malformed("", "not JSON"), ofForm: false),
        Refusal("empty", Data(), malformed("", "not JSON"), ofForm: false),
        Refusal("an array", Data("[]".utf8), malformed("", "not an object")),
        Refusal("no format", document { $0["format"] = nil }, .notAProfile),
        Refusal("another format", document { $0["format"] = "fhir-profile" }, .notAProfile),
        Refusal("format version 2", document { $0["formatVersion"] = 2 }, .unsupportedFormatVersion(2)),
        Refusal("format version as text", document { $0["formatVersion"] = "1" }, malformed("formatVersion", "not an integer")),
        Refusal("format version as a boolean", document { $0["formatVersion"] = true }, malformed("formatVersion", "not an integer")),
        Refusal("no format version", document { $0["formatVersion"] = nil }, malformed("formatVersion", "missing")),
        Refusal("an unknown top key", document { $0["rule"] = [] as [Any] }, malformed("rule", "unknown key")),
        Refusal("no id", document { $0["id"] = nil }, malformed("id", "missing")),
        Refusal("id as a number", document { $0["id"] = 7 }, malformed("id", "not a string")),
        Refusal("an id with a space", document { $0["id"] = "my lab" }, .invalidIdentifier("my lab")),
        Refusal("title too long", document { $0["title"] = String(repeating: "t", count: 201) }, .tooLarge(what: "title", limit: 200)),
        Refusal("an unknown version", document { $0["versions"] = ["2.2"] }, .unknownVersion("2.2")),
        Refusal("no versions", document { $0["versions"] = [] as [Any] }, .noVersions),
        Refusal("versions as text", document { $0["versions"] = "2.5.1" }, malformed("versions", "not an array")),
        Refusal("a version as a number", document { $0["versions"] = [2.5] }, malformed("versions[0]", "not a string")),
        Refusal("no rules key", document { $0["rules"] = nil }, malformed("rules", "missing")),
        Refusal("a rule that is not an object", document { $0["rules"] = ["required"] }, malformed("rules[0]", "not an object")),
        Refusal("too many rules", document { $0["rules"] = Array(repeating: ["id": "R1", "kind": "required", "field": "PID-8"], count: 10_001) },
                .tooLarge(what: "rules", limit: 10_000)),
        Refusal("a rule with no id", rule(["kind": "required", "field": "PID-8"]), malformed("rules[0].id", "missing")),
        Refusal("a rule id with a slash", ruleWith(["id": "R/1"]), .invalidIdentifier("R/1")),
        Refusal("a rule with no kind", rule(["id": "R1", "field": "PID-8"]), malformed("rules[0].kind", "missing")),
        Refusal("an unknown kind", ruleWith(["kind": "regex"]), malformed("rules[0].kind", "unknown kind")),
        Refusal("a misspelt key", ruleWith(["whenn": "messageCode = ORU"]), malformed("rules[0].whenn", "unknown key")),
        Refusal("a key of another kind", ruleWith(["components": [1]]), malformed("rules[0].components", "unknown key")),
        Refusal("no field", rule(["id": "R1", "kind": "required"]), .ruleIncomplete(rule: "R1", missing: "field")),
        Refusal("a field that does not read", ruleWith(["field": "PID8"]), .fieldUnreadable(rule: "R1", value: "PID8")),
        Refusal("field 0", ruleWith(["field": "PID-0"]), .fieldUnreadable(rule: "R1", value: "PID-0")),
        Refusal("a fractional component", rule(["id": "R1", "kind": "length", "field": "PID-5", "component": 1.5, "max": 3]),
                malformed("rules[0].component", "not an integer")),
        Refusal("a component as text", rule(["id": "R1", "kind": "length", "field": "PID-5", "component": "1", "max": 3]),
                malformed("rules[0].component", "not an integer")),
        Refusal("component 0", rule(["id": "R1", "kind": "length", "field": "PID-5", "component": 0, "max": 3]),
                .ruleInconsistent(rule: "R1", reason: "component 0 is not 1 to 999")),
        Refusal("components with text", rule(["id": "R1", "kind": "requiredComponents", "field": "OBR-4", "components": [1, "3"]]),
                malformed("rules[0].components[1]", "not an integer")),
        Refusal("no components", rule(["id": "R1", "kind": "requiredComponents", "field": "OBR-4"]), .ruleIncomplete(rule: "R1", missing: "components")),
        Refusal("a value set with neither", rule(["id": "R1", "kind": "valueSet", "field": "OBX-11"]), .ruleIncomplete(rule: "R1", missing: "values or table")),
        Refusal("a value set with both", rule(["id": "R1", "kind": "valueSet", "field": "OBX-11", "values": ["F"], "table": "0085"]),
                .ruleInconsistent(rule: "R1", reason: "both values and table")),
        Refusal("too many values", rule(["id": "R1", "kind": "valueSet", "field": "OBX-11", "values": Array(repeating: "F", count: 2_001)]),
                .tooLarge(what: "R1 values", limit: 2_000)),
        Refusal("a value as a number", rule(["id": "R1", "kind": "valueSet", "field": "OBX-11", "values": [1]]), malformed("rules[0].values[0]", "not a string")),
        Refusal("allowEmpty as a number", rule(["id": "R1", "kind": "pattern", "field": "PID-3", "digits": 8, "allowEmpty": 1]),
                malformed("rules[0].allowEmpty", "not a boolean")),
        Refusal("a length with no max", rule(["id": "R1", "kind": "length", "field": "OBX-5"]), .ruleIncomplete(rule: "R1", missing: "max")),
        Refusal("a cardinality with no segment", rule(["id": "R1", "kind": "cardinality", "max": 1]), .ruleIncomplete(rule: "R1", missing: "segment")),
        Refusal("a cardinality with a field", rule(["id": "R1", "kind": "cardinality", "segment": "OBX", "field": "OBX-1", "max": 1]),
                malformed("rules[0].field", "unknown key")),
        Refusal("an unknown scope", rule(["id": "R1", "kind": "cardinality", "segment": "OBX", "within": "PID", "max": 1]),
                malformed("rules[0].within", "not message, ORC or OBR")),
        Refusal("an unknown severity", ruleWith(["severity": "fatal"]), malformed("rules[0].severity", "not error, warning or info")),
        Refusal("a citation that is not an object", ruleWith(["citation": "4.2"]), malformed("rules[0].citation", "not an object")),
        Refusal("an unknown citation key", ruleWith(["citation": ["chapter": "4"]]), malformed("rules[0].citation.chapter", "unknown key")),
        Refusal("a page as a number", ruleWith(["citation": ["page": 17]]), malformed("rules[0].citation.page", "not a string")),
        Refusal("a summary too long", ruleWith(["citation": ["summary": String(repeating: "s", count: 201)]]),
                .tooLarge(what: "rules[0].citation.summary", limit: 200)),
        // Faults of meaning: the schema cannot see these; the checks every profile gets refuse them.
        Refusal("a condition that does not parse", ruleWith(["when": "PID-8 ~~ F"]), .conditionUnreadable(rule: "R1", atom: "PID-8 ~~ F"), ofForm: false),
        Refusal("a duplicate rule", document { $0["rules"] = Array(repeating: ["id": "R1", "kind": "required", "field": "PID-8"], count: 2) },
                .duplicateRule(id: "R1"), ofForm: false),
        Refusal("a table the version does not define", rule(["id": "R1", "kind": "valueSet", "field": "PID-8", "table": "9999"]),
                .tableNotDefined(rule: "R1", table: "9999", version: .v2_5_1), ofForm: false),
        Refusal("a pattern with neither part", rule(["id": "R1", "kind": "pattern", "field": "PID-3"]),
                .ruleInconsistent(rule: "R1", reason: "neither prefix nor digits"), ofForm: false),
        Refusal("a cardinality with no bound", rule(["id": "R1", "kind": "cardinality", "segment": "OBX"]),
                .ruleInconsistent(rule: "R1", reason: "neither a minimum above 0 nor a maximum"), ofForm: false),
    ]

    @Test("The smallest document loads") func smallest() throws {
        let profile = try ConformanceProfile(json: Self.document())
        #expect(profile.id == "lab" && profile.title == nil && profile.rules == [Rule(id: "R1", .required(Self.field("PID-8")))])
    }

    @Test("Each faulty document is refused with its own error", arguments: refusals)
    func refused(_ refusal: Refusal) {
        #expect(throws: refusal.error) { try ConformanceProfile(json: refusal.data) }
    }

    @Test("A document over 4 MB is refused before it is read")
    func tooLarge() {
        let data = Data(repeating: UInt8(ascii: " "), count: 4 * 1024 * 1024 + 1)
        #expect(throws: ConformanceProfileError.tooLarge(what: "document", limit: 4 * 1024 * 1024)) { try ConformanceProfile(json: data) }
    }

    @Test("An error quotes at most 64 characters of the document")
    func quotedTextIsBounded() {
        let long = String(repeating: "9", count: 5_000)
        #expect(throws: ConformanceProfileError.unknownVersion(String(long.prefix(64)))) {
            try ConformanceProfile(json: Self.document { $0["versions"] = [long] })
        }
    }

    @Test("Every JSON example in the Conformance profiles article loads, and the schema accepts it")
    func articleExamples() throws {
        let article = try String(contentsOf: Self.schemaURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/HL7v2Kit/HL7v2Kit.docc/ConformanceProfiles.md"), encoding: .utf8)
        let blocks = article.components(separatedBy: "```json\n").dropFirst().compactMap { $0.components(separatedBy: "\n```").first }
        #expect(!blocks.isEmpty)
        for block in blocks {
            #expect(throws: Never.self) { try ConformanceProfile(json: Data(block.utf8)) }
            #expect(try Self.accepts(Self.schema(), Data(block.utf8)))
        }
    }

    @Test("The article's gotchas hold: a rule on an absent segment, or on a Z-segment with no grammar, is silent")
    func articleGotchas() throws {
        let profile = try ConformanceProfile(id: "lab", versions: [.v2_5_1], rules: [
            Rule(id: "R1", .required(Self.field("PV1-2"))), Rule(id: "R2", .required(Self.field("ZZZ-1"))),
        ])
        let message = try Parser().parse("MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||ORU^R01|MSG00001|P|2.5.1\rPID|1||1^^^H^MR||DOE^J\rZZZ|\r")
        let cited = Validator(profiles: [profile]).validate(message).issues.filter { if case .profile? = $0.citation?.source { true } else { false } }
        #expect(cited.isEmpty, "\(cited.map(\.message))")
    }

    // MARK: The JSON Schema

    static let schemaURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("docs/conformance-profile-v1.schema.json")
    static func schema() throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: schemaURL)) as? [String: Any])
    }
    static func accepts(_ schema: [String: Any], _ data: Data) throws -> Bool {
        MiniSchema(root: schema).valid(try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed), schema)
    }

    @Test("The schema accepts what the loader accepts")
    func schemaAccepts() throws {
        let schema = try Self.schema()
        #expect(try Self.accepts(schema, Data(Self.example.utf8)))
        #expect(try Self.accepts(schema, Self.document()))
        // Each rule of the example alone, so one kind's branch cannot hide behind another's.
        let top = try #require(try JSONSerialization.jsonObject(with: Data(Self.example.utf8)) as? [String: Any])
        for rule in try #require(top["rules"] as? [[String: Any]]) {
            let data = Self.rule(rule)
            #expect(throws: Never.self) { try ConformanceProfile(json: data) }
            #expect(try Self.accepts(schema, data), "\(rule["id"] ?? "")")
        }
    }

    @Test("The schema refuses each fault of form the loader refuses", arguments: refusals.filter(\.ofForm))
    func schemaRefuses(_ refusal: Refusal) throws {
        #expect(try !Self.accepts(Self.schema(), refusal.data))
    }

    @Test("The schema's versions, kinds and limits are the loader's")
    func schemaAgrees() throws {
        let schema = try Self.schema()
        let properties = try #require(schema["properties"] as? [String: Any])
        let versions = try #require(((properties["versions"] as? [String: Any])?["items"] as? [String: Any])?["enum"] as? [String])
        #expect(versions == Version.allCases.map(\.rawValue))
        #expect((properties["versions"] as? [String: Any])?["maxItems"] as? Int == Version.allCases.count)
        let rules = try #require(properties["rules"] as? [String: Any])
        #expect(rules["maxItems"] as? Int == ConformanceProfile.Limit.rules)
        let branches = try #require((rules["items"] as? [String: Any])?["oneOf"] as? [[String: Any]])
        let kinds = branches.compactMap { (($0["properties"] as? [String: Any])?["kind"] as? [String: Any])?["const"] as? String }
        #expect(Set(kinds) == Set(ConformanceProfile.jsonKinds) && kinds.count == branches.count)
        let defs = try #require(schema["$defs"] as? [String: Any])
        #expect((defs["text"] as? [String: Any])?["maxLength"] as? Int == ConformanceProfile.Limit.text)
        #expect((defs["condition"] as? [String: Any])?["maxLength"] as? Int == ConformanceProfile.Limit.condition)
    }
}

/// The part of JSON Schema the profile schema uses, enough to hold the file to the loader. An unknown keyword
/// fails every document, so the schema cannot grow past what is checked here.
struct MiniSchema {
    let root: [String: Any]
    static let keywords: Set<String> = [
        "$schema", "$id", "$defs", "$ref", "title", "description", "type", "const", "enum", "required", "properties",
        "additionalProperties", "items", "minItems", "maxItems", "minLength", "maxLength", "minimum", "maximum", "pattern", "oneOf",
    ]

    static func integer(_ value: Any) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number as? Int
    }
    static func boolean(_ value: Any) -> Bool { (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false }

    func valid(_ value: Any, _ schema: [String: Any]) -> Bool {
        guard Set(schema.keys).isSubset(of: Self.keywords) else { return false }
        if let ref = schema["$ref"] as? String {
            guard ref.hasPrefix("#/$defs/"), let target = (root["$defs"] as? [String: Any])?[String(ref.dropFirst(8))] as? [String: Any],
                  valid(value, target) else { return false }
        }
        if let type = schema["type"] as? String {
            let matches: Bool = switch type {
            case "object": value is [String: Any]
            case "array": value is [Any]
            case "string": value is String
            case "integer": Self.integer(value) != nil
            case "boolean": Self.boolean(value)
            default: false
            }
            guard matches else { return false }
        }
        if let const = schema["const"] { guard (value as? NSObject) == (const as? NSObject), Self.boolean(value) == Self.boolean(const) else { return false } }
        if let allowed = schema["enum"] as? [String] { guard let text = value as? String, allowed.contains(text) else { return false } }
        if let object = value as? [String: Any] {
            let properties = schema["properties"] as? [String: Any] ?? [:]
            for key in schema["required"] as? [String] ?? [] where object[key] == nil { return false }
            for (key, member) in object {
                if let sub = properties[key] as? [String: Any] { guard valid(member, sub) else { return false } }
                else if schema["additionalProperties"] as? Bool == false { return false }
            }
        }
        if let array = value as? [Any] {
            if let min = schema["minItems"] as? Int, array.count < min { return false }
            if let max = schema["maxItems"] as? Int, array.count > max { return false }
            if let items = schema["items"] as? [String: Any] { guard array.allSatisfy({ valid($0, items) }) else { return false } }
        }
        if let text = value as? String {
            if let min = schema["minLength"] as? Int, text.unicodeScalars.count < min { return false }
            if let max = schema["maxLength"] as? Int, text.unicodeScalars.count > max { return false }
            if let pattern = schema["pattern"] as? String {
                guard let regex = try? NSRegularExpression(pattern: pattern),
                      regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil else { return false }
            }
        }
        if let number = Self.integer(value) {
            if let min = schema["minimum"] as? Int, number < min { return false }
            if let max = schema["maximum"] as? Int, number > max { return false }
        }
        if let branches = schema["oneOf"] as? [[String: Any]] { guard branches.filter({ valid(value, $0) }).count == 1 else { return false } }
        return true
    }
}
