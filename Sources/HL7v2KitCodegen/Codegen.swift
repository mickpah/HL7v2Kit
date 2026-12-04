// HL7v2KitCodegen — emits Swift TypedSegment structs from schema JSON.
//
// Usage:
//   swift run HL7v2KitCodegen [<schemasRoot>] [<outputRoot>]
//
// Defaults:
//   schemasRoot: ./Resources/schemas
//   outputRoot:  ./Sources/HL7v2Kit/Segment/Generated
//
// The schemas root contains version directories (e.g. v2.5.1/) each with one
// JSON file per segment (e.g. PID.json). Each segment renders once, across
// versions, to
//   <outputRoot>/<SegmentID>.swift
// The output directory is owned by this tool: every file is rendered before any
// is written, and a file there that the run did not produce is deleted.

import Foundation

struct FieldSchema: Decodable {
    let index: Int
    let swiftName: String
    let name: String
    let dataType: String
    let optionality: String
    /// "1", "*", or a decimal bound >= 2 (P6-4).
    let repeatability: String
    /// Optional predicate string controlling when a `.conditional` field
    /// becomes required. See `FieldGrammar.condition` for the grammar.
    /// v0.2-V1.
    let condition: String?
    /// Optional predicate string controlling when a field is PROHIBITED
    /// (populated while the predicate is true fires). See
    /// `FieldGrammar.prohibitedWhen`. M8-D.
    let prohibitedWhen: String?
    /// Severity for the prohibition (`"error"`, `"warning"`, `"info"`);
    /// absent means error. See `FieldGrammar.prohibitedSeverity`. P4.
    let prohibitedSeverity: String?
    /// Track B: presence means the spec's SEQ cell is `1-n` (the field
    /// position recurs across every `|`-separated column). The value is
    /// the plural accessor name emitted alongside the primary accessor.
    let variableColumns: String?
    /// The HL7 code table this coded field draws from (the spec's `TBL#`
    /// column, e.g. `"0074"`), or `nil` for uncoded fields. See
    /// `FieldGrammar.table`. M6-O6.
    let table: String?
    /// The verified record of the `TBL#` cell, for a field of any data type (ADR-016). See
    /// `FieldGrammar.tables`.
    let tables: [String]?
    /// The printed LEN cell, verbatim ("250"; v2.7+ "2..2", "32=", "250#"). M25.
    let length: String?
    /// `true` when the field's own prose leaves its bound table open ("for suggested
    /// values", User-defined, or extensible). See `FieldGrammar.tableOpen`. P2-15.
    let tableOpen: Bool?
    /// The spec citation that justifies `tableOpen`, quoting the field's prose. Read by
    /// the schema audit, not emitted. P2-15.
    let tableOpenCitation: String?
    /// The spec citation for an `optionality` that departs from the printed attribute table,
    /// naming the printed code and quoting the field definition that overrides it (for
    /// example a table R whose definition limits the field to MFN messages). Read by the
    /// schema audit as that slot's optionality whitelist entry (required whenever the
    /// optionality departs from the print), not emitted. P4-30.
    let optionalityCitation: String?
    /// Further prohibitions beyond `prohibitedWhen`, each with its own severity and
    /// spec citation. See `FieldGrammar.additionalProhibitions`. P4-21.
    let additionalProhibitions: [ProhibitionSchema]?
    /// `true` when the stored `condition` is the spec's complete C predicate on this version:
    /// required when true, must not be sent when false (ADR-021). Emitted into the internal
    /// `FullPredicateConditions` lookup, not into `FieldGrammar`. P4-31.
    let conditionIsPredicate: Bool?
    /// The spec citation for `conditionIsPredicate`, quoting the predicate and showing that
    /// nothing lets the field be valued while it is false. Required with the marker; read by
    /// the schema audit, not emitted. P4-31.
    let predicateCitation: String?
    /// Accessor names this field shipped under in a released version before `swiftName`
    /// corrected them. Each is emitted as a deprecated alias that forwards to `swiftName`,
    /// so released source keeps compiling (ADR-014). P6-9.
    let deprecatedSwiftNames: [String]?
    /// 3.23.0: cited cross-segment correlations (ROL-4 against STF-2 and STF-3). See
    /// `FieldGrammar.correlations`; the citation is read by the schema audit, not emitted.
    let correlations: [CorrelationSchema]?
}

struct CorrelationSchema: Decodable {
    let segment: String
    let field: Int
    let part: String
    let components: [String: Int]
    let citation: String
}

/// The `version|SEG-n` key of a field marked `conditionIsPredicate`, or `nil` when it is not
/// marked. Fails codegen on a marker without a citation, on a field that is not printed `C`
/// or has no `condition`, and on a citation without the marker (ADR-021). P4-31.
func fullPredicateKey(_ field: FieldSchema, segmentID: String, version: String) -> String? {
    let context = "\(segmentID)-\(field.index) (v\(version))"
    guard field.conditionIsPredicate == true else {
        precondition(field.predicateCitation == nil && field.conditionIsPredicate == nil,
                     "\(context): predicateCitation or conditionIsPredicate set without conditionIsPredicate: true")
        return nil
    }
    precondition((field.predicateCitation ?? "").trimmingCharacters(in: .whitespaces).count >= 20,
                 "\(context): conditionIsPredicate needs a predicateCitation of at least 20 characters")
    precondition(field.optionality == "C", "\(context): conditionIsPredicate on a field not printed C")
    precondition(!(field.condition ?? "").isEmpty, "\(context): conditionIsPredicate on a field with no condition")
    return "\(version)|\(segmentID)-\(field.index)"
}

/// Emit `FullPredicateConditions+Generated.swift`: the set of fields whose stored condition
/// is the spec's full C predicate (ADR-021). Internal, not public API. P4-31.
func renderFullPredicateConditions(_ schemasByVersion: [String: [SegmentSchema]]) -> String {
    let keys = schemasByVersion.flatMap { version, schemas in
        schemas.flatMap { schema in
            schema.fields.compactMap { fullPredicateKey($0, segmentID: schema.segmentID, version: version) }
        }
    }.sorted()
    let rows = keys.map { "        \"\($0)\"," }.joined(separator: "\n")
    return """
    // Auto-generated by HL7v2KitCodegen. Do not edit by hand.
    // The fields whose schema marks `conditionIsPredicate: true` (ADR-021): the stored
    // condition is the spec's complete C predicate on that version. To change the set,
    // edit Resources/schemas/ and run scripts/regenerate-typed-segments.sh.

    extension FullPredicateConditions {
        /// `version|SEG-n` keys, sorted.
        static let generated: Set<String> = [
    \(rows)
        ]
    }

    """
}

/// One entry of a field's `additionalProhibitions` array. `when` uses the condition
/// grammar; `severity` is `error`, `warning` or `info`; `citation` quotes the spec text
/// (read by the schema audit and required here, not emitted). P4-21. `permitsNull: true`
/// exempts the HL7 null `""` (see `FieldProhibition.permitsNull`). P4-26.
struct ProhibitionSchema: Decodable {
    let when: String?
    let severity: String?
    let citation: String?
    let permitsNull: Bool?
}

/// Render a field's `additionalProhibitions` as the trailing initialiser argument, or `""`
/// when the key is absent so the field keeps a released initialiser. Fails codegen on a
/// malformed rule: a blank or one-token `when`, an unknown severity, a missing citation.
func renderAdditionalProhibitions(_ rules: [ProhibitionSchema]?, context: String) -> String {
    guard let rules else { return "" }
    precondition(!rules.isEmpty, "\(context): additionalProhibitions is empty; omit the key instead")
    let items = rules.enumerated().map { offset, rule -> String in
        let label = "\(context) additionalProhibitions[\(offset)]"
        let when = rule.when ?? ""
        // Plain spaces only, none leading or trailing, at least two tokens. Same rule as
        // `when_is_well_formed` in the private schema audit.
        let otherWhitespace = when.unicodeScalars.contains {
            $0 != " " && CharacterSet.whitespacesAndNewlines.contains($0)
        }
        precondition(!otherWhitespace && !when.hasPrefix(" ") && !when.hasSuffix(" ")
                        && when.split(separator: " ", omittingEmptySubsequences: true).count >= 2,
                     "\(label): when must be a condition '<referent> <predicate>', got '\(when)'")
        let severity = rule.severity ?? ""
        precondition(["error", "warning", "info"].contains(severity),
                     "\(label): severity must be error, warning or info, got '\(severity)'")
        precondition(!(rule.citation ?? "").trimmingCharacters(in: .whitespaces).isEmpty,
                     "\(label): citation is missing")
        let permitsNull = rule.permitsNull == true ? ", permitsNull: true" : ""
        return "FieldProhibition(condition: \(escapeStringLiteral(when)), severity: .\(severity)\(permitsNull))"
    }
    return ", additionalProhibitions: [\(items.joined(separator: ", "))]"
}

struct SegmentSchema: Decodable {
    let segmentID: String
    let version: String
    let description: String
    let fields: [FieldSchema]
}

/// One printed value row of an HL7 code table (M6-O6).
struct TableEntrySchema: Decodable {
    let code: String
    let description: String
}

/// One HL7 code table as printed by one spec version. Hand-curated under
/// `Resources/tables/v<version>/<NNNN>.json`.
struct TableSchema: Decodable {
    let table: String
    let version: String
    let name: String
    let kind: String                      // "HL7" | "User"
    let permitsLocalExtensions: Bool?
    let citation: String?
    let entries: [TableEntrySchema]
    let patterns: [TablePatternSchema]?
}

/// One pattern row of a table (`"patterns"` in the table JSON): a printed
/// row that names a family of codes, e.g. 0203 `NNxxx`.
struct TablePatternSchema: Decodable {
    let code: String
    let description: String
    let regex: String
    /// The row's index among the printed rows, values and patterns together (#58).
    let position: Int?
}

/// HL7 data type codes whose values are scalar enough that the typed
/// accessor returns `String?` (the flattened first-subcomponent value).
let scalarDataTypes: Set<String> = [
    "SI", "ID", "IS", "ST", "NM", "DT", "TM", "TS", "FT", "TX", "DTM",
]

/// HL7 composite data types for which HL7v2Kit ships a Swift struct view.
/// Accessors return `<Composite>?` instead of `Field?` — callers reach
/// into the named accessors on the struct (every component is named; P9-3
/// generates the rest from CompositeViews.swift), with `.field` available
/// for additional repetitions.
///
/// v0.2-C1 shipped XPN / CX / XAD. v0.3-C2 added CE / CWE. v0.3-C3
/// added EI / XCN / XTN. v0.3-C4 closes out the v2.5.1 typed-segment
/// composite landscape with HD / MSG / PT / VID / PL / CNE / XON /
/// EIP — every dataType that appears across the 9 spec § 17 segments
/// is now a typed struct.
let compositeDataTypes: Set<String> = [
    "XPN", "CX", "XAD", "CE", "CWE", "EI", "XCN", "XTN",
    "HD", "MSG", "PT", "VID", "PL", "CNE", "XON", "EIP",
]

/// The HL7 version whose schemas drive typed-segment-struct emission.
/// Other versions (v2.3 / v2.3.1 / v2.4 added in v0.3-G1..G3) contribute
/// only to their per-version `SegmentGrammar+vX_Y_Z.swift` tables; the
/// typed `struct PID` / `struct ORC` / ... shared across all callers
/// lives at the `Generated/` root (one file per segment, version-agnostic
/// names) and represents the union surface. Later versions add accessors on
/// top of this base (P9-5, ADR-020: see UnionSurface.swift); an accessor for a
/// field absent on the message's wire returns nil, the normal Optional contract.
let canonicalVersion = "2.5.1"

/// Swift keywords that can't be bare identifiers — a schema field whose derived
/// swiftName collides (e.g. IN3-8 "Operator" → `operator`) is emitted backtick-escaped.
let swiftKeywords: Set<String> = [
    "operator", "class", "struct", "enum", "protocol", "extension", "func", "var", "let",
    "if", "else", "switch", "case", "default", "for", "while", "repeat", "do", "return",
    "break", "continue", "guard", "defer", "in", "where", "as", "is", "try", "throw",
    "throws", "rethrows", "init", "deinit", "self", "super", "nil", "true", "false",
    "import", "typealias", "associatedtype", "public", "private", "internal", "fileprivate",
    "static", "final", "lazy", "weak", "unowned", "some", "any", "inout", "subscript",
]

func escapedIdentifier(_ s: String) -> String {
    swiftKeywords.contains(s) ? "`\(s)`" : s
}

/// The deprecated aliases for a field's `deprecatedSwiftNames`: each released name forwards to
/// the corrected `swiftName` (ADR-014: deprecate rather than remove). Fails codegen on an
/// empty list, a duplicate, or an alias equal to `swiftName`. P6-9.
func deprecatedAliases(for field: FieldSchema, segmentID: String, returnType: String) -> String {
    guard let names = field.deprecatedSwiftNames else { return "" }
    let context = "\(segmentID)-\(field.index)"
    precondition(!names.isEmpty, "\(context): deprecatedSwiftNames is empty (omit the key instead)")
    precondition(Set(names).count == names.count, "\(context): deprecatedSwiftNames has a duplicate")
    precondition(!names.contains(field.swiftName), "\(context): deprecatedSwiftNames repeats the swiftName")
    let target = escapedIdentifier(field.swiftName)
    return names.map { old in
        """


            /// \(segmentID)-\(field.index): \(field.name). The name this accessor shipped under before
            /// the schema corrected it; use ``\(field.swiftName)``.
            @available(*, deprecated, renamed: "\(field.swiftName)")
            public var \(escapedIdentifier(old)): \(returnType) {
                \(target)
            }
        """
    }.joined()
}

func render(_ schema: SegmentSchema, union: UnionSurface = UnionSurface()) -> String {
    var blocks = schema.fields.map {
        swiftAccessor(for: $0, segmentID: schema.segmentID, notes: union.notes[$0.index] ?? [],
                      all: union.repeats[$0.index], version: schema.version)
    }
    blocks += union.accessors.map {
        swiftAccessor(for: $0.field, segmentID: schema.segmentID, name: $0.swiftName,
                      notes: $0.notes, all: $0.all, plural: false, aliases: false)
    }
    let accessors = blocks.joined(separator: "\n\n")
    let versions = union.segmentVersions.isEmpty ? [schema.version] : union.segmentVersions
    let others = versions.filter { $0 != schema.version }
    let unionLine = others.isEmpty ? "" : "\n// Version union (P9-5, ADR-020) with: \(versionList(others))"
    // A name that already ends in "segment", in any case ("General Segment"), takes no second one.
    let noun = schema.description.lowercased().hasSuffix("segment") ? "" : " segment"

    return """
    // Auto-generated by HL7v2KitCodegen. Do not edit by hand.
    // Source schema: Resources/schemas/v\(schema.version)/\(schema.segmentID).json\(unionLine)
    // Regenerate via scripts/regenerate-typed-segments.sh

    /// \(schema.description)\(noun) (HL7 v\(schema.version)).
    ///
    /// Defined in HL7 \(versionList(versions)).
    /// Accessors read by field position, so one whose DocC names fewer versions returns
    /// whatever that position holds on another version's wire.
    public struct \(schema.segmentID): TypedSegment {
        public static let segmentID = "\(schema.segmentID)"
        public let fields: [Field]

        public init(fields: [Field]) {
            self.fields = fields
        }

    \(accessors)
    }

    """
}

func versionDirName(_ version: String) -> String {
    // v2.5.1 → v2_5_1 (legal Swift identifier piece)
    "v" + version.replacingOccurrences(of: ".", with: "_")
}

struct ConformancePointsSchema: Decodable {
    struct Point: Decodable {
        let id: String
        let revision: Int?
        let page: String
        let appliesTo: String?
        let messageTypes: [String]
        let status: String
        let note: String?
    }
    let profile: String
    let source: String
    let points: [Point]
}

/// Emit a localisation's conformance points (#88) from `Resources/profiles/<profile>/conformance-points.json`.
/// The enum cases are written as given: a value the library's enums lack fails the package build.
func renderConformancePoints(_ file: ConformancePointsSchema) -> String {
    let rows = file.points.map { point in
        "        ConformancePoint(id: \(escapeStringLiteral(point.id)), revision: \(point.revision.map(String.init) ?? "nil"), "
            + "page: \(escapeStringLiteral(point.page)), appliesTo: \(point.appliesTo.map { "." + $0 } ?? "nil"), "
            + "messageTypes: [\(point.messageTypes.map { "." + $0 }.joined(separator: ", "))], status: .\(point.status), "
            + "note: \(point.note.map(escapeStringLiteral) ?? "nil")),"
    }.joined(separator: "\n")
    return """
    // Auto-generated by HL7v2KitCodegen. Do not edit by hand.
    // Source: Resources/profiles/\(file.profile)/conformance-points.json
    // \(file.source)
    // Regenerate via scripts/regenerate-typed-segments.sh

    extension ConformancePoint {
        static let \(file.profile.replacingOccurrences(of: "-", with: "_")): [ConformancePoint] = [
    \(rows)
        ]
    }

    """
}

/// Emit the lookup of where each version prints a segment's attribute table (P17-2), from the
/// extractor output `Resources/sections/v<version>.json`. Fails unless each version's file names
/// exactly that version's schema segments, each with a section and a page.
func renderSegmentSections(from root: URL, schemasByVersion: [String: [SegmentSchema]]) throws -> String {
    struct Resource: Decodable {
        struct Entry: Decodable { let section: String; let page: String }
        let version: String
        let segments: [String: Entry]
    }
    var tables: [String] = []
    var arms: [String] = []
    for (version, schemas) in schemasByVersion.sorted(by: { $0.key < $1.key }) {
        let url = root.appendingPathComponent("v\(version).json")
        guard let data = try? Data(contentsOf: url),
              let resource = try? JSONDecoder().decode(Resource.self, from: data), resource.version == version else {
            FileHandle.standardError.write(Data("HL7v2KitCodegen: cannot read the segment sections of \(version) at \(url.path)\n".utf8))
            throw ExitCode.failure
        }
        let wanted = Set(schemas.map(\.segmentID))
        let bad = wanted.symmetricDifference(resource.segments.keys).sorted()
            + resource.segments.filter { $0.value.section.isEmpty || $0.value.page.isEmpty }.keys.sorted()
        guard bad.isEmpty else {
            FileHandle.standardError.write(Data("HL7v2KitCodegen: \(url.path) does not match the \(version) schemas: \(bad)\n".utf8))
            throw ExitCode.failure
        }
        let rows = resource.segments.sorted(by: { $0.key < $1.key }).map {
            "        \(escapeStringLiteral($0.key)): (\(escapeStringLiteral($0.value.section)), \(escapeStringLiteral($0.value.page))),"
        }.joined(separator: "\n")
        let name = versionDirName(version)
        tables.append("    static let \(name): [String: (section: String, page: String)] = [\n\(rows)\n    ]")
        arms.append("        case .\(name): return \(name)[segmentID]")
    }
    return """
    // Auto-generated by HL7v2KitCodegen. Do not edit by hand.
    // Where each version prints a segment's attribute table: the number of the section heading
    // above it and the page label of its caption. Extracted from the prints into
    // Resources/sections/ (extractor output); regenerate with scripts/regenerate-typed-segments.sh.

    enum SegmentSections {
        /// The section and printed page of `segmentID`'s attribute table in the version `version`
        /// is validated against (``Version/grammarVersion``), or nil when it defines no such segment.
        static func printed(_ segmentID: String, in version: Version) -> (section: String, page: String)? {
            switch version.grammarVersion {
    \(arms.joined(separator: "\n"))
            default: return nil
            }
        }

    \(tables.joined(separator: "\n\n"))
    }

    """
}

/// Emit the codegen-side `SegmentRegistry` extension. Cases are sorted
/// alphabetically by segment ID so the output is deterministic.
func renderRegistry(segmentIDs: [String]) -> String {
    let cases = segmentIDs.sorted().map { id in
        "        case \(id).segmentID: return .typed(AnyTypedSegment(\(id)(fields: unknown.fields)))"
    }.joined(separator: "\n")

    return """
    // Auto-generated by HL7v2KitCodegen. Do not edit by hand.
    // This extension is the source of truth for typed-segment hydration.
    // To register a new segment, add its JSON schema under Resources/schemas/
    // and run scripts/regenerate-typed-segments.sh.

    extension SegmentRegistry {
        /// Hydrate `unknown` into a `.typed` segment if its ID matches a
        /// schema-emitted typed struct. Returns nil for unrecognised IDs so
        /// the caller can fall back to `.unknown` (Z-segment tolerance).
        static func hydrateGenerated(_ unknown: UnknownSegment) -> Segment? {
            switch unknown.segmentID {
    \(cases)
            default:
                return nil
            }
        }
    }

    """
}

/// Emit the validator's per-version `SegmentGrammar` table. The validator
/// reads from this table at runtime — no JSON parsing, no extra bundle.
/// Schemas are sorted by segment ID and fields by ascending `index` so the
/// output is deterministic.
func renderGrammarTable(version: String, schemas: [SegmentSchema]) -> String {
    let versionSwiftName = versionDirName(version)
    let entries = schemas.sorted(by: { $0.segmentID < $1.segmentID }).map { schema in
        let fields = schema.fields.sorted(by: { $0.index < $1.index }).map { field in
            // P6-4: a decimal of 2 or more is a printed RP/# bound ("Y/3", "3").
            let maxRepetitions = Int(field.repeatability).flatMap { $0 > 1 ? $0 : nil }
            precondition(["1", "*"].contains(field.repeatability) || maxRepetitions != nil,
                         "\(schema.segmentID)-\(field.index): repeatability must be 1, * or a bound of 2 or more, got \(field.repeatability)")
            let repeatability = field.repeatability == "*" || maxRepetitions != nil ? ".multiple" : ".single"
            let condition = field.condition.map { escapeStringLiteral($0) } ?? "nil"
            let prohibitedWhen = field.prohibitedWhen.map { escapeStringLiteral($0) } ?? "nil"
            let variableColumns = field.variableColumns != nil ? "true" : "false"
            let table = field.table.map { escapeStringLiteral($0) } ?? "nil"
            let length = field.length.map { escapeStringLiteral($0) } ?? "nil"
            // Emitted only when set, so unmarked fields keep the released initialiser.
            let tableOpen = field.tableOpen == true ? ", tableOpen: true" : ""
            let prohibitedSeverity: String = {
                guard let raw = field.prohibitedSeverity else { return "" }
                precondition(field.prohibitedWhen != nil,
                             "\(schema.segmentID)-\(field.index): prohibitedSeverity is set without prohibitedWhen")
                precondition(["error", "warning", "info"].contains(raw),
                             "\(schema.segmentID)-\(field.index): prohibitedSeverity must be error, warning or info, got \(raw)")
                return ", prohibitedSeverity: .\(raw)"
            }()
            let additionalProhibitions = renderAdditionalProhibitions(
                field.additionalProhibitions, context: "\(schema.segmentID)-\(field.index)")
            // Last in the shared tail, so it is accepted after any of the arguments above (P6-4).
            let bound = maxRepetitions.map { ", maxRepetitions: \($0)" } ?? ""
            // Emitted only when set, after the bound and before the correlations.
            let tables: String = {
                guard let list = field.tables, !list.isEmpty else { return "" }
                return ", tables: [\(list.map { escapeStringLiteral($0) }.joined(separator: ", "))]"
            }()
            // Emitted only when set, so every other field keeps the released initialisers (3.23.0).
            let correlations: String = {
                guard let list = field.correlations, !list.isEmpty else { return "" }
                let items = list.map { c -> String in
                    precondition(["identifier", "name"].contains(c.part), "\(schema.segmentID)-\(field.index): correlation part \(c.part)")
                    let pairs = c.components.map { (Int($0.key)!, $0.value) }.sorted { $0.0 < $1.0 }
                        .map { "\($0.0): \($0.1)" }.joined(separator: ", ")
                    return "FieldCorrelation(segment: \(escapeStringLiteral(c.segment)), field: \(c.field), part: \(escapeStringLiteral(c.part)), components: [\(pairs)])"
                }
                return ", correlations: [\(items.joined(separator: ", "))]"
            }()
            return "            FieldGrammar(index: \(field.index), name: \(escapeStringLiteral(field.name)), dataType: \(escapeStringLiteral(field.dataType)), optionality: .\(optionalityCase(field.optionality)), repeatability: \(repeatability), condition: \(condition), prohibitedWhen: \(prohibitedWhen), variableColumns: \(variableColumns), table: \(table), length: \(length)\(tableOpen)\(prohibitedSeverity)\(additionalProhibitions)\(bound)\(tables)\(correlations)),"
        }.joined(separator: "\n")
        // One typed constant per segment. The whole version used to be a single dictionary
        // literal, which the type checker solves as ONE expression: once fields carried a
        // String literal for the optional `table` (A5), a version's file went from 13 s to
        // 16 min to type-check. A per-segment constant bounds every expression to one segment.
        return """
            private static let \(versionSwiftName)_\(schema.segmentID): SegmentGrammar = SegmentGrammar(
                segmentID: "\(schema.segmentID)",
                name: \(escapeStringLiteral(schema.description)),
                version: "\(schema.version)",
                fields: [
        \(fields)
                ]
            )
        """
    }.joined(separator: "\n\n")
    let keys = schemas.sorted(by: { $0.segmentID < $1.segmentID })
        .map { "        \"\($0.segmentID)\": \(versionSwiftName)_\($0.segmentID)," }
        .joined(separator: "\n")

    return """
    // Auto-generated by HL7v2KitCodegen. Do not edit by hand.
    // Validator looks segments up here at runtime — no JSON parsing needed.
    // To extend a segment's grammar, edit its JSON schema under
    // Resources/schemas/ and run scripts/regenerate-typed-segments.sh.

    extension SegmentGrammarTable {
        public static let \(versionSwiftName): [String: SegmentGrammar] = [
    \(keys)
        ]

    \(entries)
    }

    """
}

struct ComponentSchema: Decodable {
    let index: Int
    let name: String
    let dataType: String?
    let optionality: String
    let length: String?
    /// M26: a cited predicate over sibling components, on components printed C.
    let condition: String?
    /// M27: the same, for the "as of v2.7" rules checked only on opt-in.
    let conformanceCondition: String?
    let tables: [String]?
}

/// 3.22.0: a cited "at least one of" requirement (TXA-22's person).
struct GroupRequirementSchema: Decodable {
    let name: String
    let components: String
    let condition: String
}

struct DataTypeSchema: Decodable {
    let dataType: String
    let version: String
    let name: String
    let components: [ComponentSchema]
    /// P5: the `SEG-N` of a field-local composite (`Resources/datatypes/v<X>/fields/`); nil for a datatype.
    let field: String?
    /// 3.22.0: absent for nearly every grammar.
    let groupRequirements: [GroupRequirementSchema]?
}

/// One `DataTypeGrammar` constant (M10-B; P5 reuses it for field-local composites).
func renderDataTypeConstant(_ constant: String, _ t: DataTypeSchema) -> String {
    let components = t.components.sorted { $0.index < $1.index }.map { c -> String in
        let tables = (c.tables ?? []).map { escapeStringLiteral($0) }.joined(separator: ", ")
        let length = c.length.map { escapeStringLiteral($0) } ?? "nil"
        let condition = c.condition.map { escapeStringLiteral($0) } ?? "nil"
        let conformance = c.conformanceCondition.map { escapeStringLiteral($0) } ?? "nil"
        return "            ComponentGrammar(index: \(c.index), name: \(escapeStringLiteral(c.name)), dataType: \(escapeStringLiteral(c.dataType ?? "")), optionalityCode: \(escapeStringLiteral(c.optionality)), tables: [\(tables)], length: \(length), condition: \(condition), conformanceCondition: \(conformance)),"
    }.joined(separator: "\n")
    let groups = (t.groupRequirements ?? []).map { g in
        "            ComponentGroupRequirement(name: \(escapeStringLiteral(g.name)), components: \(escapeStringLiteral(g.components)), condition: \(escapeStringLiteral(g.condition))),"
    }.joined(separator: "\n")
    // Emitted only when present, so every other grammar's generated text is unchanged.
    let groupArgument = groups.isEmpty ? "" : ",\n        groupRequirements: [\n\(groups)\n        ]"
    return """
        private static let \(constant): DataTypeGrammar = DataTypeGrammar(
            dataType: "\(t.dataType)",
            version: "\(t.version)",
            name: \(escapeStringLiteral(t.name)),
            components: [
    \(components)
            ]\(groupArgument)
        )
    """
}

/// Emit `DataTypeGrammarTable+v<X_Y_Z>.swift` (M10-B). One typed constant per
/// datatype: a single dictionary literal for a whole version is one expression
/// to the type checker, and the grammar tables showed what that costs. P5 adds
/// `v<X_Y_Z>_fields`, the field-local composites keyed `SEG-N`.
func renderDataTypeTable(versionSwiftName: String, sourceDir: String, types: [DataTypeSchema], fields: [DataTypeSchema] = []) -> String {
    let sorted = types.sorted { $0.dataType < $1.dataType }
    let sortedFields = fields.sorted { ($0.field ?? "") < ($1.field ?? "") }
    func fieldConstant(_ t: DataTypeSchema) -> String {
        "\(versionSwiftName)_field_\((t.field ?? "").replacingOccurrences(of: "-", with: "_"))"
    }
    let constants = (sorted.map { renderDataTypeConstant("\(versionSwiftName)_\($0.dataType)", $0) }
        + sortedFields.map { renderDataTypeConstant(fieldConstant($0), $0) }).joined(separator: "\n\n")
    let keys = sorted.map { "        \"\($0.dataType)\": \(versionSwiftName)_\($0.dataType)," }.joined(separator: "\n")
    let fieldKeys = sortedFields.map { "        \"\($0.field ?? "")\": \(fieldConstant($0))," }.joined(separator: "\n")
    let fieldDictionary = sortedFields.isEmpty
        ? "    static let \(versionSwiftName)_fields: [String: DataTypeGrammar] = [:]"
        : "    static let \(versionSwiftName)_fields: [String: DataTypeGrammar] = [\n\(fieldKeys)\n    ]"
    return """
    // Auto-generated by HL7v2KitCodegen. Do not edit by hand.
    // Source: Resources/datatypes/\(sourceDir)/*.json and \(sourceDir)/fields/*.json
    // Regenerate via scripts/regenerate-typed-segments.sh

    extension DataTypeGrammarTable {
        static let \(versionSwiftName): [String: DataTypeGrammar] = [
    \(keys)
        ]

    \(fieldDictionary)

    \(constants)
    }

    """
}

struct VMRRowSchema: Decodable {
    let path: String
    let name: String
    let obx2: String
    let min: Int
    let max: Int?
    let kind: String
}

struct VMRTableSchema: Decodable {
    let profile: String
    let citation: String
    let root: String
    let elements: [VMRRowSchema]
}

/// Emit `VMRImplementationTable+<profile>.swift` (M12-B). An array of 89 small
/// initialiser calls with no optional-literal arguments type-checks quickly; `max` is
/// written as an explicit `Int?` expression for that reason.
func renderVMRTable(_ table: VMRTableSchema) -> String {
    let name = table.profile.replacingOccurrences(of: "-", with: "_")
    let rows = table.elements.map { e -> String in
        let max = e.max.map { "Optional(\($0))" } ?? "Int?.none"
        return "        VMRElement(path: \(escapeStringLiteral(e.path)), name: \(escapeStringLiteral(e.name)), obx2: \(escapeStringLiteral(e.obx2)), min: \(e.min), max: \(max), kind: \(escapeStringLiteral(e.kind))),"
    }.joined(separator: "\n")
    return """
    // Auto-generated by HL7v2KitCodegen. Do not edit by hand.
    // Source: Resources/profiles/\(table.profile)/vmr-table.json
    // \(table.citation)
    // Regenerate via scripts/regenerate-typed-segments.sh

    extension VMRImplementationTable {
        static let \(name): [VMRElement] = [
    \(rows)
        ]
    }

    """
}

struct AttributeTablesSchema: Decodable {
    struct Table: Decodable {
        struct Row: Decodable {
            let seq: Int
            let optCode: String
            let page: Int
        }
        let segment: String
        let fields: [Row]
    }
    let source: String
    let tables: [Table]
}

/// Emit `AttributeUsageTable+<profile>.swift` (#34): one row per printed row of the
/// localisation's segment attribute tables, with its OPT code and page.
func renderAttributeUsageTable(_ file: AttributeTablesSchema, profile: String) -> String {
    let name = profile.replacingOccurrences(of: "-", with: "_")
    let rows = file.tables.flatMap { table in
        table.fields.map { row in
            "        AttributeUsageRow(segment: \(escapeStringLiteral(table.segment)), field: \(row.seq), code: \(escapeStringLiteral(row.optCode)), page: \(row.page)),"
        }
    }.joined(separator: "\n")
    return """
    // Auto-generated by HL7v2KitCodegen. Do not edit by hand.
    // Source: Resources/profiles/\(profile)/attribute-tables.json
    // \(file.source), segment attribute tables
    // Regenerate via scripts/regenerate-typed-segments.sh

    extension AttributeUsageTable {
        static let \(name): [AttributeUsageRow] = [
    \(rows)
        ]
    }

    """
}

/// Map a table JSON's `kind` string to its `HL7Table.Kind` Swift case.
///
/// Unknown values fail the build rather than defaulting. `.hl7` with rows
/// and no local extensions is exactly the combination that makes
/// `HL7Table.isClosed` true, so a miscoded user-defined table (`"user"`,
/// `"USER"`, a typo) would silently ship as an enforceable closed set.
/// `context` names the offending file or table in the diagnostic.
func tableKindCase(_ kind: String, context: String) throws -> String {
    switch kind {
    case "HL7":  return ".hl7"
    case "User": return ".userDefined"
    default:
        FileHandle.standardError.write(Data(
            "HL7v2KitCodegen: \(context): unknown table kind \"\(kind)\" — expected \"HL7\" or \"User\"\n".utf8))
        throw ExitCode.failure
    }
}

/// Emit one version's `HL7TableRegistry` dictionary. One `static let`
/// per table with an explicit element type keeps type-checking linear
/// on the large versions. Tables are sorted by number so the output is
/// deterministic; a version with no curated tables emits `[:]`.
func renderTableRegistry(versionSwiftName: String, sourceDir: String, tables: [TableSchema]) throws -> String {
    let sorted = tables.sorted { $0.table < $1.table }
    let header = """
    // Auto-generated by HL7v2KitCodegen. Do not edit by hand.
    // Source: Resources/tables/\(sourceDir)/*.json
    // Regenerate via scripts/regenerate-typed-segments.sh

    """

    guard !sorted.isEmpty else {
        return header + """

        extension HL7TableRegistry {
            public static let \(versionSwiftName): [String: HL7Table] = [:]
        }

        """
    }

    let constants = try sorted.map { t -> String in
        let kind = try tableKindCase(t.kind, context: "table \(t.table) (v\(t.version))")
        let entries = t.entries.map {
            "            HL7Table.Entry(code: \(escapeStringLiteral($0.code)), description: \(escapeStringLiteral($0.description))),"
        }.joined(separator: "\n")
        for p in t.patterns ?? [] {
            _ = try NSRegularExpression(pattern: p.regex)   // fail the codegen on a malformed pattern
            guard p.regex.hasPrefix("^"), p.regex.hasSuffix("$") else {
                FileHandle.standardError.write(Data(
                    "HL7v2KitCodegen: table \(t.table) (v\(t.version)): pattern \"\(p.code)\" regex \"\(p.regex)\" is not anchored — expected \"^...$\"\n".utf8))
                throw ExitCode.failure
            }
        }
        let patternLines = (t.patterns ?? []).map {
            "            HL7Table.CodePattern(code: \(escapeStringLiteral($0.code)), description: \(escapeStringLiteral($0.description)), regex: \(escapeStringLiteral($0.regex))),"
        }
        // Every pattern row gives its printed position, or none does; the positions are distinct
        // places among the table's rows.
        let positions = (t.patterns ?? []).compactMap(\.position)
        let rowCount = t.entries.count + (t.patterns ?? []).count
        if !positions.isEmpty, positions.count != (t.patterns ?? []).count
            || Set(positions).count != positions.count || positions.contains(where: { !(0..<rowCount).contains($0) }) {
            FileHandle.standardError.write(Data(
                "HL7v2KitCodegen: table \(t.table) (v\(t.version)): pattern positions \(positions) are not distinct places among \(rowCount) rows, one per pattern\n".utf8))
            throw ExitCode.failure
        }
        let positionsArgument = positions.isEmpty ? "" : ",\n        patternPositions: \(positions)"
        let patternsArgument = patternLines.isEmpty ? "" :
            ",\n        patterns: [\n" + patternLines.joined(separator: "\n") + "\n        ] as [HL7Table.CodePattern]"
            + positionsArgument
        return """
            static let t\(t.table)_\(versionSwiftName) = HL7Table(
                number: "\(t.table)",
                name: \(escapeStringLiteral(t.name)),
                kind: \(kind),
                permitsLocalExtensions: \(t.permitsLocalExtensions ?? false),
                entries: [
        \(entries)
                ] as [HL7Table.Entry]\(patternsArgument)
            )
        """
    }.joined(separator: "\n\n")
    let keys = sorted.map { "        \"\($0.table)\": t\($0.table)_\(versionSwiftName)," }.joined(separator: "\n")

    return header + """

    extension HL7TableRegistry {
        public static let \(versionSwiftName): [String: HL7Table] = [
    \(keys)
        ]

    \(constants)
    }

    """
}

/// Map a single-letter HL7 optionality code to a Swift enum case name.
func optionalityCase(_ code: String) -> String {
    switch code {
    case "R": return "required"
    case "O": return "optional"
    case "C": return "conditional"
    case "X": return "notSupported"
    case "B": return "backwardCompat"
    case "W": return "withdrawn"
    default:  return "optional"   // Default to permissive on unknown codes.
    }
}

/// Render a Swift string literal that round-trips the input value safely
/// (handles backslash and quote characters). Deliberately hand-rolled:
/// `String(reflecting:)` additionally escapes apostrophes (`\'`), which
/// would churn every grammar-table line containing a possessive name.
func escapeStringLiteral(_ s: String) -> String {
    let escaped = s
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
    return "\"\(escaped)\""
}

@main
struct Codegen {
    static func main() throws {
        let args = CommandLine.arguments
        let cwd = FileManager.default.currentDirectoryPath
        let schemasRoot = URL(fileURLWithPath: args.count > 1 ? args[1] : "\(cwd)/Resources/schemas")
        let outputRoot = URL(fileURLWithPath: args.count > 2 ? args[2] : "\(cwd)/Sources/HL7v2Kit/Segment/Generated")
        let tablesRoot = URL(fileURLWithPath: args.count > 3 ? args[3] : "\(cwd)/Resources/tables")
        let tablesOutputRoot = URL(fileURLWithPath: args.count > 4 ? args[4] : "\(cwd)/Sources/HL7v2Kit/Tables/Generated")
        let structBasePins = try StructBasePins.load(
            URL(fileURLWithPath: args.count > 13 ? args[13] : "\(cwd)/Resources/struct-bases.json"))

        let fm = FileManager.default

        let versionDirs = try fm.contentsOfDirectory(at: schemasRoot, includingPropertiesForKeys: nil)
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false }

        guard !versionDirs.isEmpty else {
            FileHandle.standardError.write(Data("HL7v2KitCodegen: no version directories under \(schemasRoot.path)\n".utf8))
            throw ExitCode.failure
        }

        var emitted = 0
        var emittedSegmentIDs: Set<String> = []
        var schemasByVersion: [String: [SegmentSchema]] = [:]
        for versionURL in versionDirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let version = versionURL.lastPathComponent.replacingOccurrences(of: "v", with: "", options: [.anchored])
            let segmentFiles = try fm.contentsOfDirectory(at: versionURL, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }
                .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })

            for schemaURL in segmentFiles {
                let data = try Data(contentsOf: schemaURL)
                let schema = try JSONDecoder().decode(SegmentSchema.self, from: data)
                schemasByVersion[version, default: []].append(schema)
            }
        }

        // Union surface (P9-5, V282-C10, ADR-020; supersedes the v3-C5 fallback
        // pass). Each segment struct emits once, at the Generated/ root (the
        // struct is shared across versions; per-version field sets live in the
        // SegmentGrammar+vX_Y_Z.swift tables), from its base schema: the version
        // pinned in Resources/struct-bases.json (P10-3: a released struct's base
        // never moves), else canonical v2.5.1, else the earliest version that
        // defines the segment (StructBase.swift). The other
        // versions add accessors on top (later element names, fields past the
        // base maximum, `<name>As<T>` where a scalar or raw field is printed as a
        // composite, `<name>All` where any version repeats the field) and DocC
        // naming the versions each accessor applies to. See UnionSurface.swift.
        var schemasBySegment: [String: [SegmentSchema]] = [:]
        for version in schemasByVersion.keys.sorted(by: versionLess) {
            for schema in schemasByVersion[version] ?? [] {
                schemasBySegment[schema.segmentID, default: []].append(schema)
            }
        }
        // All-or-nothing: render every file for the directory first, then write
        // them and delete any file the run did not produce (writeGeneratedDirectory).
        var rendered: [(file: URL, source: String)] = []
        for (segmentID, schemas) in schemasBySegment.sorted(by: { $0.key < $1.key }) {
            let base = try structBase(segmentID: segmentID, schemas: schemas, pins: structBasePins)
            let union = try unionSurface(base: base, others: schemas.filter { $0.version != base.version })
            rendered.append((outputRoot.appendingPathComponent("\(segmentID).swift"), render(base, union: union)))
            emitted += 1
            emittedSegmentIDs.insert(segmentID)
        }

        // The cross-version SegmentRegistry extension.
        rendered.append((outputRoot.appendingPathComponent("SegmentRegistry+Generated.swift"),
                         renderRegistry(segmentIDs: Array(emittedSegmentIDs))))

        // The per-version SegmentGrammar table consumed by Validator.
        for (version, schemas) in schemasByVersion.sorted(by: { $0.key < $1.key }) {
            rendered.append((outputRoot.appendingPathComponent("SegmentGrammar+\(versionDirName(version)).swift"),
                             renderGrammarTable(version: version, schemas: schemas)))
        }

        // P4-31: the full-predicate marking (ADR-021).
        rendered.append((outputRoot.appendingPathComponent("FullPredicateConditions+Generated.swift"),
                         renderFullPredicateConditions(schemasByVersion)))
        // P17-2 (#87): where each version prints a segment's attribute table (positional argument 14).
        let sectionsRoot = URL(fileURLWithPath: args.count > 14 ? args[14] : "\(cwd)/Resources/sections")
        rendered.append((outputRoot.appendingPathComponent("SegmentSections+Generated.swift"),
                         try renderSegmentSections(from: sectionsRoot, schemasByVersion: schemasByVersion)))
        try writeGeneratedDirectory(rendered, into: outputRoot)

        // Emit the per-version HL7 code-table registry (M6-O6). Version
        // directories are the ones whose name starts with "v"; anything
        // else under Resources/tables (the locale axis, stray files) is
        // not a spec version and is skipped.
        if fm.fileExists(atPath: tablesRoot.path) {
            let tableVersionDirs = try fm.contentsOfDirectory(at: tablesRoot, includingPropertiesForKeys: nil)
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false }
                .filter { $0.lastPathComponent.hasPrefix("v") }
                .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            // The locale axis (A6): Resources/tables/locale/<locale-id>/ holds a locale's own
            // printed rendering of a table, keyed by the HL7Locale raw value. Each file's
            // "version" carries that id, so the same misfiled-table guard applies.
            let localeRoot = tablesRoot.appendingPathComponent("locale")
            let tableLocaleDirs = fm.fileExists(atPath: localeRoot.path)
                ? try fm.contentsOfDirectory(at: localeRoot, includingPropertiesForKeys: nil)
                    .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false }
                    .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                : []

            try fm.createDirectory(at: tablesOutputRoot, withIntermediateDirectories: true)
            for versionURL in tableVersionDirs + tableLocaleDirs {
                let isLocale = versionURL.deletingLastPathComponent().lastPathComponent == "locale"
                let version = isLocale
                    ? versionURL.lastPathComponent
                    : versionURL.lastPathComponent.replacingOccurrences(of: "v", with: "", options: [.anchored])
                let tableFiles = try fm.contentsOfDirectory(at: versionURL, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension == "json" }
                    .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                var tables: [TableSchema] = []
                for tableURL in tableFiles {
                    let data = try Data(contentsOf: tableURL)
                    let table: TableSchema
                    do {
                        table = try JSONDecoder().decode(TableSchema.self, from: data)
                    } catch {
                        FileHandle.standardError.write(Data(
                            "HL7v2KitCodegen: \(tableURL.path): malformed table JSON — \(error)\n".utf8))
                        throw ExitCode.failure
                    }
                    // A table that disagrees with where it sits would be
                    // emitted under the wrong number or version silently.
                    _ = try tableKindCase(table.kind, context: tableURL.path)
                    let expectedNumber = tableURL.deletingPathExtension().lastPathComponent
                    guard table.table == expectedNumber else {
                        FileHandle.standardError.write(Data(
                            "HL7v2KitCodegen: \(tableURL.path): table number \"\(table.table)\" does not match the filename \"\(expectedNumber)\"\n".utf8))
                        throw ExitCode.failure
                    }
                    guard table.version == version else {
                        FileHandle.standardError.write(Data(
                            "HL7v2KitCodegen: \(tableURL.path): version \"\(table.version)\" does not match its directory \"\(versionURL.lastPathComponent)\"\n".utf8))
                        throw ExitCode.failure
                    }
                    tables.append(table)
                }
                let versionSwiftName = isLocale
                    ? version.replacingOccurrences(of: "-", with: "_")
                    : versionDirName(version)
                let source = try renderTableRegistry(
                    versionSwiftName: versionSwiftName,
                    sourceDir: isLocale ? "locale/\(version)" : versionURL.lastPathComponent,
                    tables: tables)
                let outFile = tablesOutputRoot.appendingPathComponent("HL7TableRegistry+\(versionSwiftName).swift")
                try Data(source.utf8).write(to: outFile)
                print("emitted \(outFile.path) (\(tables.count) table(s))")
            }
        } else {
            print("HL7v2KitCodegen: no tables root at \(tablesRoot.path) — skipping table registry")
        }

        // M12-B: locale profile artefacts (the AU VMR implementation table).
        let profilesRoot = URL(fileURLWithPath: args.count > 7 ? args[7] : "\(cwd)/Resources/profiles")
        let profilesOutputRoot = URL(fileURLWithPath: args.count > 8 ? args[8] : "\(cwd)/Sources/HL7v2Kit/Locale/Generated")
        if fm.fileExists(atPath: profilesRoot.path) {
            try fm.createDirectory(at: profilesOutputRoot, withIntermediateDirectories: true)
            for dirURL in try fm.contentsOfDirectory(at: profilesRoot, includingPropertiesForKeys: nil)
                .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                // #34: the localisation's segment attribute tables.
                let attributesURL = dirURL.appendingPathComponent("attribute-tables.json")
                if fm.fileExists(atPath: attributesURL.path) {
                    let file: AttributeTablesSchema
                    do {
                        file = try JSONDecoder().decode(AttributeTablesSchema.self, from: Data(contentsOf: attributesURL))
                    } catch {
                        FileHandle.standardError.write(Data(
                            "HL7v2KitCodegen: \(attributesURL.path): malformed attribute tables JSON — \(error)\n".utf8))
                        throw ExitCode.failure
                    }
                    let profile = dirURL.lastPathComponent
                    let outFile = profilesOutputRoot.appendingPathComponent(
                        "AttributeUsageTable+\(profile.replacingOccurrences(of: "-", with: "_")).swift")
                    try Data(renderAttributeUsageTable(file, profile: profile).utf8).write(to: outFile)
                    print("emitted \(outFile.path) (\(file.tables.reduce(0) { $0 + $1.fields.count }) row(s))")
                }
                // #88 (P17-4): the localisation's conformance points.
                let pointsURL = dirURL.appendingPathComponent("conformance-points.json")
                if fm.fileExists(atPath: pointsURL.path) {
                    let profile = dirURL.lastPathComponent
                    guard let file = try? JSONDecoder().decode(ConformancePointsSchema.self, from: Data(contentsOf: pointsURL)),
                          file.profile == profile, !file.points.isEmpty else {
                        FileHandle.standardError.write(Data(
                            "HL7v2KitCodegen: \(pointsURL.path): malformed conformance points JSON, or not this profile's\n".utf8))
                        throw ExitCode.failure
                    }
                    let outFile = profilesOutputRoot.appendingPathComponent(
                        "ConformancePoint+\(profile.replacingOccurrences(of: "-", with: "_")).swift")
                    try Data(renderConformancePoints(file).utf8).write(to: outFile)
                    print("emitted \(outFile.path) (\(file.points.count) point(s))")
                }
                let fileURL = dirURL.appendingPathComponent("vmr-table.json")
                guard fm.fileExists(atPath: fileURL.path) else { continue }
                let table: VMRTableSchema
                do {
                    table = try JSONDecoder().decode(VMRTableSchema.self, from: Data(contentsOf: fileURL))
                } catch {
                    FileHandle.standardError.write(Data(
                        "HL7v2KitCodegen: \(fileURL.path): malformed VMR table JSON — \(error)\n".utf8))
                    throw ExitCode.failure
                }
                guard table.profile == dirURL.lastPathComponent else {
                    FileHandle.standardError.write(Data(
                        "HL7v2KitCodegen: \(fileURL.path): profile \"\(table.profile)\" does not match its directory\n".utf8))
                    throw ExitCode.failure
                }
                let outFile = profilesOutputRoot.appendingPathComponent(
                    "VMRImplementationTable+\(table.profile.replacingOccurrences(of: "-", with: "_")).swift")
                try Data(renderVMRTable(table).utf8).write(to: outFile)
                print("emitted \(outFile.path) (\(table.elements.count) row(s))")
            }
        }

        // M10-B: datatype component tables.
        var dataTypesByVersion: [String: [DataTypeSchema]] = [:]
        let dataTypesRoot = URL(fileURLWithPath: args.count > 5 ? args[5] : "\(cwd)/Resources/datatypes")
        let dataTypesOutputRoot = URL(fileURLWithPath: args.count > 6 ? args[6] : "\(cwd)/Sources/HL7v2Kit/DataTypes/Generated")
        if fm.fileExists(atPath: dataTypesRoot.path) {
            try fm.createDirectory(at: dataTypesOutputRoot, withIntermediateDirectories: true)
            let dirs = try fm.contentsOfDirectory(at: dataTypesRoot, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("v") }
                .sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            for dirURL in dirs {
                let version = dirURL.lastPathComponent.replacingOccurrences(of: "v", with: "", options: [.anchored])
                var types: [DataTypeSchema] = []
                for fileURL in try fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil)
                    .filter({ $0.pathExtension == "json" }) {
                    let type: DataTypeSchema
                    do {
                        type = try JSONDecoder().decode(DataTypeSchema.self, from: Data(contentsOf: fileURL))
                    } catch {
                        FileHandle.standardError.write(Data(
                            "HL7v2KitCodegen: \(fileURL.path): malformed datatype JSON — \(error)\n".utf8))
                        throw ExitCode.failure
                    }
                    guard type.dataType == fileURL.deletingPathExtension().lastPathComponent, type.version == version else {
                        FileHandle.standardError.write(Data(
                            "HL7v2KitCodegen: \(fileURL.path): dataType / version do not match the path\n".utf8))
                        throw ExitCode.failure
                    }
                    types.append(type)
                }
                dataTypesByVersion[version] = types
                // P5: field-local composites, Resources/datatypes/v<X>/fields/<SEG>-<N>.json.
                var fields: [DataTypeSchema] = []
                let fieldsURL = dirURL.appendingPathComponent("fields")
                if fm.fileExists(atPath: fieldsURL.path) {
                    for fileURL in try fm.contentsOfDirectory(at: fieldsURL, includingPropertiesForKeys: nil)
                        .filter({ $0.pathExtension == "json" }) {
                        let type: DataTypeSchema
                        do {
                            type = try JSONDecoder().decode(DataTypeSchema.self, from: Data(contentsOf: fileURL))
                        } catch {
                            FileHandle.standardError.write(Data(
                                "HL7v2KitCodegen: \(fileURL.path): malformed field grammar JSON — \(error)\n".utf8))
                            throw ExitCode.failure
                        }
                        guard type.field == fileURL.deletingPathExtension().lastPathComponent, type.version == version else {
                            FileHandle.standardError.write(Data(
                                "HL7v2KitCodegen: \(fileURL.path): field / version do not match the path\n".utf8))
                            throw ExitCode.failure
                        }
                        // The key becomes part of a Swift identifier (`v2_4_field_IN3_20`).
                        guard let key = type.field, key.range(of: "^[A-Z][A-Z0-9]{2}-[1-9][0-9]*$", options: .regularExpression) != nil else {
                            FileHandle.standardError.write(Data(
                                "HL7v2KitCodegen: \(fileURL.path): field is not SEG-N\n".utf8))
                            throw ExitCode.failure
                        }
                        fields.append(type)
                    }
                }
                let swiftName = versionDirName(version)
                let outFile = dataTypesOutputRoot.appendingPathComponent("DataTypeGrammarTable+\(swiftName).swift")
                try Data(renderDataTypeTable(versionSwiftName: swiftName, sourceDir: dirURL.lastPathComponent, types: types, fields: fields).utf8)
                    .write(to: outFile)
                print("emitted \(outFile.path) (\(types.count) datatype(s), \(fields.count) field-local)")
            }
        }

        // P9-3 (V251-C11, ADR-020): generated composite-view component accessors.
        let compositesFile = URL(fileURLWithPath: args.count > 9 ? args[9] : "\(cwd)/Resources/composites/composite-views.json")
        let compositesOutputRoot = URL(fileURLWithPath: args.count > 10 ? args[10] : "\(cwd)/Sources/HL7v2Kit/Composite/Generated")
        // Required: without it the generated views would go stale unseen.
        try emitCompositeViews(specFile: compositesFile, outputRoot: compositesOutputRoot,
                               dataTypesByVersion: dataTypesByVersion)

        // ADR-019: message structures (positional arguments 11 and 12). Required, like the composites.
        let structuresRoot = URL(fileURLWithPath: args.count > 11 ? args[11] : "\(cwd)/Resources/structures")
        let structuresOutputRoot = URL(fileURLWithPath: args.count > 12 ? args[12] : "\(cwd)/Sources/HL7v2Kit/Structures/Generated")
        // P8b-1: the modelled versions are the schema version directories.
        let modelledVersions = Set(versionDirs.map {
            $0.lastPathComponent.replacingOccurrences(of: "v", with: "", options: [.anchored])
        })
        // S2-2 (guard 3): each version's segment IDs are its schema file names.
        var segmentGrammar: [String: Set<String>] = [:]
        for dir in versionDirs {
            let version = dir.lastPathComponent.replacingOccurrences(of: "v", with: "", options: [.anchored])
            segmentGrammar[version] = Set(try fm.contentsOfDirectory(atPath: dir.path)
                .filter { $0.range(of: "^[A-Z][A-Z0-9]{2}\\.json$", options: .regularExpression) != nil }
                .map { String($0.dropLast(5)) })
        }
        try emitStructureTables(from: structuresRoot, to: structuresOutputRoot, modelledVersions: modelledVersions,
                                grammar: segmentGrammar)

        print("HL7v2KitCodegen: \(emitted) segment(s) emitted under \(outputRoot.path)")
    }
}

enum ExitCode: Error { case failure }
