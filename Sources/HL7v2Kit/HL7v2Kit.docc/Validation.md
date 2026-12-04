# Validation

What the validator checks, what it does not, and the options that govern each check.

## Overview

``Validator`` checks a parsed ``Message`` and returns a ``ValidationReport``. `validate(_:)` never throws: parsing is fatal (a structural failure throws ``ParseError``), validation is not (every finding is collected).

```swift
let message = try Parser().parse(bytes)
let report = Validator().validate(message)

if !report.isValid {
    for error in report.errors {
        print("\(error.location.pathDescription): \(error.message)")
    }
}
```

``ValidationReport/isValid`` is `true` when no issue has `.error` severity; warnings and information do not make a report invalid.

To answer "will this catch X?", find X under <doc:#What-the-validator-checks>. Each line names the ``IssueCode`` raised and the ``ValidationOptions`` property that governs it. If X is not there, it is under <doc:#What-the-validator-does-not-check>, with the reason and the section of the permanent-limitations register that records it. The two lists are meant to cover everything between them; a check that is in neither is a documentation defect worth reporting.

## What the validator checks

Every check reads the grammar of the message's own version: v2.3, v2.3.1, v2.4, v2.5.1, v2.6, v2.7.1, v2.8.2, v2.9 or v2.9.1, from MSH-12 (`2.7` and `2.8` through ``Version/grammarVersion`` as v2.7.1 and v2.8.2).

### Version and segments

- **Version substituted.** MSH-12 `2.7` or `2.8` is validated as v2.7.1 or v2.8.2: ``IssueCode/versionGrammarSubstituted(declared:validatedAs:)``, information, at MSH-12. Always on.
- **Version not recognised.** A populated MSH-12 naming no modelled version (2.1, 2.2, 2.5, 2.8.1, or an unreadable VID.1) is validated against the v2.5.1 grammar: ``IssueCode/versionNotRecognised(wireValue:)``, warning. Always on. ``Message/msh12Reading`` gives the same reading of MSH-12 as soon as the message is parsed, before any validation, and ``Message/wireText(at:)`` gives MSH-12 as written.
- **Segment ID.** A segment ID that is not three characters (v2.5.1 section 2.5.2), as the parser keeps it (up to the first field separator, so `A|B|c` has ID `A` and a later `MSHX|1|2` has ID `MSHX`; with a letter or digit as the separator, the first three characters when the fourth is the separator) or a message built in code holds it: ``IssueCode/segmentIDMalformed``, error, its fields unchecked and no Z-segment, grammar or withdrawn-segment notice (the message-structure check still sees it). Always on.
- **Segment not in the version's grammar.** A segment ID that does not begin with `Z` and that the version does not define: ``IssueCode/segmentNotInVersionGrammar``, warning, its fields unchecked. Always on, whatever the Z-segment policy.
- **Withdrawn segment.** QRD, QRF, URD and URS on v2.7.1, v2.8.2, v2.9 and v2.9.1 (Appendix A lists them as withdrawn, deprecated or, QRD and QRF on v2.9 and v2.9.1, added by default; a version's structures may still name them): ``IssueCode/segmentWithdrawnInVersion``, information, fields unchecked. Always on.
- **Z-segments.** ``ValidationOptions/zSegmentPolicy``: ``ZSegmentPolicy/ignore`` reports nothing, ``ZSegmentPolicy/warnPresence`` one ``IssueCode/zSegmentPresent`` at information per occurrence, ``ZSegmentPolicy/reject`` the same at error. A Z-segment with no grammar in ``ValidationOptions/zSegmentGrammars`` has its fields unchecked. One with a grammar is checked against it like any segment, and the policy does not apply to it. Its LEN cells are read as the grammar's own declared version prints LEN (through v2.6 a number is a maximum; from v2.7.1 a range or list), its data types, components and tables in the message's version. A populated withdrawn (`W`) field of such a grammar is reported as marked withdrawn by its caller-supplied grammar, not by the standard. A condition atom of the grammar that does not parse never fires; ``SegmentGrammar/conditionIssues()`` lists them, so run it when you build the grammar.

  ```swift
  let zau = SegmentGrammar(segmentID: "ZAU", version: "2.5.1", fields: [
      FieldGrammar(index: 2, name: "Account Code", dataType: "ST",
                   optionality: .required, repeatability: .single, length: "10"),
  ])
  var options = ValidationOptions.default
  options.zSegmentGrammars = [ZSegmentGrammar(zau, sendingApplications: ["LAB"])]
  ```
- **Message structure.** Segment order, groups, required segments and repetition against the structure the version prints for the trigger event (1,582 modelled, 331 registered as not modelled with their reason). ``ValidationOptions/messageStructureSeverity`` governs ``IssueCode/messageStructureSegmentMissing(structure:segmentID:group:)``, ``IssueCode/messageStructureSegmentUnexpected(structure:segmentID:)`` and ``IssueCode/messageStructureMismatch(declared:trigger:)`` (an MSH-9.3 naming a structure the trigger is not printed under). When no structure is applied, one ``IssueCode/messageStructureNotModelled(structure:)`` at information says why. Details under <doc:#Message-structures>.
- **Conditions withheld.** Where the order-number conditions of an OUL, OPU or OPL cannot be scoped to one order group, they are not evaluated, and one ``IssueCode/conditionNotEvaluated(fields:)`` at information names them. Always on.

### Fields

- **Required.** An `R` field absent or empty: ``IssueCode/requiredFieldMissing``, error. ``ValidationOptions/checkRequiredFields``.
- **The null and the delete segment.** On a data segment, a field holding `""` first and nothing after it (`""`, `""^`) is the HL7 null: it draws no component finding, the prohibitions that exempt the null (OBX-2 on v2.3.1 to v2.8.2 and OBX-5 on v2.3.1 to v2.9.1, when OBX-11 is `O`; under the AU locale, the ADRM's "not used" rules and HL7au:00060.4) skip it, and other conditions read it as populated. A message-control segment (MSH, MSA, ERR, QAK, QPD and the like) has no null, so `""` there is a value. A delete segment draws no field-level finding: from v2.6, `""` in the first field and every other field empty or `""`; on v2.3 to v2.5.1, `""` in every field the segment defines. Always on.
- **Conditional, required when.** A `C` field whose ``FieldGrammar/condition`` holds and which is empty: ``IssueCode/conditionalFieldMissing``, error. A `C` field with no condition is read as `O`. Conditions are evaluated three-state (true, false, unknown); only a definite true fires, so an unresolvable referent never makes a message non-conformant. ``ValidationOptions/checkConditionalFields``. See <doc:#Conditional-field-DSL>.
- **Conditional, prohibited when.** A field populated while its prohibition holds ("may only be valued if ..."): ``IssueCode/conditionalFieldProhibited``, at the severity the rule carries (warning for "should" text). On v2.8.2, OBR-32 and OBR-35 are prohibited, as a warning, when the corresponding TXA-22 or TXA-11 is valued. ``ValidationOptions/checkConditionalFields``.
- **Paired fields.** ORC-2 and OBR-2, ORC-3 and OBR-3, ORC-12 and OBR-16 (v2.3 to v2.8.2; OBR-16 is withdrawn as of v2.9), ORC-8 and OBR-29 (v2.3 to v2.6) or OBR-54 (v2.7.1 to v2.9.1), the same data element printed twice, both populated in one order group with different values: ``IssueCode/pairedFieldMismatch(item:)``, error. Always on.
- **Correlated fields.** ROL-4 against STF-2 and STF-3 (v2.6 to v2.8.2): every component ROL-4 values must equal one repetition of the correlated field, through a mapping read from the Chapter 2A component names (the identifier components to STF-2, the name components to STF-3). The peer STF is the one group scoping finds; with no STF, or an empty STF field, nothing is compared: ``IssueCode/correlatedValueMismatch`` at ``ValidationOptions/correlationSeverity``, a warning by default. Names the repetition.
- **Cardinality.** A single-repeat field with more than one repetition: ``IssueCode/cardinalityExceeded``, error. A repeating field beyond its printed bound: the same code at ``ValidationOptions/repetitionBoundSeverity`` (warning). Both under ``ValidationOptions/checkCardinality``.
- **Length.** Measured per repetition, separators between components counted, an escape sequence counted by the characters between its delimiters as written (a non-canonical `\X41\` counts 3), the HL7 null `""` not counted. Before v2.7 the printed maximum is site-negotiable and follows ``ValidationOptions/fieldLengthSeverity``; from v2.7 a normative length on a primitive-typed field follows ``ValidationOptions/normativeLengthSeverity``. Both report ``IssueCode/fieldLengthOutOfRange(length:actual:)``, warning by default. Where a pre-v2.7 print is shorter than values its own spec defines as valid (v2.4 MSH-9, OBX-2 on v2.3 to v2.5.1, and others), the schema carries the corrected length. Names the repetition.
- **Value format.** Populated NM, SI, DT, TM, DTM and TS values against the format their datatype section prints (an NM is a sign, digits and a decimal point; DT is `YYYY[MM[DD]]` naming a real date; TS and DTM are `YYYY[MM[DD[HH[MM[SS[.S...]]]]]][+/-ZZZZ]`; OBX-5 is read as its OBX-2 type): ``IssueCode/valueFormatInvalid(dataType:)`` at ``ValidationOptions/valueFormatSeverity`` (warning). Names the repetition.
- **Code tables.** A populated `ID` field bound to a closed HL7 table (HL7-defined, no local extensions permitted, with rows; ``HL7Table/isClosed``) must carry one of that version's codes: ``IssueCode/valueNotInTable(table:)``, error. Names the repetition. `IS` fields, user-defined tables, open tables (Table 0203 among them), fields whose own prose opens the table (``FieldGrammar/tableOpen``), and empty or `""` values are never checked. A printed pattern row such as Table 0203 `NNxxx` is matched as a shape (``HL7Table/CodePattern``). A multi-component repetition is checked on its first component. ``ValidationOptions/checkCodeTables``, widened by ``ValidationOptions/localTableExtensions`` (below). Look tables up with ``HL7TableRegistry``. On v2.9 and v2.9.1 Table 0953, which prints no rows, is checked on MSH-27, ARV-8, BHS-16 and FHS-16, CWE fields, for a tuple naming `HL70953` (on v2.9.1 also by the table's OID) or a first tuple naming no coding system, against the 140 codes of the value set the print names. On v2.9 and v2.9.1 a comparison ignores a value's trailing blanks (ST: they "SHOULD be ignored on string compare operations"), in code tables, condition values, paired fields and the message type; a length still counts them.
- **Deprecated, unsupported or withdrawn.** A populated `B`, `X` or `W` field: ``IssueCode/fieldNotSupported``, warning. ``ValidationOptions/warnDeprecatedFields``.
- **Extra content in a primitive field.** An unescaped `^` or `&` after a primitive value: ``IssueCode/extraComponentsInPrimitiveField`` at ``ValidationOptions/extraComponentsSeverity`` (warning). Shapes the spec allows stay silent: the TS degree-of-precision component on v2.3 to v2.4, FT line markers, one OBX-3 suffix, the QIP.2 value list, and escaped `\S\` or `\T\`. While this check is at least as severe as the applicable length severity, the length of a primitive is measured on its value, so the extra content is reported once. Names the repetition.

### Components and subcomponents

Every check below, and the length, format and extra-content checks above, reads a field as the
datatype it carries. A field the standard prints as varying carries the type its governing field
names: OBX-5 the type OBX-2 names, and each repetition of MFE-4 and MFA-5 the type the same
repetition of MFE-5 and MFA-6 names. A code counts when the version defines that datatype (its
Table 0440, or Table 0125 on v2.3 and v2.3.1). ``DataTypeGrammarTable/effectiveDataType(in:field:repetition:version:)``
gives the same reading, so a viewer and the validator agree.

- **Required components.** A populated composite missing a component its version's component table prints `R` (`PID[1]-3~1.1` for a CX with no ID; `MSH-9.3` from v2.5): ``IssueCode/requiredComponentMissing`` at ``ValidationOptions/requiredComponentSeverity`` (error; `.warning` keeps the finding and the report valid). Names the repetition. v2.3 to v2.4 print no component optionality, so nothing is required there. ``ValidationOptions/checkComponentGrammar``.
- **Conditional components.** A `C` component whose prose states a sibling-presence or repetition condition (RPT.6 when RPT.5 is populated, CSU.2 when CSU.3 is empty, XAD.7 when the field repeats, from v2.7.1): ``IssueCode/conditionalComponentMissing``, at the required-component severity. Names the repetition. ``ValidationOptions/checkComponentGrammar``. TXA-22's authentication person and time stamp go together on every repetition: a person without a time stamp is reported at TXA-22.15, a time stamp without a person at TXA-22 (v2.3 to v2.9.1, each version in its own wording).
- **The "as of v2.7" conditions.** A coding system whenever a code is valued, an assigning authority whenever an identifier is, and kin (``ComponentGrammar/conformanceCondition``): ``IssueCode/conformanceConditionMissing``, only when ``ValidationOptions/conformanceConditionSeverity`` is set. Names the repetition. Off by default because the specification's own v2.7+ examples violate it in 62 to 100 percent of values; nobody expects the Spanish Inquisition, and nobody expects the standard's examples to fail the standard. The opt-in tier also carries the coding-system version ID (v2.5.1 to v2.9.1): CNE, CWE, CF and CSU .7 and kin must be valued when the coding system is not an HL7 table (`HL7nnnn`) or, where the print says so, names a user-defined one.
- **HD either-or.** An HD needs a namespace ID, or a universal ID with its type, and the universal ID and its type go together (`LAB1^1.2.3` is an error; `LAB1`, `^1.2.3^ISO` and `LAB1^1.2.3^ISO` are valid): ``IssueCode/requiredComponentMissing`` at the required-component severity, located at the field's repetition (`MSH[1]-4~1`). ``ValidationOptions/checkComponentGrammar``.
- **Component length.** From v2.7, a normative length on a primitive component (EI.4 `1..6`, MSG.3 `3,7`), measured as a field is, and the same one level down (HD.3 inside CX.4, reported at `PID[1]-3~1.4.3`): ``IssueCode/componentLengthOutOfRange(length:actual:)`` at ``ValidationOptions/normativeLengthSeverity``. Names the repetition.
- **Component code tables.** A populated `ID` component or subcomponent bound to a closed table, on every version, located at the component (`PID[1]-5~1.7`) or subcomponent (`PID[1]-3~1.4.3`): ``IssueCode/valueNotInTable(table:)``. Names the repetition. OBX-5 is checked under the datatype OBX-2 declares. On v2.3 to v2.4 a table is bound to a component only where the prose names it unambiguously. ``ValidationOptions/checkCodeTables``; tables from ``DataTypeGrammarTable``.
- **Deprecated components.** From v2.5, a populated `B`, `X` or `W` component or subcomponent (v2.5.1 TS.2 inside DR.1): ``IssueCode/componentNotSupported(optionality:)``, warning, not repeated inside a field or component already reported. Names the repetition. ``ValidationOptions/warnDeprecatedFields``.
- **Extra content in a primitive component.** A subcomponent after a primitive component's value: ``IssueCode/extraComponentsInPrimitiveField`` at ``ValidationOptions/extraComponentsSeverity``. Names the repetition.

### Composites

- **Too many components.** A composite field or component with a populated component beyond its datatype's table on the message's version (a 15th XPN component on v2.5.1, a fourth HD subcomponent in CX.4): ``IssueCode/extraComponentsInCompositeField`` at ``ValidationOptions/extraComponentsSeverity`` (warning: the spec lets recipients ignore trailing components and lets later versions add them). Trailing empty components and escaped separators are silent. Names the repetition.
- **Typed views.** Every component a supported version defines is reachable through a typed composite view or `viewed(as:)`; see <doc:TypedSegments>. Views read; they do not validate.

### Escapes and encoding

- **Character set.** MSH-18 selects the decoder; an unrecognised value throws ``ParseError/unsupportedCharacterEncoding(declared:)`` at parse, with no lossy fallback. Text the declared character set cannot encode throws the same error from either parse path; in a message built in code it is ``IssueCode/characterNotEncodable(declared:)``, an error in every preset, once per field (``Message/serialize()`` would write that message as UTF-8). A message that switches to MSH-18's alternate sets is read in them; a break of the switching rules is ``IssueCode/characterSetFault(_:)``, an error in every preset (a value left switched at a delimiter, an undeclared set or scheme, a byte above 0x7F under a 7-bit set, an undefined code, the message ending switched, or a character only an alternate writes outside FT, ST and TX), and under ``ParserOptions/strict`` the parse throws ``ParseError/characterSetFault(_:atByte:)``. An embedded NUL throws ``ParseError/truncatedMessage(atByte:)``. See <doc:CharacterEncodingGuide>.
- **Escape sequences.** Decoded on parse; a parsed value is written back as it was read, and a value built in code is encoded; a locally defined (`\Z..\`) or unrecognised body is kept verbatim in a parsed value. Escapes count toward length as described above, and an escaped separator never raises an extra-component finding. See <doc:EscapeSequences>.
- **Undefined escapes.** A run between two escape characters that the message's version does not define, or an escape character with no closing one (v2.5.1 section 2.7.1), in any value of a message's segments, whatever their grammar, but fields 1 and 2 of MSH, BHS and FHS: ``IssueCode/escapeSequenceUndefined`` at ``ValidationOptions/escapeSequenceSeverity`` (warning), once per value, read from the text as written (a value built in code as the serialiser writes it). Defined are `\F\`, `\S\`, `\T\`, `\R\`, `\E\`, `\H\` and `\N\`, `\X` and pairs of hex digits, `\Z` and one or more characters, `\Cxxyy\`, `\Mxxyy\` and `\Mxxyyzz\`, the formatting commands, and `\P\` from v2.7.1 (reported only when MSH-12 names a modelled version that lacks it, so `\P\` on `2.8.1` or an unreadable MSH-12 draws nothing). The message cites the version's own section (2.9 on v2.3 and v2.3.1, 2.10 on v2.4). Names the repetition.
- **Under ``HL7Locale/auLocalisation``** the `\X..\`, `\C..\` and `\M..\` escapes, which the ADRM prohibits, and MSH-1 and MSH-2 other than `|^~\&`, are ``IssueCode/profileConstraintViolation(localeRule:)``. The check reads escapes as they were sent, so escaped text such as `\E\C2842\E\` is not reported and a `\X..\` of a printable character is. A raw control character, which no field may hold, is reported as the `\X..\` it would be written as.

### Batches

- ``BatchParser`` (and ``StreamingBatchParser``) split an `FHS`/`BHS` ... `BTS`/`FTS` file into messages, and ``BatchValidator`` gives one ``ValidationReport`` per message, each checked as above. A batch trailer left on a message passed to the plain ``Parser`` is an unexpected segment when the structure check is on.
- ``BatchValidator`` also checks the envelope: each FHS, BHS, BTS and FTS field against the attribute table of the version its batch's messages declare (v2.5.1 when a batch has none), under the options that govern message fields, each line read with the delimiters it was parsed with (an FHS or BHS its own, else the first message's; a BTS or FTS its header's); each value for an undefined or unclosed escape, as a message value is checked (``IssueCode/escapeSequenceUndefined``, `\P\` by the first message's version); BTS-1 against the messages in its batch and FTS-1 against the batches in the file (``IssueCode/batchCountMismatch(declared:actual:)``); and the file grammar `[FHS] { [BHS] { [MSH ...] } [BTS] } [FTS]` with readable FHS and BHS delimiters (``IssueCode/batchEnvelopeMalformed(segmentID:)``). The last two follow ``ValidationOptions/batchEnvelopeSeverity``. ``StreamingBatchParser`` does not keep the envelope, so a streamed file's envelope is not checked.
- Under ``HL7Locale/auLocalisation`` the batch-scope rules apply: one batch per file, a REF batched with any other message, and the FHS and BHS delimiters, each as ``IssueCode/profileConstraintViolation(localeRule:)``.

### Acknowledgement building

``MessageBuilder/acknowledgment(to:code:messageControlID:dateTime:)`` builds the general acknowledgement: MSA-2 echoes MSH-10, sender and receiver swap, MSH-9 becomes `ACK^<event>^ACK`, MSH-11 and MSH-12 are echoed, and a populated MSH-18 is echoed so the ACK declares the character set it is serialised in. The built ACK validates like any other message. The caller chooses the ``AcknowledgmentCode`` and adds any ERR detail.

### The locale layer

``HL7Locale/auLocalisation`` layers the ADRM-2021 profile over the base checks: field and component narrowings, value sets, prohibitions, the AU tables (0125, 0191, 0291, 0301, 0203 and others, which can widen a base table and never narrow it), the profile structures for v2.4 ORU^R01, ORM^O01, ORR^O02, REF^I12, RRI^I12 and OSR^Q06, group-scope segment counts, uniqueness, ordering, escapes and batches. Its findings are ``IssueCode/profileConstraintViolation(localeRule:)`` (the `localeRule` names the conformance point), ``IssueCode/segmentCardinalityBelowMinimum(segmentID:minCount:actual:groupScope:)`` and ``IssueCode/segmentCardinalityAboveMaximum(segmentID:maxCount:actual:groupScope:)`` (errors; an AU group needs or forbids a segment, such as the display OBX of HL7au:000008 or the NTE ban of HL7au:000023), and ``IssueCode/profileMaximumExceeded(localeRule:)`` at information (an occurrence beyond an ADRM maximum narrower than the base). A profile finding about one repetition's value (a component, a value set, a shape, a timestamp offset, an escape, an OBX-4 sub-ID, a uniqueness key) names the repetition; one about the field as a whole (profile-required and missing, must not be valued) does not. The profile governs a message of every version; its structures apply to v2.4 only. Its rules are not switched by the preset flags: the profile structures follow ``ValidationOptions/messageStructureSeverity``, the AU field lengths ``ValidationOptions/fieldLengthSeverity``, and four rules the caller must assert (<doc:#Caller-assertions>). The full account is <doc:AustralianLocalisation>.

### A caller's profiles

``Validator/init(options:locale:profiles:)`` adds the rules of the caller's own implementation guides, each a ``ConformanceProfile`` built in code or loaded from JSON. They run after the locale's rules, in the order given, on messages of the versions each profile lists, and only add findings: ``IssueCode/profileConstraintViolation(localeRule:)`` with the rule's identifier, or a cardinality code for a segment count. A caller's finding is told from an Australian one by its citation's source. The format, its limits and what it cannot yet say are in <doc:ConformanceProfiles>.

## Presets

| Property | ``ValidationOptions/default`` | ``ValidationOptions/strict`` | ``ValidationOptions/lenient`` |
| --- | --- | --- | --- |
| `zSegmentPolicy` | `.ignore` | `.reject` | `.ignore` |
| `checkRequiredFields` | on | on | on |
| `checkConditionalFields` | on | on | off |
| `checkComponentGrammar` | on | on | off |
| `checkCardinality` | on | on | off |
| `warnDeprecatedFields` | on | on | off |
| `checkCodeTables` | on | on | off |
| `requiredComponentSeverity` | `.error` | `.error` | `.error` (check off) |
| `conformanceConditionSeverity` | off | off | off |
| `correlationSeverity` | `.warning` | `.warning` | off |
| `escapeSequenceSeverity` | `.warning` | `.warning` | off |
| `messageStructureSeverity` | `.warning` | `.error` | off |
| `batchEnvelopeSeverity` | `.error` | `.error` | off |
| `fieldLengthSeverity`, `normativeLengthSeverity` | `.warning` | `.warning` | off |
| `extraComponentsSeverity`, `valueFormatSeverity`, `repetitionBoundSeverity` | `.warning` | `.warning` | off |
| the four `au` assertions | `false` | `false` | `false` |
| `localTableExtensions` | empty | empty | empty |
| `zSegmentGrammars` | empty | empty | empty |
| `valueExcerpts` | on | on | on |

`default` suits receiving traffic where Z-segments are routine; `strict` suits validating what you send; `lenient` keeps the required-field check and the always-on checks (the version and segment notices, paired fields, withheld conditions, the character set) and turns off everything else. `ValidationOptions()` equals `default`. Receivers ignore unexpected segments (v2.5.1 CH02 section 2.6.2), which is why structure findings are warnings in `default` and errors in `strict`.

The initialiser takes `zSegmentPolicy`, `checkRequiredFields`, `checkConditionalFields`, `checkComponentGrammar`, `checkCardinality` and `warnDeprecatedFields`; every other property is set by mutation:

```swift
var options = ValidationOptions.default
options.requiredComponentSeverity = .warning   // a feed that omits MSH-9.3
options.messageStructureSeverity = nil         // structure check off
let report = Validator(options: options).validate(message)
```

## Caller assertions

Five ADRM rules are scoped by a fact no message carries. Each is a ``ValidationOptions`` property, `false` by default (the rule stays silent), read only under ``HL7Locale/auLocalisation``:

| Option | Rule it applies | The fact the wire lacks |
| --- | --- | --- |
| ``ValidationOptions/auPathologySender`` | HL7au:00050.1.5: OBX-6.3 must be `UCUM` on Results | the sender's discipline |
| ``ValidationOptions/auDisplayIntended`` | HL7au:00044.4.3: CE `<text>` must be valued | whether the location displays to a user |
| ``ValidationOptions/auNASHTransport`` | HL7au:00044.2.2 and .2.3 on MSH-4 and MSH-6, HL7au:00044.3.4 and .3.3 on every EI: Universal ID `1.2.36.1.2001.1003.0.` plus a 16-digit HPI-O, type `ISO`; HL7au:000043.1 and 00044.2.1: MSH-4.1 and MSH-6.1 valued. On ORM, ORU and REF | whether SMD with NASH certificates is in use |
| ``ValidationOptions/auAssigningAuthorityTable`` | HL7au:00104.7.2.1: PRD-7.2 a printed Table 0363 value or a vendor authority in `localTableExtensions["0363"]`, on Referrals | which vendor authorities the site has agreed |
| ``ValidationOptions/auMessagingService`` | PV1-9 (Consulting Doctor) required in an ORU, for addressing (ADRM p 76) | whether the message is sent by a messaging service |

## Local table extensions

Every supported version lets a site extend an HL7 table locally (v2.3 and v2.3.1 CH2 section 2.6.6; v2.4 CH02 section 2.7.6; v2.5.1 and v2.6 CH02 section 2.5.3.6; v2.7.1 and v2.8.2 CH02C 2.C.1.2; v2.9 CH02C 2C.4.1; v2.9.1 CH02C p 23), but the extension is not on the wire, so a closed table stays closed until the caller declares it:

```swift
var options = ValidationOptions()
options.localTableExtensions = ["0074": ["ZZ"]]   // a site-local diagnostic service code
let report = Validator(options: options).validate(message)
```

`ZZ` is then accepted wherever Table 0074 is checked, field or component, on every version; every other value outside the table is still ``IssueCode/valueNotInTable(table:)``. The AU value sets built from a table's codes honour it too (Tables 0203, 0074, 0200, and 0363 under `auAssigningAuthorityTable`); AU rules that narrow a field to a fixed list (MSH-16, MSH-18, the display formats) do not. Keys are four-digit table numbers; any other key is ignored.

## What the validator does not check

Each line gives the reason. **Blocking** means the rule is decidable from the wire but the model cannot yet express it faithfully, so it blocks spec-completeness. **Permanent** means no message carries what the rule needs, or the gap is left by design. The validator fails safe: an unchecked rule is silent, never a false error.

### Blocking

- **Three message-structure residuals**: a v2.6 MFR_M01 with MFI-1 OMA to OME (the v2.6 print gives no MFR fragment for them, so it reports not modelled); a no-data query response without QAK on v2.4 to v2.9.1 (without QAK it cannot be told from a cut-off reply, so it keeps the full structure); the v2.3 event replay error example, whose print has no "rest absent" sentence.
- **RXE-15 on v2.3 to v2.4**: "required ... in pharmacy/treatment messages" is held back so one sentence is not read two ways across versions.
- **Blank printed optionality** (150 rows such as NST, NSC, the v2.6 CH17 sterilisation segments, v2.5.1 OBX-20 to 22, and 87 rows on v2.7.1): the spec defines no blank code, so these fields are read as optional.
- **Repeating TQ fields on v2.3 and v2.3.1** (OBR-27, SCH-11): the repeat delimiter carries both a TQ.6 priority continuation and a new repetition, and the delimiters alone cannot tell them apart. On the single-repeat TQ fields of those versions a wrong second repetition goes unreported for the same reason.
- **OM2-6 on v2.3 to v2.4**: a repeating tuple with nested subcomponents that no field grammar yet expresses, so its width is not checked.
- **Field-local table mentions**: 15 CM field definitions on v2.3 to v2.4 that name two tables in one sentence are left unbound.
- **Escape placement by data type**: the formatting commands outside FT, `\H\`, `\N\`, `\X..\` and `\Z..\` outside TX, FT and CF, and `\C..\` and `\M..\` outside PN and XPN on v2.3 and v2.3.1 (the heading of v2.3.1 section 2.9.2 names PN, XPN, XCN, XON and XAD, and its body PN and XPN) (outside FT, ST and TX from v2.4) are not reported: component typing before v2.5 is too thin to apply the rules without misfires, and v2.5.1 says only that formatting commands "also may" be used in FT (section 2.7.6).
- **CNE.20**: the sentence contradicts its own summary. Other printed `C` components with no stated condition (OSP.2, PL.1, XCN.12 and others) are read as optional.
- **Printed status**: a code-table row printed deprecated or backward compatible (v2.9 and v2.9.1) is accepted as any other code, and a structure row printed `B` (ROL, SID and UB1 among them) is read by its printed cardinality alone, except the required ROL of the CH12 participation groups (<doc:#Message-structures>); neither model keeps a status.
- **Conformance profiles, format version 1**: a caller's profile cannot yet state new fields, message structures, uniqueness, escape prohibitions, sub-ID trees, component correspondences or group ordering, and the standard's own message profile XML (v2.5.1 section 2.12) is not read (<doc:ConformanceProfiles>).
- **HL7-EXT tables other than 0953** (11 on v2.9, 14 on v2.9.1) are open, though CH02C says they "function exactly like the HL7 Tables".
- **Character sets the parser does not read**: MSH-18's first repetition may name any Table 0211 set but `JAS2020` (v2.3 only, defined only as "a subset of ISO2020"), which throws ``ParseError/unsupportedCharacterEncoding(declared:)``. ISO 2022 designations are read under a one-byte default or an ISO 2022 set; under a multi-byte or Unicode default (UTF-8, GB 18030, BIG-5, KS X 1001, CNS 11643, UTF-16, UTF-32), which already hold every character a switch would add, they are refused, naming `ISO 2022-1994`, as is an escape HL7 does not list. `KS X 1001` is read as EUC-KR (the print gives no byte form).
- **HL7's switching escapes, one fixed ambiguity**: under MSH-20 `2.3` (and on v2.3, which has no MSH-20) `\Cxxyy\` and `\Mxxyyzz\` are read at a character boundary. Inside a switched set whose bytes include the escape character (JIS X 0208 and JIS X 0212 pairs, JIS-Roman's `¥` and katakana in G0 under the default `\`), that byte at a character boundary starts a switch when a designation HL7 lists follows it in full; so the exact characters spelling one read as a switch: with `\`, a JIS X 0208 or 0212 code led by 0x5C followed by the codes whose bytes are the designation's hexadecimal digits (`\C2842\` in JIS X 0208 is 0x5C43 0x3238 0x3432, then a pair led by 0x5C), or `¥C2842¥` in JIS-Roman; with another escape character, the characters whose codes hold it. HL7v2Kit writes katakana under `2.3` as `\C2949\`, in 8-bit bytes, so its own output collides only in the two-byte sets. Without MSH-20 `2.3` elsewhere, the escapes are kept as text and reported as ``IssueCode/characterSetFault(_:)``.

### Permanent

- **Terminology**: whether a value belongs to a code system, or two codes "reflect the same concept", needs a terminology service. This bounds LOINC placement, the AU "same concept" points, SNOMED CT-AU subsumption (HL7au:00100.1) and units implied by a dispense code (RXE-11 and kin). Table 0203 `NNxxx` is checked for shape, not ISO 3166 membership.
- **Timezones**: a `+/-ZZZZ` offset is checked for shape and, under the AU profile, presence; whether it is right for the sender's location needs a timezone database.
- **Certificates and directories**: NASH certificates, vendor X.509 certificates and whether an organisation name is the one the HI service registers.
- **Cross-message state**: duplicates across messages (OBR-48 "duplicate procedure", HL7au:00044.3.1 uniqueness beyond one message).
- **IPR-8 beside ACK, PEND and PRED**: its definition reads "Conditional, if Status = "Accepted", then Required, else Not Permitted" (v2.9 CH16 16.4.9.8 p 63, the same words from v2.6), and the print names no User-defined Table 0571 code as Accepted. ADJ, ADJSUB, ADJZER and PAID, an invoice adjudicated for payment, are Accepted on every reading, so they require IPR-8, and REJECT prohibits it. ADJZER is among them because the checksum guards an IPR "before sending to subsequent Payers" (16.4.9.8), and an invoice goes on to a subsequent Payer once "Edit/Adjudication results have been received from a prior Payer" (16.3.1 rule 1, p 3), as a result adjudicated to zero has been. Whether ACK, PEND or PRED, which is adjudicated "but will not be paid", is Accepted the print does not say, so IPR-8 is neither required nor prohibited beside them, nor beside a site's own code (v2.6 to v2.9.1).
- **DON facts no field shows** (v2.8.2 to v2.9.1): on a DPR, 19 of the 28 fields apply only when a fact holds, and each is required only where another field shows it. The phlebotomy fields DON-3 to DON-6, DON-8 and DON-22 need the needle in: DON-12 `NIN` or `ABR`, or DON-21 `SUC` or `UL5`. DON-23 and DON-24, the blood flow, need blood drawn: DON-21 `SUC` or `UL5`. DON-13 needs DON-12 `WOT` or `ABR`; DON-14 needs DON-13 `DNI`; DON-16 to DON-20 need DON-15 `Y` or another of them valued; DON-25 and DON-26 need DON-8 to include `THA`, DON-13 `ASC` or the other valued; DON-31 needs DON-30 above 0. A fact shown no other way is not seen, and the field draws nothing: a site's own code in DON-12, DON-13 or DON-21, an interruption or phlebotomy issue told only in an OBX or NTE, a machine procedure other than `THA`, or a recipient only in DON-2's ISBT 128 code. DON-15, "If this donation has an intended recipient (directed, dedicated, designated)" (v2.9 CH04 p 177), is never required, since no printed field shows such a recipient. The nine fields left required on every DPR (DON-7, DON-12, DON-21, DON-27 to DON-30, DON-32, DON-33) a walk-out can still fill: DON-21 takes `NDR`, "Not Drawn", and DON-30 takes 0. Three rules rest on a reading, not the words: DON-8, "The actual procedure(s) performed" (v2.9 CH04 p 176), is required once the needle is in, even with nothing drawn, read as a procedure begun; DON-29, a "final review of all documentation and labeling of the blood material" (p 181), is required on a walk-out, read as a review with no material; and DON-32, the staff member who determined "the donor can undergo a donation procedure" (pp 181-182), is required on every DPR, read as the process starting once the donor is accepted, so a walk-out during screening draws a finding there.
- **Receiver behaviour**: what a receiver must do, not what a message contains. The MSH-15 and MSH-16 acknowledgement protocol, enhanced mode, sequence numbers, and whether, when and with which code to acknowledge are the receiving application's (v2.5.1 CH02 sections 2.9.2 to 2.9.3); so are the ADRM's 74 receiver points.
- **Fragment reassembly**: a fragment (MSH-14 populated, or a trailing DSC with a continuation pointer or one its structure does not define) is not structure-checked, and fragments are not joined; that is the transport's job. A complete message carrying a continuation pointer is not structure-checked either.
- **Version provenance**: a message whose ``Message/version`` differs from its MSH-12, for example under a parser version override, is not structure-checked, because `Message` does not record which grammar it was validated under.
- **Structures with no checkable syntax**: 331 registered structures (templates, placeholders, Table 0354 rows nothing prints) report ``IssueCode/messageStructureNotModelled(structure:)`` instead of a body check. Where two prints share one trigger (v2.3 ORM_O01 and ORR_O02; MFK_M01 on v2.3.1 and v2.4) the looser governs; the v2.4 ADT^A31 print is unreadable and A31 takes the A05 print.
- **An immediate query response without MSA** (v2.4 to v2.9.1): CH05 prints the deferred `RTB^K42^RTB_K13` with no MSA and the immediate one with MSA, under the same MSH-9, and the client chooses the mode in RCP-1 of the query, so nothing on the response tells them apart. RTB_K13 reads MSA as optional, and an immediate response that leaves it out, though CH05 says it contains the acknowledgement, draws nothing.
- **Structure-matcher ceilings** (ADR-019): where Z-segments sit is not checked; a structure that fails the determinism lint, or holds an open slot (`OBR, etc.`), is matched exactly and reports one finding, at the furthest segment reached, and nothing optional after a slot can be found misplaced; a defect can draw a second finding after the first divergence.
- **Group-scope peer lookups**: where the print ties no single group occurrence to a lookup (a container or specimen OBX beside repeating orders, v2.4 OML_O21, v2.7.1 and v2.8.2 ORU_R30), the scope rule's answer is not the print's; no shipped predicate reads those lookups.
- **AU partial points**: of the 16 partial points, the wire-decidable half ships and the rest needs a directory, identifier-scheme recognition, cross-message state, a timezone database, rendered comparison or a judgement. Listed in <doc:AustralianLocalisation>.
- **AU permanent points**: same-concept codes, referral-summary recognition, the NASH directory and certificate halves, timezone correctness, receiver behaviour, digital signature content beyond p 438, and rendered-content equality.
- **Excluded versions**: v2.1, v2.2, v2.5 and v2.8.1 have no text to model; they are validated against v2.5.1 with a warning. The differences between v2.7 and v2.7.1, and v2.8 and v2.8.2, are not verified.
- **Length edges**: conformance lengths (`40=`, `250#`, a bare v2.7+ integer) bound what a receiver stores, not the message; `*`, `64K`, 65536 and 99999 are not limits; a range printed on a composite field has no meaning there.
- **Trailing blanks** (by ruling): on v2.9 and v2.9.1 a comparison ignores them and a length counts them, so MSH-11 `P ` and an MSH-12 of `2.9.1 ` keep a length warning; the AU profile's own comparisons, from a v2.4 localisation, do not ignore them; and v2.3 to v2.8.2, whose ST says only "trailing blanks optional", compare them.
- **Primitive formats**: ID and IS have no lexical rule beyond being populated; the character rules of ST, TX and FT are not checked; a second of `60` is admitted; SI accepts any NM form of a non-negative integer (`1.0`, `+5`).
- **Composite width where no table exists**: CM on v2.3 to v2.4 without a field-local grammar, OBX-5 with no OBX-2, components printed with no datatype, and the open-ended NA and MA. A local Z extension cannot be declared per datatype; only ``ValidationOptions/extraComponentsSeverity`` governs it.
- **Varying fields typed from outside their segment**: RDT-1 (its type is a column of the query's RCD), OMC-9 on v2.8.2 (no field of OMC names it; v2.9 prints it `ID`) and MFE-4 on v2.3 (no MFE-5) get no type-keyed check. So does a varying field whose governing value is empty, has components, or names no datatype of the version, and a repetition of MFE-4 or MFA-5 past the repetitions of MFE-5 or MFA-6 (the print requires the same number; the mismatch itself is not reported).
- **Withdrawn fields**: a `W` field the print leaves untyped (most of them on v2.6 to v2.9.1) gets the deprecation warning and no type-keyed check.
- **Undeclared local table extensions** (by design): a site's additions to a closed table are errors until declared through ``ValidationOptions/localTableExtensions``.
- **Where the print is silent**: no component optionality before v2.5 and no component normative length before v2.7, so neither is checked there; no table prints a normative length on a composite-typed component, and no grammar reaches below the subcomponent.
- **Typed API shape**: not a validation gap. Typed accessors are not gated by the message's version, pre-v2.5.1 spellings have no accessor, and a composite retyped between versions is reached through `viewed(as:)`; path access reaches every position.

## Stopping a validation

`validate(_:isCancelled:)`, on `Validator` and on `BatchValidator`, asks before each segment (each message, for a batch) whether to stop, and once more before the message-wide checks (for a batch, before the envelope checks). It throws `CancellationError` when told to and never returns a part of a report. The package starts no task of its own.

```swift
let report = try validator.validate(message, isCancelled: { Task.isCancelled })
```

## Filtering issues

```swift
let report = Validator().validate(message)

let errors = report.errors                    // severity .error
let warnings = report.warnings                // severity .warning
let infos = report.infos                      // severity .info

let missingFields = report.issues.filter { $0.code == .requiredFieldMissing }
let pidIssues = report.issues.filter { $0.location.segmentID == "PID" }
```

## Issue anatomy

Each ``ValidationIssue`` carries:

- ``ValidationIssue/severity``: ``IssueSeverity/info``, ``IssueSeverity/warning`` or ``IssueSeverity/error``.
- ``ValidationIssue/code``: the ``IssueCode``; its ``IssueCode/number`` is a stable number for the check (see <doc:#Issue-codes>).
- ``ValidationIssue/location``: an ``IssueLocation`` with the segment ID, the 1-based occurrence of that segment, and optional field, repetition, component and subcomponent indices. ``IssueLocation/repetitionIndex`` is set when the issue concerns one repetition of the field (a value, a missing component, a length or format fault) and is nil when it concerns the field as a whole (a required field that is absent, too many repetitions, a deprecated field). `location.pathDescription` renders `PID[1]-3`, `PID[1]-3~2.1`, `PID[1]-3~1.4.3` or `ZAU[1]`, in the package's own path form.
- ``ValidationIssue/message``: a readable summary for logs or display. It quotes the message value it is about; with ``ValidationOptions/valueExcerpts`` set to `false` it writes `[value]` instead, except for the few values that describe the message's form, which that option lists.
- ``ValidationIssue/citation``: an ``IssueCitation``, where the rule is printed, as data. Every issue the validators report has one.

### Citations

A citation says which print a rule is read from and where, so a viewer can show "v2.5.1 section 3.4.2, page 3-72" or link a finding to its conformance point without cutting the message apart.

```swift
for issue in report.issues {
    guard let citation = issue.citation else { continue }
    switch citation.source {
    case .hl7(let version): print("HL7 v\(version.rawValue)", citation.section ?? "", citation.page ?? "")
    case .adrm2021: print("ADRM 2021.1", citation.rules, citation.section ?? "", citation.page ?? "")
    case .callerGrammar: print("your Z-segment grammar")
    case .profile(let id): print("profile", id, citation.rules, citation.section ?? "", citation.page ?? "")
    @unknown default: break
    }
}
```

| Finding | What its citation gives |
| --- | --- |
| A field of a segment the version defines | The version the message is validated against, with the section and printed page of the segment's attribute table. A finding about a component of the field cites the same table. |
| A check that enforces a rule printed elsewhere | That section: escape sequences, extra components, character set switching, a message structure (with the page it is printed on), a withdrawn segment's Appendix A. An ORC and OBR pair that differ cite the OBR section. The malformed segment ID and the character set switching rules cite v2.5.1 (sections 2.5.2, 2.15.9.20 and 2.7.2) whatever the message's version. |
| A field of a Z-segment checked against a grammar the caller supplied | ``IssueCitation/Source/callerGrammar`` and nothing more. |
| An Australian rule | ``IssueCitation/Source/adrm2021``, the points the rule enforces in ``IssueCitation/rules``, the revision, the section, the page and the package's short wording in ``IssueCitation/summary``. See <doc:AustralianLocalisation>. |
| A rule of a caller's conformance profile | ``IssueCitation/Source/profile(_:)`` with the profile's identifier, the rule's identifier in ``IssueCitation/rules``, and the section, page and summary the rule gives. See <doc:ConformanceProfiles>. |
| An Australian field length | ``IssueCitation/Source/adrm2021`` and the page of the ADRM's attribute table; no rule and no section. |
| Anything else (a finding about the message as a whole, its version or its encoding; a condition the package could not evaluate; a segment the version does not define) | The version alone. |

A citation is chosen from the finding's code and location, never from its message, so a value in the message cannot change it.

``IssueCitation/page`` is the label the print's footer shows, a string: `"2-74"` in a version that numbers pages by chapter, `"57"` in one that does not. Sections and pages come from the prints by extraction (`Resources/sections/`), one entry per segment per version. A 2.7 or 2.8 message cites v2.7.1 or v2.8.2, the text it is validated against.

## Issue codes

``IssueCode/number`` gives each check a stable number. A number is never renumbered or reused; a new check takes the next free number in its band. The 6xxx to 8xxx bands (slicing, extension and reference, must-support and obligation) have no HL7 v2 check.

| Code | Check | Band |
| --- | --- | --- |
| 1001 | ``IssueCode/fieldNotSupported`` | Structure and profile |
| 1002 | ``IssueCode/zSegmentPresent`` | Structure and profile |
| 1003 | ``IssueCode/profileConstraintViolation(localeRule:)`` | Structure and profile |
| 1004 | ``IssueCode/segmentNotInVersionGrammar`` | Structure and profile |
| 1005 | ``IssueCode/segmentWithdrawnInVersion`` | Structure and profile |
| 1006 | ``IssueCode/versionGrammarSubstituted(declared:validatedAs:)`` | Structure and profile |
| 1007 | ``IssueCode/versionNotRecognised(wireValue:)`` | Structure and profile |
| 1008 | ``IssueCode/componentNotSupported(optionality:)`` | Structure and profile |
| 1009 | ``IssueCode/messageStructureSegmentMissing(structure:segmentID:group:)`` | Structure and profile |
| 1010 | ``IssueCode/messageStructureSegmentUnexpected(structure:segmentID:)`` | Structure and profile |
| 1011 | ``IssueCode/messageStructureMismatch(declared:trigger:)`` | Structure and profile |
| 1012 | ``IssueCode/messageStructureNotModelled(structure:)`` | Structure and profile |
| 1013 | ``IssueCode/batchEnvelopeMalformed(segmentID:)`` | Structure and profile |
| 1014 | ``IssueCode/segmentIDMalformed`` | Structure and profile |
| 2001 | ``IssueCode/requiredFieldMissing`` | Cardinality and type |
| 2002 | ``IssueCode/requiredComponentMissing`` | Cardinality and type |
| 2003 | ``IssueCode/cardinalityExceeded`` | Cardinality and type |
| 2004 | ``IssueCode/profileMaximumExceeded(localeRule:)`` | Cardinality and type |
| 2005 | ``IssueCode/segmentCardinalityBelowMinimum(segmentID:minCount:actual:groupScope:)`` | Cardinality and type |
| 2006 | ``IssueCode/segmentCardinalityAboveMaximum(segmentID:maxCount:actual:groupScope:)`` | Cardinality and type |
| 2007 | ``IssueCode/extraComponentsInPrimitiveField`` | Cardinality and type |
| 2008 | ``IssueCode/extraComponentsInCompositeField`` | Cardinality and type |
| 2009 | ``IssueCode/batchCountMismatch(declared:actual:)`` | Cardinality and type |
| 3001 | ``IssueCode/pairedFieldMismatch(item:)`` | Primitive and value |
| 3002 | ``IssueCode/fieldLengthOutOfRange(length:actual:)`` | Primitive and value |
| 3003 | ``IssueCode/componentLengthOutOfRange(length:actual:)`` | Primitive and value |
| 3004 | ``IssueCode/valueFormatInvalid(dataType:)`` | Primitive and value |
| 3005 | ``IssueCode/correlatedValueMismatch`` | Primitive and value |
| 3006 | ``IssueCode/characterNotEncodable(declared:)`` | Primitive and value |
| 3007 | ``IssueCode/escapeSequenceUndefined`` | Primitive and value |
| 3008 | ``IssueCode/characterSetFault(_:)`` | Primitive and value |
| 4001 | ``IssueCode/valueNotInTable(table:)`` | Binding and terminology |
| 5001 | ``IssueCode/conditionalFieldMissing`` | Invariant |
| 5002 | ``IssueCode/conditionalComponentMissing`` | Invariant |
| 5003 | ``IssueCode/conformanceConditionMissing`` | Invariant |
| 5004 | ``IssueCode/conditionalFieldProhibited`` | Invariant |
| 9001 | ``IssueCode/conditionNotEvaluated(fields:)`` | Not evaluated |

## Conditional-field DSL

The condition on ``FieldGrammar/condition`` is a short string. In outline:

```
<condition> := <clause> { " OR " <clause> }        // AND binds tighter than OR; no parentheses
<clause>    := <atom> { " AND " <atom> }
<atom>      := <referent> <predicate>
             | <segmentID> "present" | <segmentID> "absent"
             | "anyRepeat(" <fieldref> ")" <predicate> | "noRepeat(" <fieldref> ")" <predicate>
<referent>  := <segmentID>-<field>[.<component>[.<subcomponent>]]
             | "previousSegment(" <ID> ")." <fieldref> | "associatedSegment(" <ID> ")." <fieldref>
             | "anySegment(" <ID> ")." <fieldref> | "anyInGroup(" <ID> ")." <fieldref>
             | "nextSegmentID(" <ID>|... ")" | "count(" <segmentID> ")"
             | "messageCode" | "messageStructure" | "triggerEvent"
<predicate> := "populated" | "empty" | "= v" | "!= v" | "> n" | "startsWith v" | "not startsWith v"
             | "in (...)" | "not in (...)"
```

For example, `PID-37 populated` on PID-36 (v2.4 to v2.7.1): breed is required when strain is valued.

- **Cross-segment references** resolve against the message, scoped to the matched group occurrence where the structure check supplies one (<doc:#Message-structures>). A referent that does not resolve makes the atom unknown.
- **`populated` and `empty`** use the required-field rule (any subcomponent non-empty). The HL7 null `""` is populated on every version, by a reading of two texts that differ. From v2.6, CH02 lists three population states, Populated ("valued"), Not populated and Null (v2.9 keeps the Null heading, says "HL7 v2.x does not have an explicit concept for null values", and gives `""` as "Populated with Delete Indicator"), so read alone, "valued" would leave `""` out. CH02B, which defines the condition predicate as the conditions under which an element "must be or is allowed to be present", rules on presence: "For an element to be considered present, it must have content", a simple element "at least one character" (v2.7.1 2.B.7.8, v2.9 2B.8.8), and of the null, "this does not imply the element is not present ... A required element can have a null value, since this still clearly means there is a data value encoded for the element" (v2.7.1 2.B.7.1, v2.8.2 2.B.7.1, v2.9 2B.8.1, under Length). v2.3 to v2.5.1 say a field "may take on the null value". The package follows CH02B. Of the 733 condition sentences on v2.6 to v2.9.1, none says how `""` counts, and the few that say "non-null" use it for "valued" (#76).
- **`=` and `!=`** compare the first subcomponent of the first component of the first repetition.
- **`anySegment(<ID>).<fieldref>`** reads every segment of that ID in the message, not the group's peer: true when one satisfies the predicate; false when the message holds none, or when every value is judged and none satisfies it; unknown when a value cannot be judged (an empty field under `not in`, for one). TXA-14 uses it in an MDM, where the document follows every order of the message (CH09 9.6); where TXA sits inside one order's group (ORU, OUL, ORX and EHC from v2.8.2), TXA-14 reads that order's ORC and OBR through the plain reference; an OMQ order has no OBR of its own (its OBRs are prior results), so there TXA-14 reads the order's ORC alone.
- **`anyInGroup(<ID>).<fieldref>`** reads every segment of that ID in the group occurrence the rule's segment stands in, its nested groups included, and answers as `anySegment` does; the rule's own segment counts when it has that ID. The occurrence is the segment's scope in the matched structure (the message when it stands in no group). Without group spans it is the walk's group only where the message's structure gives each ORC one OBR, so the walk ends a group at each OBR; where no structure resolves, one ORC governs several OBRs, or the walk is unsound for the message code (the gated OUL, OPU and OPL, whose structures mostly print OBR before ORC), the group is not known and the atom is unknown. The v2.8.2 OBR-32 and OBR-35 prohibitions use it outside an MDM: in an EHC_E13 REQUEST, a TXA-22 or TXA-11 valued in any RESPONSE, not only the first, flags the OBR field (#76).
- **Position forms** (`previousSegment`, `associatedSegment`, `anySegment`, `anyInGroup`) name the segment their field reference reads: `associatedSegment(ORC).ORC-1`. One that names another segment is unreadable.
- **Spacing.** Tokens are separated by spaces; a run of spaces reads as one, in every atom.
- **`count(<segmentID>)`** is the number of segments of that ID in the message, compared with `> n` or `= v` (the AU profile's OBR-1: `count(OBR) > 1`).
- **`anyRepeat` and `noRepeat`** apply the predicate to each repetition. `anyRepeat(X) != v` judges populated repetitions only, as `not in` does, so an empty repetition (`""~`) changes nothing.
- **Three-state evaluation.** True, false or unknown, with Kleene AND and OR; a rule fires only on a definite true, so a malformed or unresolvable atom never makes an accepted message non-conformant.

Conditions live in the schemas under `Resources/schemas/<version>/` and are generated into ``SegmentGrammarTable``; ``SegmentGrammarTable/table(for:)`` and ``SegmentGrammarTable/grammar(_:version:)`` return the grammars the validator applies to a version, and ``SegmentGrammar/name`` the segment's name as that version prints it. See <doc:AddingASegment>. A caller's ``ZSegmentGrammar`` carries its own: ``SegmentGrammar/conditionIssues()`` lists each atom of a grammar's conditions that does not parse, with its field, its source and a ``ConditionIssue/Reason``.

## Message structures

The structure comes from MSH-9.3, or from MSH-9.1 and MSH-9.2 through the chapter caption lines when MSH-9.3 is empty. A structure ID the print gives for the trigger is never a mismatch (`ORU^W01^ORU_R01` is folded onto ORU_R01); a structure with no modelled syntax reports not modelled, naming the structure the chapters give. Where two prints of one structure ID differ by trigger, each governs the triggers it is printed for (``MessageStructure/variants``, ``MessageStructure/variant(messageCode:triggerEvent:)``). A choice keyed by a field value (MFN_M03 by MFI-1, ``StructureElement/keyedChoice(_:min:max:key:alternatives:)``), a structure alias (QRY_P04, ``MessageStructure/aliasOf``) and the master-file structures the print gives only as prose fragments are modelled, the last from cited transcriptions.

When no structure is applied, ``IssueCode/messageStructureNotModelled(structure:)`` says why: the structure is registered as not modelled (with its reason), MSH-12 is empty or does not resolve to the version validated, the trigger is printed under two structures and MSH-9.3 is empty, or the message is a fragment.

A query response of v2.4 to v2.9.1 whose MSA-1 is AE or AR is matched against the error response CH05 section 5.6.5 prints (MSH, MSA, ERR, QAK, the query defining segment and DSC; "The rest of the message is absent"), and so is a no-data response (MSA-1 AA with QAK-2 NF; an optional ERR is allowed). A structure that fails the determinism lint, or holds an open slot (``StructureElement/slot(_:min:max:citation:)``, the order detail printed `OBR, etc.`), is matched exactly: it reports at most one finding, at the furthest segment any parse reached, and its text names what the structure accepts there ("PID has no place in BAR_P01 at this point; expected here: SFT or EVN"). So a required segment missing mid-message is reported on the segment after it. Z-segments are left to ``ZSegmentPolicy``, ADD continuations are skipped, and a segment the version does not define is reported once, by ``IssueCode/segmentNotInVersionGrammar``.

On v2.9, ARV sits directly after MSA, or after MSH when there is no MSA, in any structure holding PID, by the correction HL7 published for that version (the CTO's letter of 29 March 2021). RRI_I12, whose MSA is optional, takes ARV in both places, so an ARV ahead of a present MSA (`MSH ARV SFT MSA`) passes there unreported. v2.9.1's print keeps ARV in the body as well, so an ARV there draws a structure issue on v2.9 and none on v2.9.1. ARV-2 prints LEN `1..1` on v2.9.1 and none on v2.9; it is a CNE, and a length printed on a composite field is not checked, so the two read it alike.

On v2.9 and v2.9.1 the participation groups of PGL_PC6, PPR_PC1, PPP_PCB and PPG_PCG (CH12 12.3.1 to 12.3.4) print ROL, status B, then PRT, neither bracketed. Status B is "left in for backward compatibility with previous versions of HL7" (v2.9 CH02 2.5.3.6), CH15 refers the reader of ROL to PRT, and the chapter's own examples send PRT alone, so ROL is optional there: a group may send PRT alone or ROL and PRT, and ROL alone draws ``IssueCode/messageStructureSegmentMissing(structure:segmentID:group:)`` for PRT. v2.7.1 and v2.8.2 print these groups with ROL alone, which stays required.

Conditions that read a peer segment of the same group (ORC-2/3, OBR-2/3 and the group-scope counts) are scoped by the matched structure's group occurrences when the match is clean and its parses agree on the groups; otherwise the ORC walk applies, in which an order group opens at an ORC and, where the message's structure gives each ORC one OBR (`{[ORC] OBR ...}`), at a second OBR, so an OBR with no ORC of its own has none; where one ORC governs several OBRs, or no structure resolves, it runs from one ORC to the next; except on OUL (v2.5.1) and OUL, OPU and OPL (v2.6 to v2.9.1), whose structures print OBR before ORC, where the order-number conditions are withheld with ``IssueCode/conditionNotEvaluated(fields:)``.

Under ``HL7Locale/auLocalisation`` a v2.4 ORU^R01, ORM^O01, ORR^O02, REF^I12, RRI^I12 or OSR^Q06 is also matched against the structure ADRM-2021 prints for it: a segment it requires and the message lacks is ``IssueCode/profileConstraintViolation(localeRule:)`` with `"HL7au:00060.1"` at the structure severity; a base finding the ADRM structure accepts is dropped; a REF^I12 declaring an Appendix 8 identifier in MSH-12.3.1 is matched against the simplified structure.

Look structures up with ``MessageStructureTable``.

## See Also

- <doc:GettingStarted>
- <doc:AustralianLocalisation>
- ``Validator``
- ``ValidationReport``
- ``ValidationOptions``
- ``ValidationIssue``
- ``ZSegmentPolicy``
- ``ZSegmentGrammar``
