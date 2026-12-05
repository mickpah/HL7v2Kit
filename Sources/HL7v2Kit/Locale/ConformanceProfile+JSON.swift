// ConformanceProfile+JSON.swift
// #89: a conformance profile loaded from the package's own JSON format (`hl7v2kit-conformance-profile`,
// version 1; the Conformance profiles article gives every key, `docs/conformance-profile-v1.schema.json` its
// form). A document is input from outside: it is bounded before it is read, an unknown key fails the load (a
// misspelt rule must not silently do nothing), and every fault is a ConformanceProfileError, never a trap.

import Foundation

extension ConformanceProfile {
    static let jsonFormat = "hl7v2kit-conformance-profile"
    /// The `kind` values of format version 1.
    static let jsonKinds = ["required", "prohibited", "requiredComponents", "valueSet", "pattern", "length", "cardinality"]

    /// A profile loaded from a JSON document in the package's profile format, version 1, and checked as
    /// ``init(id:title:versions:rules:)`` checks one. Throws the first fault found.
    ///
    /// The document is UTF-8, at most 4 MB and nested at most 16 deep. A key the format does not give fails the
    /// load. Where a key is given twice in one object, one of them is read; which is not defined.
    public init(json: Data) throws(ConformanceProfileError) {
        guard json.count <= Limit.document else { throw .tooLarge(what: "document", limit: Limit.document) }
        // The nesting count below reads UTF-8. Foundation's reader also takes UTF-16 and UTF-32, where a quote's
        // byte may sit inside a character; every JSON document in those has a zero byte, and none in UTF-8 has.
        guard !json.contains(0) else { throw .malformed(path: "", reason: "not UTF-8") }
        // Foundation's reader recurses once per nested object and overruns a 512 KB thread stack before its own
        // depth limit answers, so depth is bounded here first.
        guard Self.nesting(of: json) <= Limit.nesting else { throw .malformed(path: "", reason: "nested too deeply") }
        guard let parsed = try? JSONSerialization.jsonObject(with: json, options: .fragmentsAllowed) else {
            throw .malformed(path: "", reason: "not JSON")
        }
        var top = try JSONObject(parsed, path: "")
        guard top.take("format") as? String == Self.jsonFormat else { throw .notAProfile }
        guard let formatVersion = try top.int("formatVersion") else { throw .malformed(path: "formatVersion", reason: "missing") }
        guard formatVersion == 1 else { throw .unsupportedFormatVersion(formatVersion) }
        guard let id = try top.string("id") else { throw .malformed(path: "id", reason: "missing") }
        guard Self.isIdentifier(id) else { throw .invalidIdentifier(Self.quoted(id)) }
        let title = try top.string("title", limit: Limit.text)
        guard let versionNames = try top.array("versions") else { throw .malformed(path: "versions", reason: "missing") }
        guard versionNames.count <= Version.allCases.count else { throw .tooLarge(what: "versions", limit: Version.allCases.count) }
        var versions: [Version] = []
        for (index, value) in versionNames.enumerated() {
            let name = try Self.text(value, path: "versions[\(index)]")
            guard let version = Version(rawValue: name) else { throw .unknownVersion(Self.quoted(name)) }
            versions.append(version)
        }
        guard let ruleValues = try top.array("rules") else { throw .malformed(path: "rules", reason: "missing") }
        guard ruleValues.count <= Limit.rules else { throw .tooLarge(what: "rules", limit: Limit.rules) }
        try top.finish()
        var rules: [Rule] = []
        for (index, value) in ruleValues.enumerated() { rules.append(try Self.rule(value, path: "rules[\(index)]")) }
        try self.init(id: id, title: title, versions: versions, rules: rules)
    }

    /// The deepest nesting of objects and arrays in `json`, read in one pass; brackets inside a string do not
    /// count. Unbalanced closers only lower the count, and the JSON reader refuses such a document.
    static func nesting(of json: Data) -> Int {
        var depth = 0, deepest = 0, inString = false, escaped = false
        for byte in json {
            if inString {
                if escaped { escaped = false } else if byte == UInt8(ascii: "\\") { escaped = true } else if byte == UInt8(ascii: "\"") { inString = false }
            } else if byte == UInt8(ascii: "\"") {
                inString = true
            } else if byte == UInt8(ascii: "{") || byte == UInt8(ascii: "[") {
                depth += 1
                deepest = max(deepest, depth)
            } else if byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]") {
                depth -= 1
            }
        }
        return deepest
    }

    private static func text(_ value: Any, path: String, limit: Int? = nil) throws(ConformanceProfileError) -> String {
        guard let text = value as? String else { throw .malformed(path: path, reason: "not a string") }
        if let limit, length(text) > limit { throw .tooLarge(what: path, limit: limit) }
        return text
    }

    private static func integer(_ value: Any, path: String) throws(ConformanceProfileError) -> Int {
        // A JSON boolean is an NSNumber too, and reads as 1 or 0 unless told apart.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), let integer = number as? Int else {
            throw .malformed(path: path, reason: "not an integer")
        }
        return integer
    }

    private static func rule(_ value: Any, path: String) throws(ConformanceProfileError) -> Rule {
        var object = try JSONObject(value, path: path)
        guard let id = try object.string("id") else { throw .malformed(path: object.at("id"), reason: "missing") }
        guard isIdentifier(id) else { throw .invalidIdentifier(quoted(id)) }
        guard let kindName = try object.string("kind") else { throw .malformed(path: object.at("kind"), reason: "missing") }
        let when = try object.string("when", limit: Limit.condition)
        var severity = IssueSeverity.error
        if let name = try object.string("severity") {
            switch name {
            case "error": severity = .error
            case "warning": severity = .warning
            case "info": severity = .info
            default: throw .malformed(path: object.at("severity"), reason: "not error, warning or info")
            }
        }
        var section: String?, page: String?, summary: String?
        if let value = object.take("citation") {
            var citation = try JSONObject(value, path: object.at("citation"))
            section = try citation.string("section", limit: Limit.text)
            page = try citation.string("page", limit: Limit.text)
            summary = try citation.string("summary", limit: Limit.text)
            try citation.finish()
        }

        func field() throws(ConformanceProfileError) -> FieldReference {
            guard let text = try object.string("field") else { throw .ruleIncomplete(rule: id, missing: "field") }
            guard let reference = FieldReference(text) else { throw .fieldUnreadable(rule: id, value: quoted(text)) }
            return reference
        }
        let kind: Kind
        switch kindName {
        case "required":
            kind = .required(try field())
        case "prohibited":
            kind = .prohibited(try field())
        case "requiredComponents":
            let reference = try field()
            guard let values = try object.array("components") else { throw .ruleIncomplete(rule: id, missing: "components") }
            guard values.count <= 999 else { throw .tooLarge(what: "\(id) components", limit: 999) }
            var components: [Int] = []
            for (index, value) in values.enumerated() { components.append(try integer(value, path: "\(object.at("components"))[\(index)]")) }
            kind = .requiredComponents(reference, components: components)
        case "valueSet":
            let reference = try field()
            let component = try object.int("component"), subcomponent = try object.int("subcomponent")
            let table = try object.string("table", limit: Limit.text)
            switch (try object.array("values"), table) {
            case (nil, nil):
                throw .ruleIncomplete(rule: id, missing: "values or table")
            case (.some, .some):
                throw .ruleInconsistent(rule: id, reason: "both values and table")
            case (let listed?, nil):
                guard listed.count <= Limit.values else { throw .tooLarge(what: "\(id) values", limit: Limit.values) }
                var values: [String] = []
                for (index, value) in listed.enumerated() {
                    values.append(try text(value, path: "\(object.at("values"))[\(index)]", limit: Limit.text))
                }
                kind = .valueSet(reference, component: component, subcomponent: subcomponent, values: values)
            case (nil, let table?):
                kind = .valueSetFromTable(reference, component: component, subcomponent: subcomponent, table: table)
            }
        case "pattern":
            kind = .pattern(try field(), component: try object.int("component"), prefix: try object.string("prefix", limit: Limit.text),
                            digits: try object.int("digits"), allowEmpty: try object.bool("allowEmpty") ?? false)
        case "length":
            let reference = try field(), component = try object.int("component")
            guard let max = try object.int("max") else { throw .ruleIncomplete(rule: id, missing: "max") }
            kind = .length(reference, component: component, max: max)
        case "cardinality":
            guard let segment = try object.string("segment", limit: Limit.text) else { throw .ruleIncomplete(rule: id, missing: "segment") }
            var within = Scope.message
            if let name = try object.string("within") {
                guard let scope = Scope(rawValue: name) else { throw .malformed(path: object.at("within"), reason: "not message, ORC or OBR") }
                within = scope
            }
            kind = .cardinality(segment: segment, within: within, matching: try object.string("matching", limit: Limit.condition),
                                min: try object.int("min") ?? 0, max: try object.int("max"))
        default:
            throw .malformed(path: object.at("kind"), reason: "unknown kind")
        }
        try object.finish()
        return Rule(id: id, kind, when: when, severity: severity, section: section, page: page, summary: summary)
    }

    /// A JSON object read key by key: each read takes its key out, so what is left at `finish()` is a key the
    /// format does not give.
    private struct JSONObject {
        let path: String
        private var members: [String: Any]

        init(_ value: Any, path: String) throws(ConformanceProfileError) {
            guard let members = value as? [String: Any] else { throw .malformed(path: path, reason: "not an object") }
            self.path = path
            self.members = members
        }

        func at(_ key: String) -> String { path.isEmpty ? key : "\(path).\(key)" }
        mutating func take(_ key: String) -> Any? { members.removeValue(forKey: key) }

        mutating func string(_ key: String, limit: Int? = nil) throws(ConformanceProfileError) -> String? {
            guard let value = take(key) else { return nil }
            return try ConformanceProfile.text(value, path: at(key), limit: limit)
        }
        mutating func int(_ key: String) throws(ConformanceProfileError) -> Int? {
            guard let value = take(key) else { return nil }
            return try ConformanceProfile.integer(value, path: at(key))
        }
        mutating func bool(_ key: String) throws(ConformanceProfileError) -> Bool? {
            guard let value = take(key) else { return nil }
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                throw .malformed(path: at(key), reason: "not a boolean")
            }
            return number.boolValue
        }
        mutating func array(_ key: String) throws(ConformanceProfileError) -> [Any]? {
            guard let value = take(key) else { return nil }
            guard let array = value as? [Any] else { throw .malformed(path: at(key), reason: "not an array") }
            return array
        }
        func finish() throws(ConformanceProfileError) {
            if let key = members.keys.min() { throw .malformed(path: at(ConformanceProfile.quoted(key)), reason: "unknown key") }
        }
    }
}
