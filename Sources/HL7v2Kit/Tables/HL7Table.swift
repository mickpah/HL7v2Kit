// HL7Table.swift
// One HL7 code table as printed by one spec version (Appendix A;
// v2.8.2 Chapter 2C). Instances are emitted by HL7v2KitCodegen from
// Resources/tables/<version>/<NNNN>.json — see HL7TableRegistry.

import Foundation

/// An HL7 code table: its number, printed name, ownership kind and the
/// value rows the spec prints for one version. M6-O6. The one exception is
/// Table 0953 on v2.9 and v2.9.1, whose print names a value set and gives no
/// rows: its rows are that value set's.
public struct HL7Table: Sendable, Equatable, Hashable {
    /// Who defines the table's values. `ID`-typed fields draw from
    /// `hl7` tables ("the value must be from the table"); `IS`-typed
    /// fields draw from `userDefined` tables (suggested values only).
    public enum Kind: String, Sendable, Equatable, Hashable {
        /// HL7-defined values — the spec fixes the value set.
        case hl7 = "HL7"
        /// Site-defined values — the spec's rows are suggestions only.
        case userDefined = "User"
    }

    /// One printed value row.
    public struct Entry: Sendable, Equatable, Hashable {
        /// The value as printed in the table's Value column.
        public let code: String
        /// The value's printed description.
        public let description: String

        /// Create one value row.
        public init(code: String, description: String) {
            self.code = code
            self.description = description
        }
    }

    /// A printed row that names a family of codes rather than one code:
    /// Table 0203 `NNxxx`, "National Person Identifier where the xxx is the
    /// ISO table 3166 3-character (alphabetic) country code" (v2.3.1 to v2.8.2).
    /// The row is not itself a code; a value is a member when it matches
    /// ``regex`` in full.
    public struct CodePattern: Sendable, Equatable, Hashable {
        /// The row's Value column as printed, e.g. `"NNxxx"`.
        public let code: String
        /// The row's printed description.
        public let description: String
        /// An anchored regular expression (`^...$`) for the family, e.g. `"^NN[A-Z]{3}$"`.
        public let regex: String

        /// Create one pattern row.
        public init(code: String, description: String, regex: String) {
            self.code = code
            self.description = description
            self.regex = regex
        }

        /// `true` when `value` belongs to the family the row names: the whole
        /// value matches ``regex``, not merely a substring of it. `regex` is
        /// wrapped in `\A(?:...)\z` so this holds even when the caller-supplied
        /// pattern itself omits `^`/`$` anchors.
        public func matches(_ value: String) -> Bool {
            guard let full = try? NSRegularExpression(pattern: "\\A(?:\(regex))\\z") else { return false }
            let range = NSRange(value.startIndex..<value.endIndex, in: value)
            return full.firstMatch(in: value, range: range) != nil
        }
    }

    /// One printed row of a table: a value, or a pattern that names a family of codes.
    public enum Row: Sendable, Equatable, Hashable {
        /// A value row, one of ``HL7Table/entries``.
        case value(Entry)
        /// A pattern row, one of ``HL7Table/patterns``.
        case pattern(CodePattern)
    }

    /// Four-digit table number as printed, e.g. `"0074"`.
    public let number: String
    /// Printed table name, e.g. `"Diagnostic Service Section ID"`.
    public let name: String
    /// Who defines the table's values.
    public let kind: Kind
    /// `true` when the spec text explicitly permits values outside the
    /// printed rows (0003 / 0076 Z-codes, 0396 `99zzz` local coding
    /// systems, 0399 ISO 3166 by reference, 0104 on v2.3 to v2.8.2).
    /// Such a table is never enforced as a closed set.
    public let permitsLocalExtensions: Bool
    /// Value rows in printed order. Pattern rows are not here; see ``patterns``, and ``rows``
    /// for both in printed order.
    public let entries: [Entry]
    /// Printed rows that name a family of codes. Empty for almost every table.
    public let patterns: [CodePattern]
    // Where each of `patterns` stands among the printed rows, values and patterns together.
    let patternPositions: [Int]

    /// Create a code table with no pattern rows.
    public init(
        number: String,
        name: String,
        kind: Kind,
        permitsLocalExtensions: Bool = false,
        entries: [Entry]
    ) {
        self.init(number: number, name: name, kind: kind,
                  permitsLocalExtensions: permitsLocalExtensions, entries: entries, patterns: [])
    }

    /// Create a code table that also has pattern rows (printed rows that name a
    /// family of codes, such as Table 0203 `NNxxx`).
    public init(
        number: String,
        name: String,
        kind: Kind,
        permitsLocalExtensions: Bool = false,
        entries: [Entry],
        patterns: [CodePattern]
    ) {
        self.init(number: number, name: name, kind: kind, permitsLocalExtensions: permitsLocalExtensions,
                  entries: entries, patterns: patterns,
                  patternPositions: Array(entries.count..<(entries.count + patterns.count)))
    }

    // The generated tables give each pattern row its printed position (#58).
    init(
        number: String,
        name: String,
        kind: Kind,
        permitsLocalExtensions: Bool,
        entries: [Entry],
        patterns: [CodePattern],
        patternPositions: [Int]
    ) {
        self.number = number
        self.name = name
        self.kind = kind
        self.permitsLocalExtensions = permitsLocalExtensions
        self.entries = entries
        self.patterns = patterns
        self.patternPositions = patternPositions
    }

    /// Exact, case-sensitive membership in the printed rows, or a full match
    /// of one of the table's pattern rows.
    public func contains(_ code: String) -> Bool {
        entries.contains { $0.code == code } || patterns.contains { $0.matches(code) }
    }

    /// The literal codes in printed order (pattern rows excluded).
    public var codes: [String] { entries.map(\.code) }

    /// Every row of the table, values and patterns together, in printed order: Table 0203's
    /// `NNxxx` stands among the values where the print gives it. ``entries`` holds the values
    /// and ``patterns`` the patterns, each in its own order.
    ///
    /// A table built with a public initialiser lists its patterns after its values. Table 0291's
    /// `Zxxx` row (v2.3 to v2.5.1) is not printed; the package adds it, after every printed row.
    public var rows: [Row] {
        var rows = entries.map(Row.value)
        // Ascending, so every row before a pattern's position is already in place.
        for (position, pattern) in zip(patternPositions, patterns).sorted(by: { $0.0 < $1.0 }) {
            rows.insert(.pattern(pattern), at: min(position, rows.count))
        }
        return rows
    }

    /// `true` when the Validator may treat the table as a closed set:
    /// HL7-defined, no local extensions permitted, and at least one
    /// row. Anything else is informational only (req #4).
    public var isClosed: Bool {
        kind == .hl7 && !permitsLocalExtensions && !entries.isEmpty
    }
}
