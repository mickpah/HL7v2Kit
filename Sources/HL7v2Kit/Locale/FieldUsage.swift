// FieldUsage.swift
// The usage a localisation gives a field, and the public read of it (ADR-007). Not a kernel
// file: the read in a message uses the Validator's condition evaluator.

/// The usage code a localisation prints for a field: the six codes of a conformance profile
/// (ADR-007) and `B`, which a localisation's attribute table may carry over from the base
/// standard. The raw value is the printed letter.
///
/// The AU ADRM 2021.1 defines all six profile codes (section 1) but prints its segment
/// attribute tables with the base standard's OPT column: its fields carry `R`, `O`, `C`, `B`
/// and `X`, and none carries `RE` or `CE`.
///
/// - Note: **Open** enum per ADR-014; switch with `@unknown default`.
public enum FieldUsage: String, Sendable, Equatable, Hashable, CaseIterable {
    /// R: required. A sender must value the field.
    case required = "R"
    /// RE: required, but may be empty when the sender does not hold the data.
    case requiredOrEmpty = "RE"
    /// O: optional.
    case optional = "O"
    /// C: conditional. The localisation states when the field is required.
    case conditional = "C"
    /// CE: conditional, but may be empty.
    case conditionalOrEmpty = "CE"
    /// X: not used in this localisation.
    case notUsed = "X"
    /// B: kept for backward compatibility with earlier versions of the base standard.
    case backwardCompatible = "B"
}

/// The usage a localisation gives a field, with where it is stated.
public struct LocaleFieldUsage: Sendable, Equatable, Hashable {
    /// Where a usage is stated.
    ///
    /// - Note: **Open** enum per ADR-014; switch with `@unknown default`.
    public enum Source: Sendable, Equatable, Hashable {
        /// The OPT cell of the localisation's own segment attribute table.
        case attributeTable
        /// A conformance statement of the localisation that applies to the message asked about.
        case conformanceStatement
    }

    /// One statement of the localisation that gives a usage, as the document prints it.
    public struct Statement: Sendable, Equatable, Hashable {
        /// The statement's published number, such as `HL7au:000041`, without a revision mark
        /// (see ``revision``). `nil` where the statement is the package's own reading of the
        /// document's prose (PID-1's, from a footnote to the PID attribute table).
        public let id: String?
        /// The revision of a revised statement: the number Appendix 5 prints in brackets after
        /// its identifier, such as `2` for `HL7au:000041 (r2)` (ADRM 2021.1 p 416). `nil` where
        /// the statement prints none, or has no number.
        public let revision: Int?
        /// The page the statement is printed on.
        public let page: Int
        /// The statement's text as the document prints it, without the package's notes.
        public let text: String

        init(id: String?, revision: Int? = nil, page: Int, text: String) {
            self.id = id
            self.revision = revision
            self.page = page
            self.text = text
        }
    }

    /// The usage code.
    public let usage: FieldUsage
    /// Whether the attribute table or a conformance statement gives it.
    public let source: Source
    /// Where the localisation states it: the document, table and page, or the statement, with
    /// the package's notes. The parts are also given apart: ``page``, ``section`` and
    /// ``statements``.
    ///
    /// A number such as `HL7au:000041 (r2)` carries its revision mark: Appendix 5 prints the
    /// revision number of a revised statement in brackets after its identifier (ADRM 2021.1
    /// p 416), also given as ``Statement/revision``. `HL7au:000032 / 000032.2` names two statements that OBR-24's usage draws on,
    /// 000032 for results and its point 000032.2 for referrals, and gives the second's page.
    public let citation: String
    /// The page the usage is stated on: the attribute table's, or the first statement's.
    /// `nil` where the package records none.
    public let page: Int?
    /// The part of the document that states it: the attribute table (`"MSH attribute table"`),
    /// or the section the statements are printed in. `nil` where the package records none.
    public let section: String?
    /// The statements that give the usage in the message asked about, each with its number,
    /// revision, page and text. Empty for a usage read from an attribute table. Where a field's usage
    /// draws on a statement per message, only the one for this message is here: OBR-24 gives
    /// HL7au:000032 (p 443) in a result and 000032.2 (p 444) in a referral.
    public let statements: [Statement]

    // A usage a profile override states, with the parts the override records (#60), keeping the
    // statements whose own message scope `holds`.
    init(statedBy override: FieldOverride, usage: FieldUsage, locale: HL7Locale,
         holds: (String) -> Bool = { _ in true }) {
        let statements = (override.usageSource?.statements ?? [])
            .filter { $0.scope.map(holds) ?? true }.map(\.statement)
        self.init(usage: usage, source: .conformanceStatement,
                  citation: override.specCitation ?? "\(locale.rawValue):\(override.segmentID)-\(override.fieldIndex)",
                  page: statements.first?.page, section: override.usageSource?.section, statements: statements)
    }

    init(usage: FieldUsage, source: Source, citation: String, page: Int?, section: String?, statements: [Statement]) {
        self.usage = usage
        self.source = source
        self.citation = citation
        self.page = page
        self.section = section
        self.statements = statements
    }
}

// Where a profile override's usage is stated: the document's section and its statements (#60).
struct UsageSource: Sendable, Equatable, Hashable {
    // A statement, and the messages it speaks of where that is narrower than the override's own
    // condition, in the shared condition grammar (`"messageCode = ORU"`); nil for every message.
    struct Scoped: Sendable, Equatable, Hashable {
        let statement: LocaleFieldUsage.Statement
        let scope: String?
    }

    let section: String
    let statements: [Scoped]

    init(section: String, statements: [Scoped]) {
        self.section = section
        self.statements = statements
    }

    init(section: String, statements: [LocaleFieldUsage.Statement]) {
        self.init(section: section, statements: statements.map { Scoped(statement: $0, scope: nil) })
    }
}

extension HL7Locale {
    /// The usage this localisation's own segment attribute table prints for `field` (1-based)
    /// of `segment`, whether or not it differs from the base standard's optionality
    /// (``FieldGrammar/optionality``).
    ///
    /// `nil` under ``international``, for a segment the localisation prints no attribute table
    /// for, for a field past its table, and where the table prints no code (in the ADRM, the
    /// reserved MSH-22 to MSH-26 and PV2-39). This is what the document prints, not what the
    /// ``Validator`` enforces: see the Australian localisation article for the cells it does
    /// not yet check. A conformance statement may give a field another usage in particular
    /// messages: ``fieldUsage(at:in:)`` applies those.
    public func fieldUsage(segment: String, field: Int) -> LocaleFieldUsage? {
        guard self == .auLocalisation,
              let row = AttributeUsageTable.row(segment: segment, field: field, in: AttributeUsageTable.au_adrm_2021),
              let usage = FieldUsage(rawValue: row.code) else { return nil }
        return LocaleFieldUsage(usage: usage, source: .attributeTable,
                                citation: "HL7AUSD-STD-OO-ADRM-2021.1, \(segment) attribute table, p \(row.page)",
                                page: row.page, section: "\(segment) attribute table", statements: [])
    }

    /// The usage of the field `path` names in `message`: the usage a conformance statement of
    /// this localisation gives it when the statement applies to this message and segment, and
    /// otherwise the attribute table's (``fieldUsage(segment:field:)``).
    ///
    /// Only a statement of usage is applied, read with the ``Validator``'s own condition
    /// evaluator and its reading of groups: a field the validator reports as profile-required
    /// reads as ``FieldUsage/required`` here, from the statement that gives it
    /// (``LocaleFieldUsage/Source/conformanceStatement``), or from the table where the profile
    /// enforces a cell as the table prints it (PV1-1, RF1-1, RF1-7). In the ADRM, MSH-6 is `O`
    /// in the attribute table and required in an ORM. A statement that turns on a caller's
    /// assertion cannot be read from the message: the read evaluates with the default options,
    /// so PV1-9, required in an ORU on ``ValidationOptions/auMessagingService``, reads as the
    /// table's `C`. A statement that
    /// a field should not be valued is not a usage, so such a field keeps its table code
    /// though the validator may warn about it; and a table code is returned whether or not
    /// the validator checks it in this message.
    ///
    /// The path's segment occurrence is used (`OBR[2]-24`); its repetition, component and
    /// subcomponent are ignored. `nil` when the path names no field, a segment wildcard, or a
    /// segment the message does not hold, and where the table read gives `nil` and no
    /// statement applies.
    public func fieldUsage(at path: Path, in message: Message) -> LocaleFieldUsage? {
        guard !path.isSegmentOnly, let index = message.indexOfSegment(at: path) else { return nil }
        let segment = message.segments[index]
        // The Validator reads the first override of a field, so this does too.
        if let profile = Profile.load(for: self),
           let override = profile.fieldOverrides.first(where: { $0.segmentID == path.segmentID && $0.fieldIndex == path.field }),
           let usage = override.profileUsage,
           // An override that enforces the table's own code, with no source of its own, reads as the table (#65).
           override.usageSource != nil || fieldUsage(segment: path.segmentID, field: path.field)?.usage != usage {
            let validator = Validator(locale: self)
            // The validator's own reading of groups (P8b-17), so the read and the validator agree (#65).
            let declared = message.declaring(message.version.grammarVersion)
            let scoped = declared.scoped(validator.groupScoping(for: declared))
            let gate = override.condition ?? ""
            let applies = gate.isEmpty || validator.conditionTriggers(
                gate, in: segment, segmentIndex: index, message: scoped, currentSegmentID: path.segmentID)
            if applies {
                return LocaleFieldUsage(statedBy: override, usage: usage, locale: self) {
                    validator.conditionTriggers($0, in: segment, segmentIndex: index, message: scoped,
                                                currentSegmentID: path.segmentID)
                }
            }
        }
        return fieldUsage(segment: path.segmentID, field: path.field)
    }
}
