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
/// that section, and its ``source`` is the version whose print the package reads the rule from, which for the
/// malformed segment ID and the character set switching rules is v2.5.1 whatever the message's version; a finding
/// with neither gives the version alone. The citation is chosen from the finding's code and
/// location, never from its message. ``page`` is the label the print's footer shows (`"2-74"`, `"57"`,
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
        /// A conformance profile the caller supplied, by its identifier (#89).
        case profile(String)
    }

    /// The document the rule is read from.
    public let source: Source
    /// The rules the finding enforces, as the source names them (`HL7au:000040.1` and `HL7au:000040.2` for a rule
    /// citing `HL7au:000040.1/.2`); empty when the source names none.
    public let rules: [String]
    /// The first revision the source marks on a rule named (`2` for `(r2)`), or `nil`. Where ``rules`` names
    /// several points, each point's own is ``ConformancePoint/revision``.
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

    /// An AU profile rule's citation string read into its parts (D4).
    ///
    /// - The rules are the identifiers before its dash, expanded, and `extra`. A string with no dash that does not
    ///   begin with an identifier (an attribute table's length citation) names none: an identifier further in is
    ///   support, not the rule enforced.
    /// - The section and page are read as a pair from one place: the clause after "AU ADRM-2021" where the string
    ///   has one (its section only at the clause's start), else the first section mark and the first page after it.
    /// - A rule that is an Appendix 5 point is cited there, with the page and revision the extracted points give
    ///   (the print's, which a hand-written string does not always match), unless the string names another section.
    /// - The summary is the words after the dash, without a trailing "; AU ADRM-2021 ..." or "; Appendix ..." clause.
    ///
    /// Each string is read once per process: an AU message draws hundreds of findings from a few dozen strings,
    /// and the read (four regular expressions) was most of such a message's validation time.
    static func adrm2021(_ text: String, rules extra: [String] = []) -> IssueCitation {
        let key = extra.isEmpty ? text : text + "\u{1}" + extra.joined(separator: "\u{1}")
        adrmLock.lock()
        let hit = adrmRead[key]
        adrmLock.unlock()
        if let hit { return hit }
        let read = readADRM2021(text, rules: extra)
        // The strings are the package's own, so the set is small; the cap is a backstop, not a working limit.
        adrmLock.lock()
        if adrmRead.count < 10_000 { adrmRead[key] = read }
        adrmLock.unlock()
        return read
    }

    private static let adrmLock = NSLock()
    // Every access is under `adrmLock`.
    nonisolated(unsafe) private static var adrmRead: [String: IssueCitation] = [:]

    private static func readADRM2021(_ text: String, rules extra: [String]) -> IssueCitation {
        let parts = text.components(separatedBy: " — ")
        let head = parts[0]
        var rules: [String] = []
        if parts.count > 1 || head.hasPrefix("HL7au:") || head.hasPrefix("ADRM-prose:") {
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
        var (section, page) = printedPlace(in: text)
        let points = rules.compactMap { appendix5Points[$0] }
        if rules.contains(where: { $0.hasPrefix("HL7au:") }), section == nil || section == "Appendix 5" {
            page = points.first?.page ?? (section == nil ? nil : page)
            section = "Appendix 5"
        }
        // The first revision the print marks on a point named; the string's mark only where no rule is a point.
        let revision = points.isEmpty ? first(revisionMark, in: head).flatMap { Int($0) } : points.lazy.compactMap(\.revision).first
        return IssueCitation(source: .adrm2021, rules: rules, revision: revision, section: section, page: page,
                             summary: summary)
    }

    // The section and page a citation string gives, from one place in it.
    private static func printedPlace(in text: String) -> (section: String?, page: String?) {
        if let marker = text.range(of: "AU ADRM-2021 ") {
            let clause = String(text[marker.upperBound...].prefix { $0 != ";" })
            let section = sectionMark.firstMatch(in: clause, range: NSRange(clause.startIndex..., in: clause))
                .flatMap { $0.range.location == 0 ? first(sectionMark, in: clause) : nil }
            return (section, first(pageMark, in: clause))
        }
        guard let match = sectionMark.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return (nil, nil) }
        return (first(sectionMark, in: text), first(pageMark, in: String(text[range.upperBound...])))
    }

    // #88: the Appendix 5 row of each point, by identifier (the first row where two share one).
    private static let appendix5Points = Dictionary(ConformancePoint.au_adrm_2021.map { ($0.id, $0) },
                                                    uniquingKeysWith: { first, _ in first })

    // "v2.5.1 section 2.5.2", "v2.5.1 (section 2.7)", "v2.4 §4.5.1", "v2.5.1 Chapter 3, section 3.3.19 ...",
    // "v2.7.1 Appendix A".
    private static let hl7Mark = try! NSRegularExpression(
        pattern: #"v(2\.[0-9](?:\.[0-9])?)(?: Chapter [0-9]+[A-Z]?,)? \(?(?:(?:sections? |§)((?:[0-9]+[A-Z]?|[A-Z])(?:\.(?:[0-9]+|[A-Z]))*)|(Appendix [A-Z]))"#)
    private static let hl7PageMark = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z])pp? ([0-9]+(?:-[0-9]+)?|[A-Z]-[0-9]+)\b"#)

    /// The citation the package's own wording of a base rule gives (D3): the version whose print it names, the
    /// section (or appendix) after it, and the first page before the next semicolon. `nil` when the text names no
    /// version with a section. The source is the print named, which is not always the message's version.
    ///
    /// Only ever given text the package wrote (a rule's constant wording, a structure's or a withdrawn segment's
    /// resource citation), never a finding's message: a message quotes values from the wire.
    static func hl7(reading text: String) -> IssueCitation? {
        guard text.contains("section") || text.contains("§") || text.contains("Appendix "),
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
