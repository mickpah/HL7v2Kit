// IssueCitation.swift
// #87: where a validation finding's rule is printed, as data, so a reader can go from a finding to the print without
// parsing its message.

import Foundation

/// The print a ``ValidationIssue``'s rule is read from, and where in it: its source, the rules it enforces, the
/// section and the printed page (#87).
///
/// An AU finding names the ADRM 2021's points it enforces in ``rules`` (`HL7au:000041`, `ADRM-prose:P-2`), so it can
/// be joined to them; a base finding names none. A base field finding gives the section and page of its segment's
/// attribute table, whichever part of the field it concerns; a check that enforces a rule printed elsewhere gives
/// that section, and its ``source`` is the version whose print it names, which for a few rules is not the
/// message's; a finding with neither gives the version alone. ``page`` is the label the print's footer shows (`"2-74"`, `"57"`,
/// `"446"`), and ``summary`` is the package's own short wording of the rule, never the print's.
public struct IssueCitation: Sendable, Equatable, Hashable {
    /// The document a rule is read from. An open enum: switch over it with `@unknown default`.
    public enum Source: Sendable, Equatable, Hashable {
        /// The HL7 v2 standard as printed for this version.
        case hl7(Version)
        /// HL7AUSD-STD-OO-ADRM-2021.1, the Australian localisation (``HL7Locale/auLocalisation``).
        case adrm2021
        /// A Z-segment grammar the caller supplied (``ZSegmentGrammar``).
        case callerGrammar
    }

    /// The document the rule is read from.
    public let source: Source
    /// The rules the finding enforces, as the source names them (`HL7au:000040.1` and `HL7au:000040.2` for a rule
    /// citing `HL7au:000040.1/.2`); empty when the source names none.
    public let rules: [String]
    /// The revision the source marks the rule with (`2` for `(r2)`), or `nil`.
    public let revision: Int?
    /// The section (`"7.4.2"`, `"Appendix 5"`), or `nil` where the finding's check does not know it.
    public let section: String?
    /// The printed page label, as the footer shows it, or `nil`.
    public let page: String?
    /// The package's own short wording of the rule, or `nil`.
    public let summary: String?

    /// A citation from its parts.
    public init(source: Source, rules: [String] = [], revision: Int? = nil, section: String? = nil,
                page: String? = nil, summary: String? = nil) {
        self.source = source
        self.rules = rules
        self.revision = revision
        self.section = section
        self.page = page
        self.summary = summary
    }
}

extension IssueCitation {
    // `HL7au:000040.1/.2`, `HL7au:000043.1 / 00044.2.1`, `ADRM-prose:P-5a`.
    private static let identifier = try! NSRegularExpression(
        pattern: #"HL7au:([0-9][0-9.]*[0-9])((?:\s*/\s*(?:\.[0-9]+|[0-9][0-9.]*[0-9]))*)|ADRM-prose:P-[0-9A-Za-z]+"#)
    private static let revisionMark = try! NSRegularExpression(pattern: #"\(r([0-9]+)\)"#)
    private static let sectionMark = try! NSRegularExpression(
        pattern: #"§\s?([0-9][0-9.]*[0-9]|[0-9]+)|section ([0-9][0-9.]*[0-9]|[0-9]+)|(Appendix [0-9]+)"#)
    private static let pageMark = try! NSRegularExpression(pattern: #"(?<![A-Za-z])pp?\.?\s?([0-9]{1,3})\b"#)

    /// An AU profile rule's citation string read into its parts (D4): the identifiers before its dash, expanded, and
    /// `extra`; the revision; the first section (`§7.4.2`, `section 7.2.1`, `Appendix 5`; an `HL7au` point is printed
    /// in Appendix 5 when the string names no section); the first page; the words after the dash, without a trailing
    /// "; AU ADRM-2021 ..." or "; Appendix ..." clause.
    static func adrm2021(_ text: String, rules extra: [String] = []) -> IssueCitation {
        let parts = text.components(separatedBy: " — ")
        let head = parts[0]
        var rules: [String] = []
        for match in identifier.matches(in: head, range: NSRange(head.startIndex..., in: head)) {
            guard let base = Range(match.range(at: 1), in: head).map({ String(head[$0]) }) else {
                rules.append(String(head[Range(match.range, in: head)!]))
                continue
            }
            rules.append("HL7au:" + base)
            let rest = Range(match.range(at: 2), in: head).map { String(head[$0]) } ?? ""
            for part in rest.split(separator: "/").map({ $0.trimmingCharacters(in: .whitespaces) }) where !part.isEmpty {
                rules.append("HL7au:" + (part.hasPrefix(".") ? String(base[..<(base.lastIndex(of: ".") ?? base.endIndex)]) + part : part))
            }
        }
        for rule in extra where !rules.contains(rule) { rules.append(rule) }
        var summary: String?
        if parts.count > 1 {
            var words = parts.dropFirst().joined(separator: " — ")
            if let tail = ["; AU ADRM-2021", "; Appendix"].compactMap({ words.range(of: $0)?.lowerBound }).min() {
                words = String(words[..<tail])
            }
            summary = words.trimmingCharacters(in: .whitespaces)
        }
        let section = first(sectionMark, in: text) ?? (rules.contains { $0.hasPrefix("HL7au:") } ? "Appendix 5" : nil)
        return IssueCitation(source: .adrm2021, rules: rules, revision: first(revisionMark, in: head).flatMap { Int($0) },
                             section: section, page: first(pageMark, in: text) ?? appendix5Page(section, rules),
                             summary: summary)
    }

    // #88: a citation that names no page takes the Appendix 5 page of the first point it names.
    private static let appendix5Pages = Dictionary(ConformancePoint.au_adrm_2021.map { ($0.id, $0.page) },
                                                   uniquingKeysWith: { first, _ in first })
    private static func appendix5Page(_ section: String?, _ rules: [String]) -> String? {
        guard section == "Appendix 5" else { return nil }
        return rules.lazy.compactMap { appendix5Pages[$0] }.first
    }

    // "v2.5.1 section 2.5.2", "v2.5.1 (section 2.7)", "v2.4 §4.5.1", "v2.5.1 Chapter 3, section 3.3.19 ...",
    // "v2.7.1 Appendix A".
    private static let hl7Mark = try! NSRegularExpression(
        pattern: #"v(2\.[0-9](?:\.[0-9])?)(?: Chapter [0-9]+[A-Z]?,)? \(?(?:(?:section |§)((?:[0-9]+[A-Z]?|[A-Z])(?:\.[0-9]+)*)|(Appendix [A-Z]))"#)
    private static let hl7PageMark = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z])pp? ([0-9]+(?:-[0-9]+)?|[A-Z]-[0-9]+)\b"#)

    /// The citation the package's own wording of a base rule gives (D3): the version whose print it names, the
    /// section (or appendix) after it, and the first page before the next semicolon. `nil` when the text names no
    /// version with a section. The source is the print named, which is not always the message's version.
    static func hl7(reading text: String) -> IssueCitation? {
        guard text.contains("section ") || text.contains("§") || text.contains("Appendix "),
              let match = hl7Mark.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let versionRange = Range(match.range(at: 1), in: text), let version = Version(rawValue: String(text[versionRange])),
              let sectionRange = Range(match.range(at: 2), in: text) ?? Range(match.range(at: 3), in: text),
              let whole = Range(match.range, in: text) else { return nil }
        let clause = String(text[whole.upperBound...].prefix { $0 != ";" })
        return IssueCitation(source: .hl7(version), section: String(text[sectionRange]), page: first(hl7PageMark, in: clause))
    }

    // The first capture group that matched, of the first match.
    private static func first(_ regex: NSRegularExpression, in text: String) -> String? {
        guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        for group in 1..<match.numberOfRanges {
            if let range = Range(match.range(at: group), in: text) { return String(text[range]) }
        }
        return nil
    }
}
