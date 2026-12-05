// ConformanceProfile.swift
// #89: a conformance profile a caller builds or loads and passes to the validator, layered over the locale
// (ADR-007, amended at 3.53.0). Its rules are checked by the validator's existing profile checks; this file is the
// public value and the checks that make one valid.

import Foundation

/// A caller's conformance profile: rules an implementation guide, a jurisdiction or a site states over the HL7
/// standard, each with an identifier (#89).
///
/// A profile only adds findings: it cannot relax or replace a rule of the standard or of a localisation. It
/// applies to messages of the ``versions`` it lists and to no others. Every rule is checked when the profile is
/// made, so a profile that exists is one the validator can run.
public struct ConformanceProfile: Sendable, Equatable {
    /// A field of a segment, as HL7 numbers it: `PID-8`.
    public struct FieldReference: Sendable, Equatable, Hashable {
        /// The segment identifier, three characters.
        public let segment: String
        /// The 1-based field number.
        public let field: Int

        /// A reference from its parts; `nil` unless `segment` is a segment identifier and `field` is 1 to 999.
        public init?(segment: String, field: Int) {
            guard Self.isSegmentID(segment), (1...999).contains(field) else { return nil }
            self.segment = segment
            self.field = field
        }

        /// A reference read from `SEG-n`; `nil` when the text is not that.
        public init?(_ text: String) {
            let parts = text.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[1].allSatisfy({ $0.isASCII && $0.isNumber }), let field = Int(parts[1]) else { return nil }
            self.init(segment: String(parts[0]), field: field)
        }

        static func isSegmentID(_ text: String) -> Bool {
            let scalars = Array(text.unicodeScalars)
            return scalars.count == 3 && ("A"..."Z").contains(scalars[0])
                && scalars.allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) }
        }
    }

    /// The group a ``Kind/cardinality(segment:within:matching:min:max:)`` rule counts in. An open enum.
    public enum Scope: String, Sendable, Equatable, Hashable, CaseIterable {
        /// The whole message.
        case message
        /// Each ORC-headed order group.
        case orderGroup = "ORC"
        /// Each OBR-headed observation group.
        case observationGroup = "OBR"
    }

    /// What a rule requires. An open enum: switch over it with `@unknown default`.
    public enum Kind: Sendable, Equatable {
        /// The field must be populated.
        case required(FieldReference)
        /// The field must not be valued.
        case prohibited(FieldReference)
        /// In each populated repetition of the field, each listed component must be populated.
        case requiredComponents(FieldReference, components: [Int])
        /// The value (of `component`, and `subcomponent`, or of the field's first component) must be one of `values`.
        case valueSet(FieldReference, component: Int? = nil, subcomponent: Int? = nil, values: [String])
        /// As ``valueSet(_:component:subcomponent:values:)``, with the values of HL7 table `table` in the
        /// message's version; values the caller declares in ``ValidationOptions/localTableExtensions`` for that
        /// table are admitted too.
        case valueSetFromTable(FieldReference, component: Int? = nil, subcomponent: Int? = nil, table: String)
        /// The value must be `prefix` followed by exactly `digits` digits; a `nil` part is not checked.
        case pattern(FieldReference, component: Int? = nil, prefix: String? = nil, digits: Int? = nil, allowEmpty: Bool = false)
        /// The value (of `component`, or of each repetition of the field) must be at most `max` characters. Checked
        /// beside the standard's own length, never in place of it.
        case length(FieldReference, component: Int? = nil, max: Int)
        /// The number of `segment` segments (those `matching` a condition, when given) in each `within` group must
        /// be at least `min` and at most `max`.
        case cardinality(segment: String, within: Scope = .message, matching: String? = nil, min: Int = 0, max: Int? = nil)
    }

    /// One rule of a profile.
    public struct Rule: Sendable, Equatable {
        /// The rule's identifier, unique in its profile. A finding's `localeRule`, and the one rule its citation names.
        public let id: String
        /// What the rule requires.
        public let kind: Kind
        /// A condition in the validator's condition language (see the Validation article); the rule applies only
        /// where it is true. `nil` applies it always.
        public let when: String?
        /// The severity of the rule's finding.
        public let severity: IssueSeverity
        /// Where the caller's own document prints the rule; carried to the finding's ``IssueCitation``.
        public let section: String?
        /// The page, as that document labels it.
        public let page: String?
        /// A short wording of the rule.
        public let summary: String?

        /// A rule from its parts. It is checked when its profile is made.
        public init(id: String, _ kind: Kind, when: String? = nil, severity: IssueSeverity = .error,
                    section: String? = nil, page: String? = nil, summary: String? = nil) {
            self.id = id
            self.kind = kind
            self.when = when
            self.severity = severity
            self.section = section
            self.page = page
            self.summary = summary
        }
    }

    /// The profile's identifier: 1 to 64 letters, digits, `.`, `-` or `_`. Reported as
    /// ``IssueCitation/Source/profile(_:)``.
    public let id: String
    /// A title for people, or `nil`.
    public let title: String?
    /// The HL7 versions the profile is written for. A message validated against another version is not checked
    /// against the profile; `2.7` and `2.8` name the versions they are validated as.
    public let versions: [Version]
    /// The rules, in the order given.
    public let rules: [Rule]

    /// A profile from its parts, checked: every rule's identifier, field, components, bounds, table and
    /// conditions. Throws the first fault found.
    public init(id: String, title: String? = nil, versions: [Version], rules: [Rule]) throws(ConformanceProfileError) {
        self.id = id
        self.title = title
        self.versions = versions
        self.rules = rules
        try Self.check(self)
    }
}

/// Why a ``ConformanceProfile`` could not be made. An open enum: switch over it with `@unknown default`.
public enum ConformanceProfileError: Error, Equatable, Sendable {
    /// The profile's or a rule's identifier is empty, too long or holds a character other than a letter, digit, `.`, `-` or `_`.
    case invalidIdentifier(String)
    /// The profile lists no version.
    case noVersions
    /// Two rules share an identifier.
    case duplicateRule(id: String)
    /// A value is over a limit: `what` names it, `limit` is the bound.
    case tooLarge(what: String, limit: Int)
    /// A rule's `when` or `matching` condition does not parse; `atom` is the part that failed.
    case conditionUnreadable(rule: String, atom: String)
    /// A rule's parts do not make sense together; `reason` says how.
    case ruleInconsistent(rule: String, reason: String)
    /// A rule names an HL7 table a listed version does not define.
    case tableNotDefined(rule: String, table: String, version: Version)
    /// The document's `format` is not the package's profile format.
    case notAProfile
    /// The document's `formatVersion` is one this version of the package does not read.
    case unsupportedFormatVersion(Int)
    /// The document is not the shape the format gives: `path` names the place (`rules[2].component`, counted
    /// from 0; empty for the document itself) and `reason` the fault, such as `unknown key`.
    case malformed(path: String, reason: String)
    /// `versions` names a version the package does not know.
    case unknownVersion(String)
    /// A rule's `field` is not `SEG-n`.
    case fieldUnreadable(rule: String, value: String)
    /// A rule lacks a key its kind needs.
    case ruleIncomplete(rule: String, missing: String)
    /// A rule names a field beyond those a listed version defines for its segment, where it could never fire.
    case fieldNotDefined(rule: String, field: String, version: Version)
}

extension ConformanceProfile {
    /// The limits a profile is held to. A profile is input from outside the package.
    enum Limit {
        static let rules = 10_000
        static let identifier = 64
        static let condition = 2_000
        static let values = 2_000
        static let text = 200
        static let document = 4 * 1024 * 1024
        /// Rules that speak of one field. Each is its own pass over that field, so the bound keeps a profile's
        /// cost in step with the message's size.
        static let rulesPerField = 32
        /// Rules that count segments. Each counts over its whole group on every message.
        static let cardinalityRules = 1_000
        /// Nested JSON objects and arrays. The format needs four.
        static let nesting = 16
        static let quoted = 64
    }

    /// At most 64 Unicode scalars of a caller's text, for an error to quote.
    static func quoted(_ text: String) -> String { String(String.UnicodeScalarView(text.unicodeScalars.prefix(Limit.quoted))) }

    /// A text's length as its limit counts it: Unicode scalars, as a JSON Schema's `maxLength` does.
    static func length(_ text: String) -> Int { text.unicodeScalars.count }

    static func isIdentifier(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.count <= Limit.identifier && text.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "." || $0 == "-" || $0 == "_"
        }
    }

    private static func check(_ profile: ConformanceProfile) throws(ConformanceProfileError) {
        guard isIdentifier(profile.id) else { throw .invalidIdentifier(quoted(profile.id)) }
        if let title = profile.title, length(title) > Limit.text { throw .tooLarge(what: "title", limit: Limit.text) }
        guard !profile.versions.isEmpty else { throw .noVersions }
        guard profile.versions.count <= Version.allCases.count else { throw .tooLarge(what: "versions", limit: Version.allCases.count) }
        guard profile.rules.count <= Limit.rules else { throw .tooLarge(what: "rules", limit: Limit.rules) }
        var seen = Set<String>()
        var perField: [FieldReference: Int] = [:]
        var counting = 0
        let grammars = profile.versions.map { ($0, SegmentGrammarTable.table(for: $0.grammarVersion)) }
        for rule in profile.rules {
            guard isIdentifier(rule.id) else { throw .invalidIdentifier(quoted(rule.id)) }
            guard seen.insert(rule.id).inserted else { throw .duplicateRule(id: rule.id) }
            for (name, text) in [("section", rule.section), ("page", rule.page), ("summary", rule.summary)] {
                if let text, length(text) > Limit.text { throw .tooLarge(what: "\(rule.id) \(name)", limit: Limit.text) }
            }
            try checkCondition(rule.when, rule: rule.id)
            try check(rule, versions: profile.versions)
            guard let field = rule.kind.field else {
                counting += 1
                guard counting <= Limit.cardinalityRules else { throw .tooLarge(what: "cardinality rules", limit: Limit.cardinalityRules) }
                continue
            }
            perField[field, default: 0] += 1
            guard perField[field, default: 0] <= Limit.rulesPerField else {
                throw .tooLarge(what: "rules on \(field.segment)-\(field.field)", limit: Limit.rulesPerField)
            }
            // A field past the end of a segment the version defines is never checked, so the rule could not fire.
            // A segment the version does not define (a Z-segment among them) is left to the caller's grammar.
            for (version, grammar) in grammars {
                if let segment = grammar[field.segment], !segment.fields.contains(where: { $0.index == field.field }) {
                    throw .fieldNotDefined(rule: rule.id, field: "\(field.segment)-\(field.field)", version: version)
                }
            }
        }
    }

    private static func checkCondition(_ condition: String?, rule: String) throws(ConformanceProfileError) {
        guard let condition else { return }
        guard length(condition) <= Limit.condition else { throw .tooLarge(what: "\(rule) condition", limit: Limit.condition) }
        let clauses = ConditionLanguage.clauses(condition)
        guard !clauses.isEmpty, clauses.allSatisfy({ !$0.isEmpty }) else { throw .conditionUnreadable(rule: rule, atom: quoted(condition)) }
        for atom in clauses.joined() {
            guard case .success = ConditionLanguage.parseAtom(atom) else { throw .conditionUnreadable(rule: rule, atom: quoted(atom)) }
        }
    }

    private static func check(_ rule: Rule, versions: [Version]) throws(ConformanceProfileError) {
        func index(_ value: Int?, _ name: String) throws(ConformanceProfileError) {
            if let value, !(1...999).contains(value) { throw .ruleInconsistent(rule: rule.id, reason: "\(name) \(value) is not 1 to 999") }
        }
        switch rule.kind {
        case .required, .prohibited:
            break
        case .requiredComponents(_, let components):
            guard !components.isEmpty else { throw .ruleInconsistent(rule: rule.id, reason: "no components") }
            for component in components { try index(component, "component") }
        case .valueSet(_, let component, let subcomponent, let values):
            try index(component, "component")
            try index(subcomponent, "subcomponent")
            guard !values.isEmpty else { throw .ruleInconsistent(rule: rule.id, reason: "no values") }
            guard values.count <= Limit.values else { throw .tooLarge(what: "\(rule.id) values", limit: Limit.values) }
            guard values.allSatisfy({ length($0) <= Limit.text }) else { throw .tooLarge(what: "\(rule.id) value", limit: Limit.text) }
        case .valueSetFromTable(_, let component, let subcomponent, let table):
            try index(component, "component")
            try index(subcomponent, "subcomponent")
            for version in versions where HL7TableRegistry.table(table, version: version.grammarVersion) == nil {
                throw .tableNotDefined(rule: rule.id, table: quoted(table), version: version)
            }
        case .pattern(_, let component, let prefix, let digits, _):
            try index(component, "component")
            guard prefix != nil || digits != nil else { throw .ruleInconsistent(rule: rule.id, reason: "neither prefix nor digits") }
            if let prefix, prefix.isEmpty || length(prefix) > Limit.text { throw .ruleInconsistent(rule: rule.id, reason: "prefix is empty or over \(Limit.text) characters") }
            if let digits, !(1...Limit.text).contains(digits) { throw .ruleInconsistent(rule: rule.id, reason: "digits \(digits) is not 1 to \(Limit.text)") }
        case .length(_, let component, let max):
            try index(component, "component")
            guard max >= 1 else { throw .ruleInconsistent(rule: rule.id, reason: "max \(max) is below 1") }
        case .cardinality(let segment, _, let matching, let min, let max):
            guard FieldReference.isSegmentID(segment) else { throw .ruleInconsistent(rule: rule.id, reason: "'\(quoted(segment))' is not a segment identifier") }
            try checkCondition(matching, rule: rule.id)
            guard min >= 0, max.map({ $0 >= min }) ?? true else { throw .ruleInconsistent(rule: rule.id, reason: "min \(min) and max \(max.map(String.init) ?? "none") are not a range") }
            guard min > 0 || max != nil else { throw .ruleInconsistent(rule: rule.id, reason: "neither a minimum above 0 nor a maximum") }
        }
    }
}

extension ConformanceProfile.Kind {
    /// The field a rule speaks of; nil for a count of segments.
    var field: ConformanceProfile.FieldReference? {
        switch self {
        case .required(let field), .prohibited(let field), .requiredComponents(let field, _), .valueSet(let field, _, _, _),
             .valueSetFromTable(let field, _, _, _), .pattern(let field, _, _, _, _), .length(let field, _, _):
            return field
        case .cardinality:
            return nil
        }
    }
}
