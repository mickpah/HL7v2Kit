# HL7v2Kit roadmap

**This file is not a commitment.** [SUPPORT.md](SUPPORT.md) is explicit that there is no
promised roadmap and no promise of future releases. What follows is the working
arc: what has shipped, and what is known to remain. It may be reordered, paused or dropped at
any time. Contributions towards it are not accepted at this stage (see
[CONTRIBUTING.md](CONTRIBUTING.md)).

The detail of every release is in [CHANGELOG.md](CHANGELOG.md); the gaps the package knows
about are listed in the Validation article, "What the validator does not check".

## The aim

An accurate, machine-readable rendering of the HL7 v2.x standard for integrators: every
segment, field, component, table and message structure of each supported version, checked
against the print and cited to it. The choice of language and platform is to enable local LLMs as a tool on PHI data maintaining privacy.
Where the model cannot express a rule, the gap is registered rather than overlooked. The Australian ADRM-2021 profile is one layer on top,
not the boundary of the work.

## What has shipped

| Series | Theme |
|---|---|
| 0.1 to 0.5 | Parser, lossless round trip, typed segments by code generation, MLLP, batch and streaming parsers, the first validator; the public API settles at 0.5 |
| 0.6 to 0.13 | Per-version field grammar for v2.3, v2.3.1, v2.4 and v2.5.1; the conditional-field language with cross-segment and group-scope rules; the AU profile's first narrowings |
| 0.14 to 0.19 | v2.6 and v2.8.2 as first-class versions; the conformance registers; the API evolution policy (ADR-014) |
| 1.0 to 1.4 | The API freeze; segment coverage grows by extraction from the print, and the per-version depth audit begins |
| 2.0 to 2.1 | The over-engineering remediation removes dead public surface (the 2.0 boundary); coverage continues |
| 3.0 to 3.2 | `OBX.observationValue` becomes `Field?` (the 3.0 boundary); the ADRM-2021 audit and its rules; all 188 segments modelled on every version that defines them; batch-scope validation |
| 3.3 to 3.5 | The per-version code-table registry (ADR-016) and the datatype component grammar (ADR-017), checked at field, component and subcomponent level on every version |
| 3.6 to 3.13 | Required, conditional and either-or components from the print, held to the spec's own examples; optionality, names, repeatability and lengths audited per version; the AU caller assertions |
| 3.14 | The review remediation: v2.7.1 added, message structures checked on all seven versions (ADR-019), field length, value format and repetition bounds checked, the acknowledgement builder |
| 3.15 | Spec completeness: the remaining base-spec checks (component length among them) and the structures the print gives only in prose or by alias |
| 3.16 | The ADRM-2021 profile completed: Appendix 8, ORR^O02 and the OSR^Q06 order detail, the AU field lengths and MIME tables |
| 3.17 | The public release: macOS and Linux, Linux CI, a DocC job, a runnable example, the one-page Validation article, condensed public documents |
| 3.18 | Hardened input: a failed message no longer takes its neighbours with it in the streaming parser, MLLP and streaming buffers are capped, each streamed message is decoded by its own MSH-18, the anonymiser covers the fields it missed, and the AU profile compiles each structure matcher once |
| 3.19 | Safer reports: a stable number for each issue code, an option that keeps message values out of issue messages, the anonymiser as a library API under a caller's key, and the guarantor and the identifying fields it still missed now scrubbed |
| 3.20 | Batch envelopes: FHS, BHS, BTS and FTS parsed into typed segments and checked against their attribute tables, BTS-1 and FTS-1 compared with the counts, and an envelope out of order reported |
| 3.21 | The coding-system version ID: 18 opt-in rules on CNE, CWE, CF and CSU .7 and kin, with HL7-table and user-table terms in the component-condition language |
| 3.22 | TXA-22's authentication person and time stamp, both or neither on every repetition, v2.3 to v2.8.2; range terms and group requirements in the component-condition language |
| 3.23 | ROL-4 against STF-2 and STF-3 as a correlation, a default warning (correlatedValueMismatch, correlationSeverity); v2.8.2 OBR-32 and OBR-35 prohibited when TXA-22 or TXA-11 is valued |
| 3.32 | HL7 v2.9 and v2.9.1 added, each from its own text, with ten new typed segments; the null and the delete segment read from each version's print; IPR-8 and DON follow their definitions, PRT without ROL passes in the CH12 participation groups and the deferred RTB_K13 response may leave out MSA; the anonymiser covers GSP, GSR, GSC, PRT, ROL, DEV, MRG, SPM and IN2 and the identifying fields of the segments it already covered, and moves dates given to the month |
| 3.33 | A public segment grammar lookup by version and each segment's printed name; strict parsing rejects a line feed standing as a segment terminator; wire form from carried text; a value-level issue names its repetition; cancellable validation; typed throws on the parsers |
| 3.34 | Source positions: the byte range in the input of every parsed value, a lookup from a byte to its value, and UTF-16 offsets for a text view; the batch parsers follow strict line endings; macOS only, Linux no longer supported |
| 3.35 | A path may name a segment alone; the text of a field, repetition or component as written, escapes kept |
| 3.36 | The messages in pasted or saved input; the table numbers of coded fields; how MSH-12 names the version; typed throws on the editing functions and builders |
| 3.37 | A public read of the usage a localisation prints for a field, from the ADRM attribute tables |
| 3.38 | Message ranges that keep framing bytes inside a value or read an indented start; the wire text of a segment in hand; table rows in printed order; the parts of an ADRM usage source; the data type a varying field is read as (OBX-5, MFE-4, MFA-5), which validation now reads everywhere |
| 3.39 | Each segment's line end as read (`\r`, `\n` or `\r\n`), and a message written back with them, so an edited file keeps its own |
| 3.40 | The revision mark of a localisation's usage statement, as Appendix 5 prints it |
| 3.41 | The ADRM attribute-table cells the AU profile did not enforce: required, conditional and not-used cells checked with their pages, OBX-5's 16 MB, a caller assertion for PV1-9 |
| 3.42 | Anonymiser coverage that follows the field's data type in every segment; the character-set conversions public |
| 3.43 | An order group's own ORC and OBR in the ORC walk, where the structure gives each ORC one OBR |
| 3.44 | Prose rules on fields printed O (CON-20, OMC-11 to OMC-13, TXA-14 and TXA-15) and v2.9's readings carried back; `anySegment` in the condition language |
| 3.45 | The character sets of Table 0211 (ISO 8859, GB 18030, BIG-5, KS X 1001, CNS 11643, UTF-16 and UTF-32, ISO IR14); ISO 2022 escapes refused |
| 3.46 | Trailing component and subcomponent separators are no value, in every reader, the length checks and the anonymiser; `Path.withWildcards(segment:repetition:)` |
| 3.47 | The ISO 2022 sets and HL7's in-field character-set switching, read and written on every path; a place's text without its trailing empty parts; message ranges in UTF-16 and UTF-32 |
| 3.48 | The condition language's Blocking gaps: `anyInGroup` for v2.8.2 OBR-32 and OBR-35, the HL7 null in conditions read, v2.8.2 DON-1 and DON-2; `detect(in:)` gives the parse's default; a segment's field text without trailing empty parts; the input's UTF-16 or UTF-32 form public |
| 3.49 | The anonymiser's residuals: OBX-5 under an undefined type, XTN.17, delivery addresses, query parameters and tabular results, staff keys, Z-segments by the caller's grammars, segments a version does not define; the tool chooses by value from a secret salt |
| 3.50 | Writing back what was read: an edited message written over its source map keeps every untouched part as read (blank lines, literal control characters, switched runs in another valid form, terminators, a byte-order mark); a message's text written back in its declared sets and switching scheme, the inverse of the source map's text; one repetition read without trailing empty parts in linear time. |
| 3.51 | The batch path's Blocking gaps: the streaming batch parser reads UTF-16 and UTF-32, either byte order, in bounded memory; batch envelope values (FHS, BHS, BTS, FTS) checked for undefined escapes, each line with the delimiters it was parsed with; a UTF-8 byte-order mark before a streamed FHS or BHS read. |
| 3.52 | Findings and coverage as data: every validation finding carries a citation (the version or the ADRM, the section, the printed page, and for an AU rule the conformance points it enforces), with the section and page of every segment's attribute table extracted from the prints of all nine versions; the 263 conformance points of ADRM 2021.1 Appendix 5 as data, each with its status and page, joined to the findings that enforce them. |
| 3.53 | Conformance profiles a caller can load: a profile built in code or read from the package's own JSON format (with a JSON Schema), holding rules of eight kinds, each with its own identifier, condition, severity and citation; a validator or batch validator applies each profile to the HL7 versions it lists, beside the standard's rules and a localisation's, and a finding cites the profile and rule it came from. A document from outside is treated as input: bounded in size, nesting and rule counts, and refused with a typed error. |

## What remains

The register classes each open item as **Blocking** (modelable; blocks spec-completeness until
the model grows to express it) or **Permanent** (outside what a message validator can know).
The Blocking items, in brief:

- **Message structures:** v2.6 MFR_M01 with MFI-1 OMA to OME, a no-data query response without
  QAK, and the v2.3 event replay error example (register section E).
- **Conditions awaiting a ruling:** RXE-15 on v2.3 to v2.4 (section A).
- **Found in the v2.9 reading:** the null in `populated` conditions, CON-20, TXA-14, TXA-15 and
  OMC-12, rules not yet read on earlier versions, the other HL7-EXT tables, printed status, and
  character sets the parser cannot decode (sections A, C and E).
- **Grammar gaps:** repeating TQ fields on v2.3 and v2.3.1, OM2-6 on v2.3 to v2.4, field-local
  table mentions on v2.3 to v2.4, blank printed optionality (sections A, C and D).

The Permanent items (terminology membership, timezones, certificates and directories,
cross-message history, facts no field shows, such as IPR-8 beside ACK, PEND and PRED and the
DON facts left unread, an immediate RTB_K13 response without MSA, the excluded versions v2.1,
v2.2, v2.5 and v2.8.1) stay out of
the portable core by design (ADR-006).

## Possible directions (not commitments)

- **A second localisation profile** (UK, US or NZ). The composite-override, cardinality and
  condition machinery is already locale-agnostic.
- **A terminology-service hook:** an optional, injected resolver would let the semantic rules
  the register marks Permanent be checked by a caller who has a terminology server. Outside the
  portable core, so most likely a separate module.
- **Performance:** the performance and fuzz suites are gated (`RUN_PERF_TESTS`,
  `RUN_FUZZ_TESTS`); they could become a measured baseline if large-batch throughput matters to
  someone.

## Release cadence

Each minor release is one themed cycle: an architecture decision and its implementation, or a
coherent coverage or audit sweep. Patch releases are for corrections. The 3.x line is
additive-only under ADR-014; a breaking change waits for 4.0, with the exception the
[Migration](Sources/HL7v2Kit/HL7v2Kit.docc/Migration.md) article records for each boundary.
