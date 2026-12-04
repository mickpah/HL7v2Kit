// ValidationIssue.swift
// One issue emitted by `Validator.validate(_:)`. Issues collect into a
// `ValidationReport`; validation is non-fatal (it returns a report, never
// throws — per ADR-002).

import Foundation

/// Severity of a single validation issue.
public enum IssueSeverity: Sendable, Equatable, Hashable {
    /// Informational — observed but not a grammar violation
    /// (e.g. Z-segment presence under `.warnPresence`).
    case info
    /// Worth flagging but message is still usable
    /// (e.g. deprecated field populated).
    case warning
    /// Grammar violation that makes the message non-conformant
    /// (e.g. required field missing).
    case error
}

/// Where in a message an issue occurred.
public struct IssueLocation: Sendable, Equatable, Hashable {
    /// The segment identifier: three characters in a conformant message;
    /// ``IssueCode/segmentIDMalformed`` reports one that is not.
    public let segmentID: String
    /// 1-based segment occurrence (1 for the first MSH, etc.). Helps
    /// distinguish e.g. `OBX[1]` from `OBX[2]`.
    public let segmentIndex: Int
    /// 1-based v2 field index, or nil for a segment-level issue.
    public let fieldIndex: Int?
    /// 1-based repetition of the field, set when the issue concerns one repetition (a value
    /// outside its table, a missing component, a length or format fault) and nil when it
    /// concerns the field as a whole (a required field that is absent, too many repetitions).
    public let repetitionIndex: Int?
    /// 1-based component index within a composite-typed field, or nil for
    /// a field-level issue. Set by ``IssueCode/requiredComponentMissing``
    /// when a composite is populated but a required sub-component is
    /// missing — e.g. PID-3 (CX) populated with no CX-1 ID number
    /// in its first repetition renders as `"PID[1]-3~1.1"`. v0.2-V2.
    public let componentIndex: Int?
    /// 1-based subcomponent index within a component that is itself a
    /// composite, or nil. Set by ``IssueCode/valueNotInTable(table:)`` when
    /// the offending value is one level further down — `PID[1]-3~1.4.3` is the
    /// universal ID type (`HD.3`) of the assigning authority in `CX.4`. M11.
    public let subcomponentIndex: Int?

    public init(
        segmentID: String,
        segmentIndex: Int,
        fieldIndex: Int? = nil,
        componentIndex: Int? = nil,
        subcomponentIndex: Int? = nil
    ) {
        self.segmentID = segmentID
        self.segmentIndex = segmentIndex
        self.fieldIndex = fieldIndex
        self.repetitionIndex = nil
        self.componentIndex = componentIndex
        self.subcomponentIndex = subcomponentIndex
    }

    /// A location that names the repetition of the field. `repetitionIndex` has no default: a
    /// call that passes it is a call to this initialiser, and one that does not is a call to
    /// the other.
    public init(
        segmentID: String,
        segmentIndex: Int,
        fieldIndex: Int?,
        repetitionIndex: Int?,
        componentIndex: Int? = nil,
        subcomponentIndex: Int? = nil
    ) {
        self.segmentID = segmentID
        self.segmentIndex = segmentIndex
        self.fieldIndex = fieldIndex
        self.repetitionIndex = repetitionIndex
        self.componentIndex = componentIndex
        self.subcomponentIndex = subcomponentIndex
    }

    /// This location, naming repetition `index` (1-based) of its field.
    func repetition(_ index: Int) -> IssueLocation {
        IssueLocation(segmentID: segmentID, segmentIndex: segmentIndex, fieldIndex: fieldIndex,
                      repetitionIndex: index, componentIndex: componentIndex,
                      subcomponentIndex: subcomponentIndex)
    }

    /// Human-readable v2 path in the package's path form (e.g. `"PID[1]-3"`, `"PID[1]-3~2.1"`,
    /// `"ZAU[1]"`); `~N` names the repetition when the issue concerns one.
    public var pathDescription: String {
        var s = "\(segmentID)[\(segmentIndex)]"
        if let fieldIndex { s += "-\(fieldIndex)" }
        if fieldIndex != nil, let repetitionIndex { s += "~\(repetitionIndex)" }
        if let componentIndex { s += ".\(componentIndex)" }
        if componentIndex != nil, let subcomponentIndex { s += ".\(subcomponentIndex)" }
        return s
    }
}

/// Categorical reason for an issue.
///
/// - Note: **Open** enum per ADR-014 — may gain cases in a minor release as
///   new validation checks are added (e.g. `.segmentCardinalityBelowMinimum`,
///   v0.11); switch with `@unknown default`.
public enum IssueCode: Sendable, Equatable, Hashable {
    /// A required field (optionality `R`) is missing or empty.
    case requiredFieldMissing
    /// A conditional field's condition is satisfied but the field is missing.
    /// (Reserved — v0.1.0 doesn't evaluate conditions.)
    case conditionalFieldMissing
    /// A composite field is populated but a required component within it
    /// is empty (e.g. PID-3 CX populated with no CX-1 ID number). Required means
    /// printed `R` in the component table of the message's own HL7 version.
    /// Set on issues emitted by the component-grammar check. v0.2-V2.
    case requiredComponentMissing
    /// A deprecated (`B`), unsupported (`X`) or withdrawn (`W`) field was populated.
    /// A populated `B`, `X` or `W` component or subcomponent is ``componentNotSupported(optionality:)``.
    case fieldNotSupported
    /// A field exceeded its declared cardinality: a `1` field carries more
    /// than one repetition (`.error`), or a bounded field
    /// (``FieldGrammar/maxRepetitions``) carries more than its printed bound
    /// (`.warning`).
    case cardinalityExceeded
    /// A Z-segment with no grammar in ``ValidationOptions/zSegmentGrammars`` is present
    /// and the validator's Z-segment policy is `.warnPresence` or `.reject`.
    case zSegmentPresent
    /// A localisation profile constraint was violated. The associated
    /// `localeRule` identifies the specific profile rule (e.g.
    /// `"HL7au:00044.2.3 (r2) — …"`, the rule's `specCitation`) so consumers can attribute the
    /// failure to the loaded locale. Scaffolded in v0.4-S5-A; fired
    /// once profile overrides ship in S5-B and later. See ADR-007.
    case profileConstraintViolation(localeRule: String)
    /// A segment occurrence beyond a maximum that a localisation profile's
    /// message structure narrows below the base structure's: the base accepts
    /// it, the profile prints fewer. Under `.auLocalisation`, a second IN1, PV1
    /// or PV2 on a v2.4 REF^I12 (ADRM-2021 section 7.2.1, pp 324 to 325, prints
    /// `[IN1]` and one PV1 and `[PV2]`, where the base v2.4 structure repeats
    /// the insurance group and prints the visit group twice). `localeRule`
    /// names the conformance point (`"HL7au:00060.1"`); the message names the
    /// profile print and the maximum. Always `.info`, one per occurrence,
    /// raised when ``ValidationOptions/messageStructureSeverity`` is set: the
    /// conformance point is about required segments, and a ruling set the
    /// narrowed maxima reported at information (2026-10-06; ADR-019 decision 7
    /// as amended in S6). Additive case; the enum is open per ADR-014.
    case profileMaximumExceeded(localeRule: String)
    /// A component the spec prints as conditional is empty while the condition
    /// its prose states holds (v2.5.1 RPT.6 "required if RPT-5 is populated").
    /// Located at the component; severity follows
    /// ``ValidationOptions/requiredComponentSeverity``. M26.
    case conditionalComponentMissing
    /// A component whose ``ComponentGrammar/conformanceCondition`` holds is
    /// empty. Reported only when
    /// ``ValidationOptions/conformanceConditionSeverity`` is set. M27.
    case conformanceConditionMissing
    /// A group-scope cardinality rule matched fewer segments than its
    /// declared minimum. `segmentID` is the ID being counted (e.g.
    /// `"OBX"` for HL7au:000008 which requires ≥1 AUSPDI display OBX
    /// per OBR/OBX group); `minCount` is the rule's declared minimum;
    /// `actual` is the count observed in the group; `groupScope` is
    /// the scope identifier (`"obrObxGroup"`, etc.). Additive case
    /// introduced in v0.11-S3 (ADR-010 Extension 2). Non-`@frozen`
    /// enum, so this is a minor bump.
    case segmentCardinalityBelowMinimum(segmentID: String, minCount: Int, actual: Int, groupScope: String)
    /// A group-scope cardinality rule matched more segments than its
    /// declared maximum. A `maxCount` of 0 expresses a prohibition —
    /// HL7au:000023 forbids NTE outright, HL7au:000021 forbids an OBX
    /// whose OBX-2 is `TX`. Additive case introduced in M6-A-3; the
    /// enum is open per ADR-014, so this is a minor bump.
    case segmentCardinalityAboveMaximum(segmentID: String, maxCount: Int, actual: Int, groupScope: String)
    /// A field is populated while its `prohibitedWhen` predicate holds
    /// — the inverse of `conditionalFieldMissing`. The spec pattern is
    /// "may only be valued if X is valued" (e.g. v2.8.2 PRT-6/PRT-7),
    /// which is a PROHIBITION, not a requirement: encoding it as a
    /// required-when condition would wrongly demand the field whenever
    /// its subject is present. Additive case introduced in M8-D; the
    /// enum is open per ADR-014, so this is a minor bump.
    case conditionalFieldProhibited
    /// Two field positions that the base spec declares to be the SAME
    /// data element (they share an HL7 ITEM number — e.g. ORC-2 and
    /// OBR-2 are both item 00216, Placer Order Number) carry different
    /// values in the same ORC/OBR group. v2.4 §4.5.1.2: "If both
    /// fields ... are valued, they must contain the same value";
    /// v2.8.2 §4.5.3.2: "This field is identical to ORC-2-Placer Order
    /// Number." Fires only when BOTH sides are populated. Additive
    /// case introduced in M8-B1; the enum is open per ADR-014, so this
    /// is a minor bump.
    case pairedFieldMismatch(item: String)
    /// A field the spec ties to another segment's field carries values that field does not:
    /// ROL-4 Role Person against STF-2 Staff Identifier List and STF-3 Staff Name ("If this
    /// field is populated, then it must be populated with the same values as the correlated
    /// field", v2.6 to v2.8.2 CH15 sec 15.4.7.4). Every component the repetition values, through
    /// a cited component mapping, must equal one repetition of the correlated field; reported
    /// at the field at ``ValidationOptions/correlationSeverity`` (a warning by default).
    /// Additive case (3.23.0).
    case correlatedValueMismatch

    /// A field holds a character the message's character set cannot encode, so
    /// ``Message/serialize()`` would write the whole message as UTF-8 and its bytes would
    /// contradict MSH-18, "the character set for the entire message" (v2.5.1 section
    /// 2.15.9.18). Both parse paths refuse such text, so only a message built in code draws it.
    /// `declared` is the character set's ``CharacterEncoding/wireValue``. Reported once per
    /// field, as an error in every preset; no value is quoted. Additive case (3.29.0).
    case characterNotEncodable(declared: String)

    /// An `ID`-typed field carries a value that is not in the HL7-defined
    /// table its spec `TBL#` column names, for the message's version; or a
    /// `CWE` field bound to Table 0953 does, in a tuple that claims `HL70953`
    /// or a first tuple naming no system.
    /// Fires only for closed tables (``HL7Table/isClosed``): `IS` fields,
    /// user-defined tables, tables the spec opens to local codes, and
    /// tables with no rows are never enforced (req #4). The
    /// payload is the four-digit table number. Additive case introduced
    /// in M6-O6; the enum is open per ADR-014, so this is a minor bump.
    case valueNotInTable(table: String)

    /// A segment whose ID does not begin with `Z` has no entry in the
    /// grammar of the version being applied, so none of its fields was
    /// validated. Raised as a warning under every `zSegmentPolicy`: the
    /// Z-segment policy governs site-defined `Z` segments only (ADR-003,
    /// ADR-018). Additive case; the enum is open per ADR-014.
    case segmentNotInVersionGrammar

    /// A segment the version's print lists in Appendix A as withdrawn (or,
    /// on v2.8.2, deprecated) with no definition, which a structure of that
    /// version still names (v2.7.1 and v2.8.2: QRD, QRF, URD and URS, last
    /// defined in v2.6). The version prints no field definitions, so none of
    /// its fields was validated; CH02 2.8.4 leaves the use of a removed
    /// constituent to site agreement, so it is information. Raised in place
    /// of ``segmentNotInVersionGrammar``; where the segment may stand is the
    /// message structure check's job (ADR-019 S2-1 amendment). Additive
    /// case; the enum is open per ADR-014.
    case segmentWithdrawnInVersion

    /// The message declares `declared` in MSH-12, which HL7v2Kit validates
    /// against the grammar of `validatedAs` (``Version/grammarVersion``).
    /// Info severity: the differences between the two releases are not
    /// verified, so a finding may reflect `validatedAs` only (ADR-018).
    /// Additive case; the enum is open per ADR-014.
    case versionGrammarSubstituted(declared: Version, validatedAs: Version)

    /// MSH-12 is populated but no ``Version`` case resolves from its version
    /// ID (VID.1): an unmodelled version, or a VID.1 that is empty,
    /// whitespace only or subdivided. The message was validated against a
    /// fallback grammar (v2.5.1, or the caller's
    /// `ParserOptions.versionOverride`), named in the message. Warning
    /// severity: the findings may not reflect the declared release. The
    /// payload is VID.1 as rendered, trimmed, with subcomponents joined by
    /// the message's subcomponent separator; it is empty when VID.1 is
    /// empty; ``Message/msh12Reading`` gives the same reading without
    /// validating, and `Message.wireText(at:)` gives MSH-12 as written.
    /// An empty MSH-12 is not reported here: MSH-12 is required, so
    /// the required-field check reports it. Excluded versions are listed in the
    /// permanent-limitations register, section F (ADR-018). Additive case;
    /// the enum is open per ADR-014.
    case versionNotRecognised(wireValue: String)

    /// A populated field repetition's length falls outside the LEN that its
    /// version's attribute table prints. `length` is the printed cell (`"20"`,
    /// `"1..4"`); `actual` is the measured length of that repetition, with
    /// component and subcomponent separators counted (none before trailing
    /// empty parts, which are not present: `F^` is 1) and the repetition
    /// separator not. An escape sequence counts the characters between its
    /// escape delimiters (`\F\` is 1, `\.br\` is 3; v2.8.2 section 2.7). Pre-v2.7 maximum lengths follow
    /// ``ValidationOptions/fieldLengthSeverity``; v2.7+ normative lengths on
    /// primitive fields follow ``ValidationOptions/normativeLengthSeverity``.
    /// Additive case introduced in P6-6; the enum is open per ADR-014.
    case fieldLengthOutOfRange(length: String, actual: Int)

    /// A populated primitive component of a composite field, or primitive
    /// subcomponent of a composite component, has a length outside the normative
    /// length its datatype's component table prints. `length` is the
    /// printed cell (`"1..6"`, `"3,7"`); `actual` is the measured length of that
    /// component or subcomponent in one repetition, counted as for
    /// ``fieldLengthOutOfRange(length:actual:)`` (an escape sequence counts the
    /// characters between its escape delimiters; the HL7 null `""` has no length).
    /// Located at the component or subcomponent; the repetition is named in the message.
    ///
    /// Only v2.7.1 and v2.8.2 print normative component lengths. "When a normative
    /// length is asserted, conformant messages must have a length that lies within
    /// the boundaries specified" (v2.7.1 CH02 section 2.5.5.0, p. 11; v2.8.2 section
    /// 2.5.5.0, p. 12, prints "SHALL"), and lengths "may also be specified on the
    /// components and/or fields where the data type is used" (v2.7.1 section
    /// 2.5.5.4, p. 12; v2.8.2 section 2.5.5.4, p. 13). Bare, `n=` and `n#` cells
    /// are conformance lengths (section 2.5.5.3) and are not checked. "If not
    /// specified, then the information specified on the data type itself, if
    /// present, applies where the data type is used" (section 2.5.5.4), so a
    /// primitive subcomponent of a composite component is checked against the
    /// component table of the component's own type (HD.3 `1..6` inside CX.4) and
    /// located at the subcomponent (S1-fix). Follows ``ValidationOptions/normativeLengthSeverity``. Additive case
    /// introduced in S1-1 (v3.15.0); the enum is open per ADR-014.
    case componentLengthOutOfRange(length: String, actual: Int)

    /// A component of a composite field is populated although its datatype's
    /// component table prints it `B` ("left in for backward compatibility with
    /// previous versions of HL7"), `X` ("not used with this trigger event") or `W`
    /// ("withdrawn"), the codes of the same legend. `optionality` is the printed
    /// code. Located at the component; the repetition is named in the message.
    /// Emitted at `.warning` while ``ValidationOptions/warnDeprecatedFields`` is
    /// true, as ``fieldNotSupported`` is for a field.
    ///
    /// The legend applies to components from v2.5: "For version 2.5 and higher, the
    /// optionality, table references, and lengths of data type components are
    /// supplied in component tables" (v2.5.1 CH02 section 2.5.3.4, p. 2-9; v2.6
    /// section 2.5.3.4, pp. 8-9; v2.7.1 section 2.5.3.5, p. 9; v2.8.2 section
    /// 2.5.3.5, pp. 9-10). A withdrawn constituent is used only "By site agreement"
    /// (section 2.8.4: v2.5.1 p. 2-23, v2.6 p. 21, v2.7.1 p. 24, v2.8.2 p. 26); a
    /// deprecated one is "retained for backward compatibility" and implementers
    /// "MAY agree to not support" it (section 2.8.3). v2.3 to v2.4 print no
    /// component optionality; no extracted component table prints `X` today, but the
    /// check reports it if one does (S1-5). Components inside
    /// a field already reported as ``fieldNotSupported`` are not reported again. A
    /// populated subcomponent of a composite component is read against the component
    /// table of the component's own type (v2.5.1 TS.2 `B` inside DR.1) and located at
    /// the subcomponent, unless the component itself is reported (S1-fix). Additive case introduced in S1-2 (v3.15.0);
    /// the enum is open per ADR-014.
    case componentNotSupported(optionality: String)

    /// A primitive-typed field repetition carries content after its value (any
    /// primitive since P6-14, ID and IS before), or a primitive component of a
    /// composite carries a subcomponent after its value: an unescaped component or
    /// subcomponent separator inside a primitive value. The primitives are each
    /// version's (see the Validation article); TS on v2.3 to v2.4 admits its
    /// degree-of-precision component, FT its line-marking component separators,
    /// and OBX-3.1 an observation ID suffix subcomponent. The component separator "separates
    /// adjacent components of data fields where allowed" (v2.5.1 and v2.8.2
    /// section 2.5.4), a sender escapes it in data as `\S\` (section 2.7.1), and
    /// a recipient ignores components "present but ... not expected" (section
    /// 2.6.2 a). So the primitive value is the first component, and that is what
    /// the code-table and length checks read. Located at the field, or at the
    /// component for a component's subcomponents; severity
    /// follows ``ValidationOptions/extraComponentsSeverity``. Additive case
    /// introduced in P6-13; the enum is open per ADR-014.
    case extraComponentsInPrimitiveField

    /// A composite-typed field repetition carries a populated component beyond
    /// the components its datatype's component table defines on the message's
    /// version, or a composite component of a composite carries a populated
    /// subcomponent beyond the components of its own datatype. The component
    /// separator "separates adjacent components of data fields where allowed"
    /// (v2.5.1 and v2.8.2 section 2.5.4), and a recipient ignores components and
    /// subcomponents "that are present but were not expected" (section 2.6.2 a).
    /// A warning by default, not an error: "New components may be added at the
    /// end of a data type" (v2.5.1 section 2.8.1; section 2.8.1 h from v2.6), and
    /// "Data types may be locally extended by adding new components at the end"
    /// (section 2.11.5 c from v2.5.1), so a value shaped by a later version or a
    /// local Z data type may carry them. v2.3 to v2.4 print only the version
    /// compatibility rule "new components may be added at the end of a field"
    /// (v2.3 and v2.3.1 section 2.10.2 c, v2.4 section 2.11.2 c). The message
    /// cites the rule of the version validated. Trailing empty components and escaped separators are
    /// never reported. Not checked: a datatype the version gives no component
    /// table (CM on v2.3 to v2.4, `varies` with no OBX-2), and the open-ended
    /// arrays NA (its tables end in an ellipsis) and MA (its prose: "channels
    /// within a sample are separated by component delimiters"; the v2.6 and
    /// v2.8.2 tables end in an ellipsis). Located at
    /// the field, or at the component for a component's subcomponents; severity
    /// follows ``ValidationOptions/extraComponentsSeverity``. Additive case
    /// introduced in P6-15; the enum is open per ADR-014.
    case extraComponentsInCompositeField

    /// A populated primitive value does not match the format its datatype
    /// section prints: NM, SI, DT, TM, DTM, and TS (v2.5.1 §2.A.21, 2.A.22,
    /// 2.A.47, 2.A.69, 2.A.75; v2.8.2 §2A; v2.3 to v2.4 section 2.8 / 2.9). On a
    /// composite, the components (and one level of subcomponents) whose grammar
    /// datatype has a rule are checked; a primitive field is read as its first
    /// value. `dataType` names the rule applied. Located at the field, or at the
    /// component and subcomponent checked. Severity follows
    /// ``ValidationOptions/valueFormatSeverity``. Additive case introduced in
    /// P6-7; the enum is open per ADR-014.
    case valueFormatInvalid(dataType: String)

    /// A segment the message's structure requires is absent: a required
    /// segment, or the head segment of a required group (`group` names the
    /// group; nil at the top level). Located at the segment it was expected
    /// before, or at the last segment when expected at the end. Severity
    /// follows ``ValidationOptions/messageStructureSeverity`` (`.warning` in
    /// ``ValidationOptions/default``, `.error` in ``ValidationOptions/strict``,
    /// off in ``ValidationOptions/lenient``).
    ///
    /// The payload names are not always the print's: v2.3 to v2.4 print no
    /// group names, so `group` there comes from the HL7 v2.xml schema bundles
    /// or a cited override, or is synthesised; and v2.3 prints no structure
    /// IDs, so `structure` there is synthesised as `CODE_EVT` from the section
    /// title (ADR-019). ADR-019; additive case introduced in P8-5 per ADR-014.
    case messageStructureSegmentMissing(structure: String, segmentID: String, group: String?)
    /// A segment has no place in the message's structure at that point: out
    /// of order, an extra repetition of a non-repeating segment or group, or
    /// a non-Z segment the structure does not contain. Z-segments, ADD
    /// continuations and segments the version grammar does not define are
    /// never reported here. Located at the segment. ADR-019; additive case
    /// introduced in P8-5.
    case messageStructureSegmentUnexpected(structure: String, segmentID: String)
    /// MSH-9.3 names a structure whose caption lines do not print
    /// MSH-9.1^9.2 (`trigger`, as `CODE^EVENT`), or, on a version whose
    /// structures are all modelled, names no structure of that version
    /// (ADR-019 lookup rule 1). The mismatch is reported alone: the body is
    /// not matched against any structure. Located at MSH-9.3. Never raised for
    /// a locally defined trigger (a Z message type or trigger event the version
    /// prints under no structure): it may declare any printed structure, which is
    /// matched, or registered and reported as not modelled (P8b-10). Never
    /// raised for a structure ID the version's print gives for the trigger,
    /// in a caption, a Table 0354 listing or a query profile row: such an ID
    /// is matched, or registered and reported as not modelled (P8b-final).
    /// ADR-019; additive case introduced in P8-5.
    case messageStructureMismatch(declared: String, trigger: String)
    /// No abstract message syntax was applied to this message, so segment
    /// order and groups were not checked: the structure (`structure`, the
    /// MSH-9.3 value or `CODE^EVENT`) is not modelled for the version (an
    /// MSH-9.3 ID outside the modelled structures included, until the
    /// version is complete), a `CODE^EVENT` with no MSH-9.3 is printed under
    /// two modelled structures (ambiguous), the
    /// version is not resolved from MSH-12, or the message is a fragment
    /// (MSH-14 populated, a trailing DSC with DSC-1 populated, or a trailing
    /// DSC the structure does not define); an empty MSH-9 gives an empty
    /// `structure`. A structure that fails the determinism lint is matched
    /// exactly and no longer raises this issue (P8b-12). Always
    /// `.info`; emitted only
    /// when ``ValidationOptions/messageStructureSeverity`` is set. Located at
    /// MSH-9. ADR-019; additive case introduced in P8-5.
    case messageStructureNotModelled(structure: String)

    /// The conditions of `fields` (`SEG-n`, for example `ORC-2`) were not
    /// evaluated on this message, so a missing order number in those fields
    /// is not reported. Their predicates read the ORC and OBR of one order
    /// group. They are scoped by the matched structure's group spans
    /// (the P8b-17 scope rule, ADR-019 amendment "group spans scope the
    /// group-dependent predicates"); under its fallback rule R4 an OUL (v2.5.1), or an OUL, OPU or OPL (v2.6,
    /// v2.7.1, v2.8.2), whose structure match yields no spans keeps the
    /// former message-code gate (as does an empty MSH-9.1), because several
    /// of these structures (OUL_R22 to OUL_R24, OPL_O37) print OBR before
    /// ORC inside one group and the ORC-anchored fallback would read the
    /// next group's OBR. `fields` lists the gated fields of the segments
    /// the message carries, sorted by segment name then field number:
    /// OBR-2, OBR-3, ORC-2 and ORC-3, with OBR-29 and ORC-8 added on v2.5.1
    /// and v2.6.
    /// The message text names the structure finding that withheld the
    /// spans. Always `.info`; raised once per message, at the first
    /// gated field of the first ORC or OBR, whatever
    /// ``ValidationOptions/messageStructureSeverity`` is. Decision 9
    /// (2026-10-06); additive case introduced in S1-4.
    case conditionNotEvaluated(fields: [String])

    /// A batch envelope count is not the count it names: BTS-1 Batch Message Count against
    /// the messages in its batch, or FTS-1 File Batch Count against the batches in the file
    /// (a batch without BHS included). `declared` is the field as written; a value that is not
    /// a non-negative decimal integer cannot be the count and is reported too. An absent or
    /// empty count is not checked. Reported by ``BatchValidator`` at BTS-1 (the batch number)
    /// or FTS-1, at ``ValidationOptions/batchEnvelopeSeverity``. Additive case (batch
    /// envelopes task 3).
    case batchCountMismatch(declared: String, actual: Int)

    /// A batch envelope segment breaks the file grammar `[FHS] { [BHS] { [MSH ...] } [BTS] } [FTS]`
    /// (an FHS that is not the first segment, an FTS after the first, a segment after the
    /// FTS), or an FHS or BHS declares delimiters that cannot be read. The segment is kept, and
    /// the message says which. Reported by ``BatchValidator`` at
    /// ``ValidationOptions/batchEnvelopeSeverity``. Additive case (batch envelopes task 3).
    case batchEnvelopeMalformed(segmentID: String)

    /// A segment ID that is not three characters: "Each segment is identified by a unique
    /// three-character code known as the Segment ID" (v2.5.1 section 2.5.2). The parser keeps a
    /// line's ID up to its first field separator (with a letter or digit as the separator, the
    /// first three characters when the fourth is the separator), so `ZABC|1` has ID `ZABC`,
    /// `A|B|c` has ID `A` and a later `MSHX|1|2` has ID `MSHX`; a message built in code can hold
    /// any ID. Reported as an error at the segment in every preset; the segment's fields are not
    /// checked and it draws no Z-segment, grammar or withdrawn-segment notice; the
    /// message-structure check still sees it. Additive case (3.30.0).
    case segmentIDMalformed

    /// A run between two escape characters that the message's version does not define, or an
    /// escape character with no closing one: "An escape sequence consists of the escape
    /// character followed by an escape code ID of one character, zero (0) or more data
    /// characters, and another occurrence of the escape character" (v2.5.1 section 2.7.1).
    /// Defined are `\F\`, `\S\`, `\T\`, `\R\`, `\E\`, `\H\` and `\N\`; `\X` and one or more
    /// pairs of hex digits (2.7.5); `\Z` and one or more characters (2.7.7); `\C` and two hex
    /// pairs, `\M` and two or three (2.7.2); the formatting commands of 2.7.6; and `\P\` from
    /// v2.7.1 (v2.7.1 section 2.5.5.2; v2.8.2 sections 2.7.1 and 2.7.2). Read from each value's
    /// wire text, in every segment of a message but fields 1 and 2 of MSH, BHS and FHS (a batch
    /// envelope is not read); reported once per value at
    /// ``ValidationOptions/escapeSequenceSeverity`` (a warning by default). Where a sequence sits
    /// by data type is not checked. Additive case (3.31.0).
    case escapeSequenceUndefined

    /// The message's bytes broke HL7's character-set switching rules where it lies (MSH-20, Table 0356; v2.5.1
    /// section 2.7.2), and a lenient parse read past it as ``CharacterSetFault`` says. An error in every preset; under
    /// ``ParserOptions/strict`` the parser refuses the message instead. Additive case (3.47.0, #73).
    case characterSetFault(CharacterSetFault)
}

/// One observation from validation. Always non-fatal: collected into a
/// `ValidationReport`, never thrown.
public struct ValidationIssue: Sendable, Equatable, Hashable {
    public let severity: IssueSeverity
    public let code: IssueCode
    public let location: IssueLocation
    public let message: String
    /// Where the finding's rule is printed, as data (#87). Every issue ``Validator`` and ``BatchValidator``
    /// report has one; it is `nil` only for an issue a caller builds with
    /// ``init(severity:code:location:message:)``.
    public let citation: IssueCitation?

    public init(
        severity: IssueSeverity,
        code: IssueCode,
        location: IssueLocation,
        message: String
    ) {
        self.init(severity: severity, code: code, location: location, message: message, citation: nil)
    }

    /// An issue with the citation of the rule it reports (#87).
    public init(
        severity: IssueSeverity,
        code: IssueCode,
        location: IssueLocation,
        message: String,
        citation: IssueCitation?
    ) {
        self.severity = severity
        self.code = code
        self.location = location
        self.message = message
        self.citation = citation
    }
}
