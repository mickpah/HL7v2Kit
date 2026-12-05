# Changelog

All notable changes to HL7v2Kit are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

The entries are condensed; the git history carries the detail.

## [Unreleased]

### Fixed

- **Validation time of an AU message with many findings**: since 3.52.0 each AU finding's citation string was read
  into its parts again, so a message drawing hundreds of AU findings took about 60% longer to validate. Each string
  is now read once per process. No finding changes.

## [3.53.0]

### Added

- **`ConformanceProfile`** (#89): a conformance profile a caller builds in code: an identifier, the HL7 versions it
  is written for, and rules, each with an identifier, an optional condition in the validator's condition language,
  a severity and where the caller's own document prints it. Eight kinds of rule: a field required or prohibited,
  required components, a value set (inline, or an HL7 table's values), a prefix-and-digits pattern, a length, and
  the count of a segment in the message or in each order or observation group. A profile is checked when it is
  made and refused with a `ConformanceProfileError` naming the rule at fault.
- **`ConformanceProfile(json:)`** (#89): a profile loaded from the package's JSON format
  (`hl7v2kit-conformance-profile`, version 1), checked as one built in code is. A document is UTF-8 and at most 4 MB; a key
  the format does not give, a wrong type, another format or format version, and an unknown HL7 version each fail
  the load with their own `ConformanceProfileError`. `docs/conformance-profile-v1.schema.json` gives the format's
  form as a JSON Schema, held to the loader by test. A document nested more than 16 deep is refused before it
  is read. A profile holds at most 10,000 rules, 32 on any one field and 1,000 that count segments, and a rule on
  a field its segment does not have in a listed version is refused (`fieldNotDefined`).
- **`Validator(options:locale:profiles:)`** and **`BatchValidator(options:locale:profiles:)`** (#89): validators
  that also check a caller's conformance profiles, in the order given, after the standard's rules and the
  locale's. A profile is applied to a message validated as a version it lists and to no other. A profile only adds
  findings: each names its rule in `profileConstraintViolation(localeRule:)` and cites the caller's own document,
  with source `.profile(id)`. A batch validator applies them to each message and to the envelope segments' fields.
  The existing initialisers are unchanged, and `profiles` on both validators reads back what was given.
- **Conformance profiles article** (DocC): the format key by key, what a finding carries, the limits on a
  document from outside, and what format version 1 cannot yet say, which is also registered under Blocking in
  the Validation article. ADR-007 is amended for the public profile.
- **`IssueCitation.Source.profile(String)`**: the source of a finding from a caller's profile. A new case of an
  open enum: a `switch` over `IssueCitation.Source` needs `@unknown default`.

### Fixed

- **Digits in an identifier pattern are the ASCII digits 0 to 9.** The Australian identifier patterns (and now a
  caller's `pattern` rule) accepted any Unicode numeral, so an identifier written in Arabic-Indic digits passed.

## [3.52.0]

### Added

- **`ValidationIssue.citation` and `IssueCitation`** (#87): where a finding's rule is printed, as data. Its source
  (`.hl7(Version)`, `.adrm2021` or `.callerGrammar`), the rules it enforces (`HL7au:000040.1` and `HL7au:000040.2` for
  a rule citing `HL7au:000040.1/.2`), the revision, the section, the printed page label and the package's own short
  wording. Every finding of `Validator` and `BatchValidator` carries one. An AU finding's is read from its rule's
  citation: profile rules, structures, cardinality, lengths and the batch rules. A base field finding cites its
  segment's attribute table in the version the message is validated against (section `3.4.2`, page `3-72` for a
  v2.5.1 PID field), from the new extractor output `Resources/sections/`. A check that enforces a rule printed
  elsewhere cites that section (escape sequences, extra components, character set switching, message structures
  with their page, a withdrawn segment's Appendix A). A field of a Z-segment checked against a caller's grammar
  cites `.callerGrammar`; any other finding cites the version alone. A citation is chosen from the finding's code
  and location, never from its message. A second initialiser takes a citation; the existing one gives `nil`. Equality includes
  it; `message` is unchanged.
- **`HL7Locale.conformancePoints` and `ConformancePoint`** (#88): a localisation's conformance points as data. The
  Australian localisation gives the 263 points of ADRM 2021.1 Appendix 5, each with its identifier, revision,
  printed page, whom it binds, the classes of message it applies to, what the package does with it (`enforced`,
  `partlyEnforced`, `enforcedByBase`, `registered`, `withdrawn`, `receiverBehaviour`, `outOfScope`) and the
  package's own note; `.international` gives none. A public initialiser builds one for a caller's tests. A point carries none of the ADRM's wording. Generated from the
  new extractor output `Resources/profiles/au-adrm-2021/conformance-points.json`. An AU finding's
  `citation.rules` name points by `id` (a rule naming a heading stands for the points under it), and an AU
  citation that names no page now gives its point's Appendix 5 page.
- **`HL7Locale.baseVersion`** (#90): the HL7 version a localisation is written for, `.v2_4` for `.auLocalisation`
  and `nil` for `.international`. The validator does not read it: a localisation's field rules still apply to a
  message of any version. A caller that wants a localisation applied only to messages of its own version compares
  it with `Message.version`.

### Changed

- Under `HL7Locale.auLocalisation`, the ORC-12 finding of `ADRM-prose:P-21` names its two sections in the other
  order (`§5.4.1.12 p. 296, §4.4.1.16 p. 223`), so its citation gives ORC-12's own section. The finding's
  `localeRule` and message change by that much; the `ADRM-prose:P-21` prefix is unchanged.

## [3.51.0]

### Added

- **`StreamingBatchParser` reads UTF-16 and UTF-32** (#85), either byte order, with or without a byte-order mark. A
  stream in either form, found from its first bytes as `BatchParser` finds it, is split on its code units, and each
  message keeps its form, as `BatchParser` gives it. A code unit of 0 throws `truncatedMessage(atByte:)` at its first
  byte, as a NUL byte does, and a stream that ends inside a code unit throws the same at `finish()`. One form per
  stream. It threw `unsupportedCharacterEncoding(declared:)` naming the form.
- **`BatchValidator` checks batch envelope values for undefined escapes** (#86): each FHS, BHS, BTS and FTS value draws
  `escapeSequenceUndefined` at `escapeSequenceSeverity`, as a message value does, after its line's field findings. Each
  line is read with the delimiters it was parsed with (an FHS or BHS its own, else the first message's; a BTS or FTS
  its header's), so a `BHS#^~$&#` line is read with `$`; the envelope's other findings do not change. `\P\` follows
  the first message's version and is not reported in a batch with no message. **Validation output changes** for an
  envelope holding such an escape.

### Fixed

- **`StreamingBatchParser` and a UTF-8 byte-order mark before an FHS or BHS**: the mark stayed in the first line, which
  was then not read as the marker, so the stream threw `missingMSH` and a `#` separator in it was not learnt. The mark
  is now skipped first, in `Parser`'s order, so a UTF-16 or UTF-32 stream behind one is read too; offsets still count
  it, `maxMessageBytes` no longer does, and a stream holding only the mark gives no message, as an empty one does.

## [3.50.0]

### Added

- **`Message.serialize(keepingBytesOf:)`** (#82, #84): writes an edited message over the bytes its map was made from
  (`Parser.parseWithSourceMap(_:)`), keeping every segment, field, repetition, component and subcomponent the edit
  did not touch as it was read, and everything between segments: blank lines, a byte-order mark, each terminator. A
  literal tab or control character, an escape spelt another way, or a switched run written in another valid form
  (each kanji switched on its own) stays as read; only what changed is written, as `serialize()` writes it. With no
  edit the result is the input. An edit to MSH-18 or MSH-20, or a message that is not the map's, is written as
  `serialize(keepingSegmentTerminators: true)` writes it. A map now holds its input and the parsed segments, shared
  with the returned message until it is edited. `serialize()` and `serialize(keepingSegmentTerminators:)` are
  unchanged.
- **`SourceMap.bytes(for:)` and `SourceMap.WriteError`** (#80): the inverse of `SourceMap.text`. A message's text as
  edited, which need not parse, is written in the character sets MSH-18 declares and by the message's switching
  scheme (ISO 2022's escapes, or HL7's under MSH-20 `2.3` and on v2.3); the text left unchanged at the start and the
  end keeps the input's bytes, so unchanged text gives the input. In a switched message the changed span widens to
  where the input is in its default set: a typed kanji inside a run joins it, one between characters each switched
  on their own comes with its own switch, and a deletion takes only its bytes. One span per call: two changes made in
  one call rewrite what lies between them in each set's own form (a run written in another form, GB 18030's single
  byte `80`). A character that would not read back as itself (in no declared set, or an ESC or HL7's switching escape
  typed as text) is refused at its UTF-16 offset; a text whose MSH-1, MSH-2, MSH-18 or MSH-20 now reads otherwise, or
  whose MSH-12 moves onto or off v2.3, is written afresh in the sets it declares, keeping a byte-order mark in the
  input's set and a UTF-16 or UTF-32 message's byte order.

### Fixed

- **`Segment.wireText(field:repetition:encoding:trailingEmptyParts: .omitted)` with a repetition named** (#81) left
  out the trailing empty parts of every repetition of the field before giving the one asked for, so reading each of a
  field's n repetitions took time in n squared: 4.9 s for 10,003 repetitions in a release build. It now reads only
  that repetition, as fast as `.kept`; the text is unchanged.
- **`CharacterEncoding.encode(_:)` of a text that starts with U+FEFF**, outside UTF-16 and UTF-32, gave nil: the
  encoder puts a letter in front so that the platform does not drop the U+FEFF as a byte-order mark, but its round
  trip check decoded the bytes without that letter, and the decode dropped it. It now gives the bytes (`EF BB BF`
  under UTF-8).

## [3.49.0]

### Added

- **`Anonymiser.init(key:replacingIdentifier:zSegmentGrammars:)`** (#83): the caller's Z-segment grammars, as given to
  `ValidationOptions.zSegmentGrammars`; a Z-segment one applies to has each field replaced by the rule its type takes.

### Fixed

- **XTN.17 under a key** (#83): the phone rule emptied XTN.18 (Preference Order) and kept XTN.17, the Shared
  Telecommunication Identifier (an EI, v2.6 on); it now empties XTN.17 and keeps XTN.18. The tool's rule replaced the
  whole repetition and is unchanged.

### Changed

- **The anonymiser fails closed on OBX-5 under an OBX-2 the version does not define** (#83): a code its Table 0440
  (else 0125) does not list, and no rule covers (`XYZ`), has OBX-5 redacted as free text is, under a key and under the
  tool; 3.46.0 did so only for an OBX-2 that reads as no type. So is OBX-2 `CM`, which Table 0440 lists but which has no
  structure. None of the printed examples' OBX segments names such a type.
- **Delivery, dispensing and administration addresses are replaced** (#83), as they can be the patient's home: RXO-8
  and RXE-8 (deliver-to, the address an AD in component 9) and RXD-13 and RXA-11 (dispense-to and administered-at, the
  address in components 9 to 16, as v2.3 prints RXE-8 too), on every version, withdrawn ones included; and RXG-28, the
  dispensing pharmacy's address, on v2.9 and v2.9.1 where it is withdrawn, as on v2.6 to v2.8.2; an address written
  spelt out where one AD is expected is replaced whole, and an empty one stays empty. The rest of the location is
  kept, and under a key the address maps as the same address in PID-11 does. A location's and a facility's own
  identifier (PL.10, PIP.5) stay, with the location and facility they name.
- **Values whose type the grammar does not state** (#83): QPD-3 on (the query's own parameters) and QIP and QSC values
  (ERQ-3, SPR-4, VTQ-5, v2.3 to v2.5.1) are redacted whole; each RDT column takes the rule of the field its RDF column
  description names (`@PID.5`), a part of a covered field (`@PID.5.1`) becoming `[REDACTED]`, else the rule of the type
  it names, a column of a text type (ST, TX, FT), CM, no type or a type the version does not define being redacted, and
  RCD.1 is read in any case and as `PID-5` too; MFE-4 and MFA-5 take the rule of the type MFE-5 and MFA-6 name; staff
  keys held as codes (STF-1, PRA-1, and MFE-4 or MFA-5 in a staff or practitioner file, MFI-1 in any case, whatever type
  MFE-5 names) have their identifier replaced, mapping as STF-2's does, and their texts and alternates (CWE.2, 4, 5, 9,
  10, 11) emptied; and QRF-1 and QRF-5, the older query's free-text filters, are redacted.
- **A segment the message's version does not define is read by the nearest version that defines it** (#83): QRD and
  QRF on v2.7.1 on, where they are withdrawn, as v2.6 types them, so QRD-8 (the Who Subject Filter, an XCN naming the
  patient; 16 of the printed examples carry QRD or QRF there) is replaced; a later segment in an earlier version's
  message as the version that adds it. A segment no version defines, but a Z-segment, has every field redacted but a
  set ID in the first (up to four ASCII digits, or empty).
- **Z-segments are no longer passed whole** (#83): without a grammar from the caller, and always under the tool, a
  Z-segment has every field redacted but a set ID in the first; with one, a field the grammar does not list is
  redacted.
- **The tool chooses each value by the value** (#83): `HL7v2KitAnonymise` picked each synthetic value from the file's
  salt and the repetition alone, so identifiers of one form at the same repetition became one value and a link (MRG-1
  to PID-3) held only at the same repetition. Each value is now chosen from the salt, its kind and the value, as under
  a key, so the same value maps alike at every repetition and different values stay different; the dates of a file
  still move by one shift. **The salt is a hash of the whole input file and is no longer printed:** it was MSH-10's
  hash, which the output keeps, so anyone could recompute the date shift (and so every exact date of birth) and,
  with values chosen by value, test candidate originals. The tool's output changes for every file (its golden output
  is rewritten); committed fixtures do not, and a second pass replaces values again (the tool was one-shot already).

## [3.48.0]

### Added

- **`Segment.wireText(field:repetition:encoding:trailingEmptyParts:)`** (#79): a field's or repetition's text from a
  segment in hand, with `.omitted` what `Message.wireText(at:trailingEmptyParts: .omitted)` gives for the same place
  (`F^` and `^F^` give `F` and `^F`), with `.kept` what `wireText(field:repetition:encoding:)` gives; no scan of a
  message per read.
- **`CharacterEncoding.wideForm(of:)` is public** (#78): the UTF-16 or UTF-32 form of input bytes and the length of
  its byte-order mark, as `parse(_:)` and `messageRanges(inCarried:)` read it; `nil` for one-byte input. With
  `decode(_:)` a caller reads wide input that does not parse without NULs between the letters, finds the line of a
  byte offset (a CRLF once, a code unit holding 0x0D no break), and tells content that starts with a message from
  content with text before it.
- **`anyInGroup(<ID>).<fieldref>` in the condition language** (#76): every segment of that ID in the group occurrence
  the rule's segment stands in, its nested groups included. The v2.8.2 OBR-32 and OBR-35 prohibitions read it outside
  an MDM, so in an EHC_E13 REQUEST with several RESPONSE groups a TXA-22 or TXA-11 valued in any of them flags the OBR
  field (a warning), where only the first response's TXA was read. Where the group is not known (no structure resolves,
  or an OUL without group spans, whose walk opens a group at the ORC after the OBR), the rule does not fire, where it
  read the first TXA of the walk's group and could flag another order's document. The validation digest over the spec
  examples and fixtures is unchanged.

### Fixed

- **`CharacterEncoding.detect(in:)` gives the default the parse reads** (#77): an unvalued MSH-18 first repetition with
  alternates after it is ASCII where the message switches to them (2.15.9.18 b), as `Parser` has read it since 3.47.0;
  it gave UTF-8. Text below U+0100 throughout is read as the bytes it spells (an ISO 8859-1 probe: switched where it
  holds an ISO 2022 designation, or HL7's escapes under MSH-20 `2.3`); decoded text holding a character above U+00FF,
  such as `SourceMap.text`, where its characters need the alternates. Its documentation no longer says the escapes
  are kept verbatim. Other messages read as before.

### Changed

- **The HL7 null in conditions, read** (#76): `populated` and `empty` keep `""` populated on every version, as CH02B's
  presence rule says ("A required element can have a null value, since this still clearly means there is a data value
  encoded"); the Validation article's Blocking entry closes, with the reading of the 733 condition sentences on v2.6
  to v2.9.1 cited. No output changes.
- **DON-1 and DON-2 on v2.8.2 are required on a DPR** (#76), as on v2.9 and v2.9.1: CH04 4.17.1.1 to 4.17.1.2 (p 165)
  prints the same sentence, "mandatory except when using an eligibility message type in which only DON-9, DON-10, and
  DON-11 are populated". A v2.8.2 DPR without them now draws `conditionalFieldMissing`; other messages are unchanged.
- **Two v2.8.2 component citations quote the v2.8.2 print** (CSU.4, 2.A.12.4 p 21; CNN.8, 2.A.9.8 p 17), where they
  quoted v2.5.1's words. No output changes.

## [3.47.0]

### Added

- `Message.wireText(at:trailingEmptyParts:)` with `TrailingEmptyParts` (`.kept`, `.omitted`): a place's text with its
  trailing empty components and subcomponents left out at every level, as HL7 v2 reads them (v2.3 CH02 2.10), so
  `^F^` and `A&B&^C` give `^F` and `A&B^C`; escapes stay as written, the HL7 null is a value, repetitions stay as
  written; a component or subcomponent only the omitted parts held reads nil, as it would were they not written.
  `wireText(at:)` and serialising are unchanged. (#74)

- **The ISO 2022 sets and switching to MSH-18's alternate sets** (#73): a message switching with the ISO 2022
  escapes (MSH-20 `ISO 2022-1994`) is read in every set HL7 lists for switching (v2.5.1 CH02 2.7.2): JIS X 0208,
  JIS X 0212, JIS-Roman and katakana, and the ISO 8859 parts, under ASCII, an ISO 8859 part, `ISO IR14` or an ISO
  2022 set as MSH-18's first repetition. Delimiters are read only in the basic set, so a JIS X 0208 byte equal to
  `|` stays inside its character. `CharacterEncoding` gains `isoIR87` (`ISO IR87`, v2.3's `JIS X 0208-1990`),
  `isoIR159` (`ISO IR159`, `JIS X 0212-1990`) and `jisX0202` (v2.3's `JIS X 0202`). Every parse path reads them:
  `Parser.parse(_:)` from bytes and from a String (one spelling the escapes is read as the bytes it spells; decoded
  text is checked against the default set and its alternates), `BatchParser`, `StreamingBatchParser`, and source
  maps, byte-exact over switched values. `serialize()` writes them back with the escapes, in one canonical form
  (byte for byte for a message written that way; the Round-Trip Guarantee article lists the rest), and
  `CharacterEncoding.encode(_:)` writes the three new sets, JIS X 0212 included.
- **HL7's own switching escapes** (`\Cxxyy\`, `\Mxxyyzz\`) are decoded under MSH-20 `2.3`, and on v2.3, which has
  no MSH-20: read at a character boundary, any other HL7 escape read whole (`\E\M2442\E\` stays text), written back
  in that scheme. The one fixed ambiguity (the kanji that spell a designation inside a JIS X 0208 run) is stated in
  the Validation article. Without `2.3` they stay text and draw `characterSetFault(.undeclaredScheme)`.
- `CharacterSetFault.outsideTextType`: a character only an alternate set writes, outside FT, ST and TX (from v2.4),
  or outside a PN or XPN field (v2.3 and v2.3.1).
- Edits keep a switched message writable: `set(_:at:)` and `insertRepetition(_:at:)` take a value an alternate writes
  only when switching is declared, and an MSH-18 or MSH-20 edit that would strand a value is refused
  (`MessageEditError.characterNotEncodable`). A message built in code that needs an alternate without MSH-20's scheme
  draws `IssueCode.characterSetFault(.undeclaredScheme)` at MSH-20.
- Vendor rows (NEC's row 13, IBM's rows 89 to 91, as Windows-encoded ISO-2022-JP writes them) read as their
  characters with an `undefinedCode` fault and are written back under their codes; a switched message writes `?` for
  any other character no declared set writes, the rest keeping its bytes (an unswitched message keeps the UTF-8
  fallback). Faults are reported once per kind and field.
- `BatchParser` reads a file that switches character sets message by message, each under its own MSH-18, MSH-20 and
  MSH-12; `Parser.parse(_:)` from a String reads HL7's escapes as the bytes path does, and `.strict` refuses
  decoded text an alternate writes without a declared scheme. A message read with HL7's escapes is written back with
  them (a v2.3 one included), and katakana under `2.3` as `\C2949\`. An edit drops the faults it settles; an MSH-12
  edit away from v2.3 that would strand a value is refused; an unvalued MSH-18 first repetition follows the content
  after an edit. An acknowledgement copies MSH-20 with MSH-18.
- `Message.alternateCharacterSets` and `Message.characterSetSwitching` (with `CharacterSetSwitching`), read from
  MSH-18 and MSH-20 as they stand.
- `CharacterSetFault`: a message that breaks the switching rules (a value left switched at a delimiter, a set
  MSH-18 does not name, an alternate switched to without MSH-20's scheme, a byte above 0x7F under a 7-bit set, an
  undefined code, the message ending switched) is read as the case says and draws `IssueCode.characterSetFault`
  (3008, an error); `ParserOptions.rejectCharacterSetFaults`, set by `.strict`, refuses it as
  `ParseError.characterSetFault(_:atByte:)`.

### Changed

- A message holding ISO 2022 escapes, refused since 3.45.0, is read under a one-byte default; under a multi-byte or
  Unicode default, or with an escape HL7 does not list, it stays refused as `ISO 2022-1994`. `ESC -` (a G1
  designation) now counts as one. A switched message whose MSH-18 first repetition is unvalued (`~ISO IR87`) takes
  ASCII as its default (2.15.9.18 b); every other unvalued MSH-18 still reads as UTF-8.

### Fixed

- `Parser.messageRanges(inCarried:)` and `messageRanges(inCarried:options:)` find the messages of UTF-16 and UTF-32
  input, which they found none of since 3.45.0: found as `parse(_:)` finds them, read by the same rules, as byte
  ranges of the input in whole code units; a byte-order mark before the first message falls in no range. UTF-8 and
  one-byte input are unchanged. (#75)

## [3.46.0]

### Added

- `Path.withWildcards(segment:repetition:)`: a path with every segment occurrence, every
  repetition or both named, made from its parts (`PID[2]-3[1].1` with both is
  `PID[*]-3[*].1`). It refuses the parts `Path(_:)` refuses (an index below 1, a negative field, a segment alone
  carrying a field's parts, a subcomponent without a component) and keeps the segment ID as the
  path holds it. (#72)

### Changed

- **Trailing component and subcomponent separators are no value**, as HL7 v2 reads them (v2.3
  CH02 2.10, "the two data fields are equivalent"; from v2.5.1, 2.6.1 and 2.6.2).
  `Repetition.stringValue` and `Component.stringValue`, and through them the path subscript,
  `values(at:)` and the typed accessors, read `F^`, `F^^` and `F&` as `F`, where they gave nil
  (`values(at:)` gave `[]`); separators alone (`^^`, `&`) read `""`, as an empty field does; `^F`
  stays structured and the HL7 null `""` stays a value. `wireText(at:)` and serialising keep what
  was written. The validator reads the same way: OBX-2 written `NM^` names NM for OBX-5's format
  check, and a DSC-1 or MSH-14 written `X^` marks a fragment. The field and component length
  checks count no separator before trailing empty parts, so PID-8 written `F^` (LEN 1) is within
  its length. No finding moves on the printed examples or the fixtures. (#71)

### Fixed

- **The anonymiser fails closed on OBX-5.** An OBX-2 that reads as no type (absent, empty, the
  HL7 null `""`, or structured, such as `TX^X`) left a populated OBX-5 in clear; it is now
  redacted as text. Until #71, OBX-2 written `TX^` was among them.

## [3.45.0]

### Added

- **More of Table 0211's character sets (MSH-18).** The ISO 8859 sets after part 1 (`8859/2` to
  `8859/9`, and `8859/15` from v2.6) are read, validated, edited and written back in their own
  bytes; `ISO IR6` reads as ASCII. `CharacterEncoding` gains a case for each (`iso8859_2` to
  `iso8859_9`, `iso8859_15`), named by its Table 0211 code or IANA name (`ISO-8859-5`). A byte
  a set leaves undefined (0xA5 in 8859/3) is refused as before. (#70)
- **The multi-byte sets with no escape sequences**, from v2.5.1: `GB 18030-2000`, `BIG-5`,
  `KS X 1001` (as EUC-KR; the print gives no byte form, and a message bearing ISO-2022-KR's
  designator is refused rather than misread) and `CNS 11643-1992` (as EUC-TW), as
  `CharacterEncoding.gb18030`, `big5`, `ksX1001` and `cns11643`. The message is decoded before it
  is split, so a trail byte equal to a delimiter (Big5's 0x5C, `\`) stays inside its character.
  (#70)
- **UTF-16 and UTF-32** (`UNICODE UTF-16`, `UNICODE UTF-32`, Table 0211 on v2.5.1 to v2.7.1), in
  either byte order, found by a byte-order mark or by the header's bytes, before the NUL check
  that refuses them otherwise; written back in the order read, without the mark (as UTF-8's is
  dropped). `CharacterEncoding.utf16BigEndian`, `utf16LittleEndian`, `utf32BigEndian` and
  `utf32LittleEndian`. A message whose bytes contradict its MSH-18 is refused. The deprecated
  `UNICODE` reads as its bytes show: UTF-8 when the header is ASCII bytes, UTF-16 or UTF-32 when it
  is in that form. Over MLLP, UTF-16 and UTF-32 can carry the frame markers inside a character,
  which the MLLP documentation now says. (#70)
- **`ISO IR14`** (JIS X 0201; v2.3's `JIS X 0201-1976`), read by hand: bytes below 0x80 as
  ASCII, so `\` and `~` stay HL7's delimiters, and 0xA1 to 0xDF as half-width katakana.
  `CharacterEncoding.isoIR14`. The ISO 2022 sets (`ISO IR87`, `ISO IR159`, v2.3's JIS X 0202,
  0208 and 0212 codes) stay refused, for a later release with HL7's in-field switching. (#70)
- `Parser.sourceMap(of:)` gives each value's own bytes under the multi-byte sets, UTF-16 and UTF-32,
  each character's length read from the input and checked against it (GB 18030 reads `0x80` as
  €, one byte); where it cannot follow the bytes it throws rather than give wrong offsets. `BatchParser` keeps a UTF-16 or UTF-32 batch's byte
  order in its messages, and an MSH-18 edit naming the form keeps it too. (#70)

### Changed

- **A message carrying ISO 2022 designations (`ESC $`, `ESC (`, `ESC )`) is refused** on both parse
  paths with `unsupportedCharacterEncoding(declared: "ISO 2022-1994")`: its 7-bit bytes would
  decode to the wrong characters and collide with the delimiters. It was misread before. HL7's
  in-text `\C..\` and `\M..\` switching stays undecoded, listed in the Validation article. (#70)
- `CharacterEncoding.encode(_:)` and `encodes(_:)` hold to a true round trip: a character the
  platform would write as another (`Œ` as `OE` under 8859/3) is refused, on edit and parse. The
  streaming batch parser refuses UTF-16 and UTF-32 by name; a byte-order mark alone is
  `emptyInput`; a UTF-16 or UTF-32 body that is not whole units is a truncation. A message in a
  UTF-16 or UTF-32 batch must name that form (a name with a byte order, `UTF-16LE`, must match it),
  as its bytes alone would. (#70)

## [3.44.0]

### Added

- The condition language's `anySegment(<ID>).<fieldref>`: every segment of that ID in the
  message, true when one satisfies the predicate, where a plain cross-segment reference reads
  the group's peer. (#69)

### Changed

- **Validation output changes: TXA-14 and TXA-15** (v2.5.1 to v2.9.1) draw a warning when an
  order the document answers holds the placer (filler) order number: in an MDM, any order of the
  message (the document follows them all, CH09 9.6); where TXA sits inside one order's group
  (ORU, OUL, ORX and EHC from v2.8.2), that order; in an OMQ, whose order has no OBR of its own,
  the order's ORC. CH09 9.6 prints "it should not be valued ... If
  TXA is valued it should be ignored" from v2.5.1; v2.8.2 to v2.9.1 add "this field must be
  blank" (9.7.3.14, 9.7.3.15). (#69)
- A position form (`previousSegment(<ID>)`, `associatedSegment(<ID>)`, `anySegment(<ID>)`) whose
  field reference names another segment (`anySegment(ORC).OBR-2`) is unreadable, and
  `SegmentGrammar.conditionIssues()` lists it; it read the named function's segment silently
  before. No condition the package ships has one. (#69)
- **Validation output changes: v2.9's readings on the earlier versions that print the same
  words.** SPM-13 is required when SPM-11 has a `G` repetition, on v2.5.1 to v2.8.2. QAK-1 is
  required when the echoed QPD-2 is valued, on v2.4 to v2.8.2: the RTB_R13 responses printed
  in CH05, which send QAK-1 empty with QPD-2 valued, now draw it (defective by the print's
  "required to echo it back"). OBR-2 and OBR-3's ORC-absent leg names ORU alone on v2.7.1 and
  v2.8.2, as CH04 prints; ORF is withdrawn as of v2.7. (#69)
- **Validation output changes: prose rules on fields printed `O`.** CON-20 is required when
  CON-11 is `B` (bypassed), on v2.5.1 to v2.9.1: printed `O`, read `C` from its definition.
  On v2.8.2 to v2.9.1, OMC-11, OMC-12 and OMC-13 are valued only for the answer types OMC-9
  names (OMC-11: CWE, CNE; OMC-12: NM, SN, ST, TX, FT; OMC-13: NM, SN), and OMC-12, printed
  `O`, is required for NM, SN, TX and FT ("numeric and (long) text answers"; ST is allowed,
  not required). (#69)
- A condition atom reads a run of spaces between its tokens as one space, in every atom. A
  condition in a caller's grammar with a double space (`ZXY-1  populated`) was unreadable, so
  it never fired (`SegmentGrammar.conditionIssues()` listed it); it now fires as written. Only
  a segment-presence atom (`ORC  present`) read one before. A literal holding a space is still
  two tokens, and rejected.
- CI measures test coverage and fails when the line coverage of `Sources/HL7v2Kit`, generated
  code left out, falls below 97% (`scripts/check-coverage.sh`; 98.03% at 3.43.0). The fuzz step
  reuses the instrumented build.
- The workflows pin each GitHub Action to a commit, the release named beside it: a moved tag
  no longer changes what runs on the self-hosted runners.
- CI builds the package and its tests with warnings as errors.
- CI fails on a public API break against the previous release (`scripts/check-api-breakage.sh`,
  SwiftPM's `diagnose-api-breaking-changes`); a deliberate break before 1.0 is listed in
  `scripts/api-breakage-allowlist.txt` beside its Migration row.
- A CI job runs the tests under the thread sanitiser.

### Fixed

- The v2.8.2 OBR-32 and OBR-35 prohibitions (TXA-22 or TXA-11 valued) reached only the last
  OBR of an MDM with several orders when it had no group spans; in an MDM they now read the
  message's TXA for every OBR (`anySegment`), and elsewhere each OBR reads its own order's TXA,
  whatever the reading; an OMQ's OBRs, prior results, are not checked against the order's TXA.
  (#69)

## [3.43.0]

### Changed

- **Validation output changes where a message has no group spans.** The ORC walk, which reads
  a message's groups when its structure does not match cleanly or its parses disagree (as
  ORU_R01's optional PATIENT group makes them for `ORC OBR OBX OBR OBX`), read an ORC as the
  ORC of every OBR up to the next ORC. Where the message's structure gives each ORC one OBR
  (`{[ORC] OBR ...}`: ORU, ORM from v2.4, OML and the like), an OBR that follows another OBR
  with no ORC between now has none, and the OBX, NTE and other segments after it take it, not
  the first, as their OBR, as the group spans read them. Where one ORC governs several OBRs (the
  open order-detail slot of v2.3 and v2.3.1 ORM, ORR and OSR; the patient-care messages; CCR,
  CCI, CCM, CCU and CQU from v2.7.1), or no structure resolves, the walk reads as before. In
  such an ORU the second OBR's `ORC absent` conditions hold, so its order numbers (OBR-2,
  OBR-3) are checked as the version's conditions say, and under `HL7Locale.auLocalisation` its
  OBR-16 must carry the ordering provider (p 223). (#68)

### Fixed

- **The Australian localisation article** listed the ADRM's "If both, ORC-12 Ordering provider
  and OBR-16 Ordering Provider are valued, then both must contain the same value" (p 223) as not
  checked. The base ORC and OBR pairing already checks it, in every locale on v2.3 to v2.8.2,
  comparing the whole field: `pairedFieldMismatch` for item 00226, an error. The article now
  says so. (#68)

## [3.42.0]

### Added

- `CharacterEncoding.decode(_:)`, `encode(_:)` and `encodes(_:)` are public, their behaviour
  unchanged: message bytes as text in MSH-18's character set and back (ISO 8859-1 byte for
  byte), and whether a character can be written, the rule `Message.set(_:at:)`, the parser
  and the validator apply. An editor can convert and refuse a
  typed character as the package does. (#66)

### Changed

- **Output changes of `Anonymiser` and `HL7v2KitAnonymise`.** Coverage follows the field's data
  type: every field the message's version types as CX, DLN, CK, XPN, XAD, XTN, XCN, PPN, CNN,
  EI, EIP, PLN, AUI or NDL is replaced by that type's rule, in every segment the version
  defines, not only in the 27 segments listed before, and the fields a type reaches on some
  versions only (CTD-7, PRA-6, RXA-10, RXO-14, FT1-2, CER-12) on every version. On v2.9.1 that is
  250 more fields replaced in 78 segments (ACC, CTD, FT1, IN3, RXA, SCH, STF and others), among
  them the diagnosis, procedure, document and referral identifiers (DG1-20, PR1-19, TXA-12,
  RF1-6 and their parents) that were kept. The
  hand-listed fields stay covered and write what they wrote. A short list of fields whose type
  identifies but which name something other than a person or a person's records is kept, each
  with its reason (MSH-21, the message profile; equipment, inventory, vendors, a sponsor's
  study, contracts, a product's lot). Organisations and locations (XON, PL, HD), free text,
  event dates and codes pass as before. Under a key, values stay linked: a newly covered field
  maps as the same value does elsewhere. (#67)
- OBX-5 is anonymised by the type its OBX-2 names: a name, identifier, address, phone or
  provider (XPN, CX, XAD, XTN, XCN and the rest above, and the older PN, CN, AD and TN) takes
  that type's rule, and a family name (FN) or street address (SAD) becomes `[REDACTED]`, where
  only text and encapsulated data were replaced before. An OBX-2 in lower case or padded with
  blanks is read too, for free text as well: a padded `TX ` let OBX-5 pass before. (#67)
- The HL7 null `""` in a covered field stays the null; it was replaced by a synthetic value
  everywhere but in dates. (#67)

### Fixed

- `Anonymiser` and `HL7v2KitAnonymise` wrote OBR-32 to OBR-35's replacement provider as
  `id^family^given`, across the NDL's start and end date/time (v2.5.1 to v2.8.2) and the v2.3
  and v2.4 CM's dates. Where the provider is held in component 1 with dates after it, it is now
  written there and the dates and point of care are kept; a value written as an XCN is still
  replaced as one, on every version. Under a key it maps as the same provider in OBR-16 does.
  (#67)

## [3.41.0]

### Added

- `ValidationOptions.auMessagingService`: the caller asserts that the message is sent by a
  messaging service. Under the AU locale PV1-9 is then required in an ORU ("Field is required
  for addressing when messages are to be sent by a messaging service", ADRM 2021.1 p 76).
  `false` by default; not an init parameter. (#65)

### Changed

- **Validation output changes under `HL7Locale.auLocalisation`.** Cells of the ADRM 2021.1
  attribute tables the profile did not enforce are now checked (#65):
  - PV1-1 is required in ORM, ORU and REF ("PV1-1 is required in the Australian context",
    p 76), and RF1-1 and RF1-7 in REF and RRI (the RF1 table prints R, p 326; "RF1-7 Effective
    Date required", p 480): an error when missing, citing `ADRM-prose:P-14` to `P-16`.
  - A valued OBR-5 or OBR-6 is a warning in every ADRM message that carries OBR: both are
    printed X, struck through and deprecated (pp 207, 209, 213), cited `ADRM-prose:P-17`.
  - Cells printed C are required where the ADRM's printed condition holds, an error when
    missing: PV1-9 in an ORU on `auMessagingService` (p 76, `P-18`); PV1-10 for trigger events
    A01, A02, A05, A14 and A15 (p 80, `P-19`); OBR-1 when more than one OBR is sent (p 210,
    `P-20`); OBR-16 when the associated ORC-12 is empty or an ORU has no ORC for the OBR, and
    ORC-12 when the associated OBR-16 is empty, in ORM and ORU (p 223, `P-21`); PRD-2 on the
    PRD with PRD-1 `IR` in a REF (p 331, `P-22`). The usage read gives R from the printed
    condition where it holds, and the table's C elsewhere.
  - Over the fixtures validated under the AU locale (the issue-message and batch baselines,
    which run every fixture under it), PV1-10 is reported on the international ADT A01
    messages that leave it empty, and OBR-16 and ORC-12 on the international ORU messages that
    carry neither. The Getting Started sample draws one more error (OBR-16, an ORU with no ORC).
  - The base v2.4 requirement on OBR-29 for a child order (ORC-1 `CH`, ORC-8 empty) is lifted
    in ORM, ORU and REF, since the ADRM does not use the field (p 229); a valued OBR-29 still
    draws its warning, and ORC-8 keeps its requirement (pp 286-287). A child order without either
    parent field now draws one finding (ORC-8), not two.
  - OBX-5 may hold up to 16 MB (p 235), read as 16,777,216 characters (HL7au:000019, p 439);
    a longer value draws `fieldLengthOutOfRange` at `fieldLengthSeverity`.
  - Where the ADRM varies a field's code from v2.4's, the message version's "deprecated (B)" or
    "not supported (X)" warning gives way in the ADRM's messages: a valued PV1-9 (printed C,
    p 76) draws none, OBR-5 and OBR-6 draw the profile's warning alone, and OBR-16 and ORC-12
    on v2.7.1 and later (deprecated there; the ADRM requires one of them, p 223) draw no
    deprecation warning. Where the ADRM repeats v2.4's code, and in messages it does not cover,
    the version's warning stands.
  - The usage read reads groups as the validator does. PV1-9 reads C in the read, which
    evaluates with the default options and cannot see `auMessagingService`.
  - ORC-8 and PV2-39 are ruled out against the print (the ADRM's own ORC-8 definition keeps
    the base rule; PV2-39 prints no code), and OBR-16 / ORC-12 "both must contain the same
    value" (p 223) is documented as not yet checked.
  - The read of PV1-1, RF1-1 and RF1-7 is unchanged: the table's cell and page.
  - The three referral fixtures now carry an RF1-7 Effective Date.

## [3.40.0]

### Added

- `LocaleFieldUsage.Statement.revision`: the revision Appendix 5 prints after a revised
  statement's number, 2 for HL7au:000041 (r2) and 3 for HL7au:00104.7.0 (r3), `nil` otherwise.
  `id`, `page`, `text` and `citation` are unchanged. (#64)

## [3.39.0]

### Added

- `SegmentTerminator` and `Message.segmentTerminators`: the terminator that ended each segment
  as the parser read it, one per segment (`\r`, `\n` or `\r\n` under `.lenient`, mixed ones
  too; with none after the last segment, its entry repeats the one before). A message built in
  code has none, and the list takes no part in equality.
  `Message.serialize(keepingSegmentTerminators:)` writes them back, so a message read from a
  file with `\n` or `\r\n` line ends and edited comes back with its own; `serialize()` still
  writes `\r`. Blank lines and a byte-order mark are not kept. (#63)

## [3.38.0]

### Added

- `Parser.messageRanges(inCarried:options:)` and `CarriedTextOptions`. With
  `.framingBytesInValues` an MLLP byte ends a message only where a frame can end: an end byte
  (0x1C) before a line break, a start byte, a message start or the end of the input, and a start byte (0x0B)
  never, though it ends its line straight before a message start and is stepped over at the
  start of a line. A framing byte inside a value, such as a soft line break pasted into OBX-5,
  then stays in its message, as `parse` reads it. With no option the call gives the ranges
  `messageRanges(inCarried:)` gives, and that call is unchanged. (#61)
- `CarriedTextOptions.indentedMessageStarts`: spaces and tabs may stand before a message start
  or a batch envelope line, as in text copied from an email, a ticket or a log. The range
  begins at the `M` of `MSH`, and an indented envelope line falls in no range. It combines with
  `.framingBytesInValues`. (#56)
- `Segment.wireText(encoding:)` and `Segment.wireText(field:repetition:encoding:)`: the encoded
  text of a segment in hand, and of a field or one repetition of it, as `serialize()` writes
  it, escapes kept, under the encoding characters given, with no scan of a message. For every
  field and repetition of every valid fixture they give what `Message.wireText(at:)` gives for
  its path, and that call now uses them, apart from MSH-1 and MSH-2, which it reads as in
  3.37.0. (#62)
- `HL7Table.rows` and `HL7Table.Row`: a table's rows, values and patterns together, in
  printed order, each marked as a value or a pattern. Table 0203's `NNxxx` stands where each
  version prints it (after NH, NI or NIIP; after NIIP in the localisation's table, p. 306), and
  Table 0141's three range rows keep their order. The table JSON gives each pattern row its
  `position`; `entries` and `patterns` are unchanged. A table's equality includes where its
  pattern rows stand. (#58)
- The parts of a usage's source, beside `LocaleFieldUsage.citation`, which is unchanged:
  `page`, `section` (the attribute table, such as `"MSH attribute table"`, or the ADRM's
  Appendix 5) and `statements`, each a `LocaleFieldUsage.Statement` with its published number,
  its page and its text as the ADRM prints it. The eight usage statements of the AU profile
  carry them, read from the ADRM 2021.1: OBR-24 gives HL7au:000032 (p 443) in a result and
  000032.2 (p 444) in a referral, each statement scoped to its message, and PID-1's has no
  number, since it is the package's reading of a footnote (p 61). The documentation says what `(r2)`, `(r3)` and `000032 / 000032.2` mean.
  (#60)
- `DataTypeGrammarTable.effectiveDataType(in:field:repetition:version:)`: the data type a field
  is read as, as the validator reads it. Its printed type, or for a field printed as varying
  the type its governing field names: OBX-5 by OBX-2, and each repetition of MFE-4 and MFA-5
  by the same repetition of MFE-5 and MFA-6 (v2.5.1 sections 8.5.2.4 and 8.5.3.5). A code
  counts when the version defines the type, in its Table 0440 or, on v2.3 and v2.3.1, Table
  0125: Table 0355 may be extended locally with HL7 data types, and v2.7.1's Table 0125 omits
  CSU. `nil` where no type resolves, including RDT-1, OMC-9 on v2.8.2 and MFE-4 on v2.3,
  which no field of their segment types. `grammar(_:version:)` gives the components of the
  type returned. (#57)

### Changed

- **Validation output changes.** Every type-keyed check reads a field printed as varying as
  the type its governing field names. The length, format and component-table checks already
  read OBX-5 so; the required and conditional component checks read the placeholder, which
  has no components, and now read the type too. MFE-4 and MFA-5 are read repetition by
  repetition. A finding's message names that type. Over the printed spec examples this adds
  12 findings under the default options, ED.2, ED.4 and ED.5 of an OBX-5 typed ED that holds
  a bare string (one Chapter 5 example, v2.7.1 to v2.9.1). Under the conformance tier it adds
  162: a CD value's unit coding system (CSU.4 and its OID, CSU.15) and a CWE's coding system
  in OBX-5, and CWE.7 Coding System Version ID in MFE-4 and MFA-5. The CF and CSU version-ID
  rules, which no field reached before, now reach an OBX-5 CF or CSU value; no printed example
  sends one. Under the AU locale, a profile requirement on OBX-5 that yields to the base check
  now yields, since that check reports it. (#57)
- CI builds and tests on macOS 27 alone (the `macos-current` runner, Xcode 27.1); the macOS 26
  runner is retired, and the performance budgets no longer need a guard to skip it. The
  declared macOS 12 minimum is unchanged. No API or behaviour changes. (#59)

### Fixed

- Under the AU locale, the finding for an ORU whose OBR-24 is outside Table 0074 cites
  HL7au:000032 on Appendix 5 p. 443, where the ADRM prints it; it said p. 444, the page of
  000032.2. (#60)

## [3.37.0]

### Added

- A public read of a field's usage under a locale. `HL7Locale.fieldUsage(segment:field:)`
  returns the usage the localisation's own segment attribute table prints for a field, with
  its page; `HL7Locale.fieldUsage(at:in:)` also applies a usage statement of the profile that
  holds for the given message, so a field the validator reports as profile-required reads as
  required (MSH-6 is O in the ADRM's table and required in an ORM). A statement that a field
  should not be valued is not a usage and is not applied. New public types `FieldUsage` (R, RE, O, C, CE, X and B) and `LocaleFieldUsage`. The
  ADRM 2021.1 prints its 23 attribute tables (397 rows) with the v2.4 OPT column: its fields
  carry R, O, C, B and X, and none carries RE or CE. Read-only: validation is unchanged. (#34)

## [3.36.0]

### Added

- `Message.indexOfSegment(at:)`: the index in `segments` of the segment a path names, by the
  rule of `segment(at:)` (the occurrence the path gives, or the first), so a caller that needs
  the position need not repeat the scan. It counts from 0; a path's `segmentIndex` counts
  occurrences of one segment ID from 1. (#48)
- `IssueLocation`'s initialiser that names a repetition defaults `componentIndex` and
  `subcomponentIndex` to nil, so `IssueLocation(segmentID:segmentIndex:fieldIndex:repetitionIndex:)`
  is a whole call. Existing calls to either initialiser compile as before. (#50)
- `Message.msh12Reading` and `Version.MSH12Reading`: how the message's own MSH-12 names its
  version (empty, a modelled version, or content from which none resolves, with VID.1 as
  rendered), known as soon as the message is parsed. It is the reading issue 1007 is raised
  from; the issue and its payload are unchanged. `Message.version` alone cannot say whether
  v2.5.1 was declared or fallen back to. (#51)
- `HL7TableRegistry.table(_:resolving:)`: the code table a message of the given version is
  checked against, read under the version's grammar version, so `.v2_7` and `.v2_8` find the
  v2.7.1 and v2.8.2 tables. `table(_:version:)` stays literal and returns nil for those two. (#52)
- `FieldGrammar.tables`: the table numbers a field's attribute table names (its `TBL#` cell,
  as the schemas record it), for a field of any data type. A coded field (`CE`, `CWE`, `CNE`)
  now names its table through the public grammar: PID-10 gives `["0005"]`, where
  `FieldGrammar.table` is nil for it and stays nil. Metadata only: `table` keeps its value and
  the validator checks what it checked before. A `FieldGrammar` initialiser overload takes
  `tables`; equality and hashing of a `FieldGrammar` now include it. (#53)
- `Parser.messageRanges(inCarried:)`: the byte range of each message in pasted or saved
  input that may hold several (a log, captured MLLP traffic, messages one after another).
  The ranges index the input, so each message's bytes are untouched, line endings included.
  A message starts at a line beginning `MSH` and a punctuation character, and ends at the
  next start, at an MLLP start or end byte, or at a batch envelope line; a byte-order mark
  before a message start, MLLP bytes, empty lines around a message, text before the first
  message or after a frame or envelope line, and envelope lines fall in no range. It does not parse; `Parser.wire(fromCarried:)` and `Parser.parse` read such input
  as one message, as before. (#54)

### Documentation

- `Path`: the segment ID is read for its shape alone and is not checked against known
  segments, so a plain word parses as a segment-only path; what a caller taking a path
  beside free text should test.
- `Parser.sourceMap(of:)` and Source Positions: two messages in one `Data` map as `parse`
  reads them, one message with a second `MSH` segment; how to map each on its own.
- `Parser.wire(fromCarried:)`: a line feed inside a value becomes a segment break, so a
  strict read of the result no longer sees it.
- `ComponentGrammar.name`: a type defined by a format line carries that line as the
  component's name (`TS.1` on v2.3 to v2.4), as printed. (#55)

### Changed

- Typed throws on the remaining single-error calls: `Message.set(_:at:)`, `clear(at:)` and
  `insertRepetition(_:at:)` are `throws(MessageEditError)`; `MessageBuilder.build()` and
  `MessageBuilder.acknowledgment(to:code:messageControlID:dateTime:)` are
  `throws(BuilderError)`. Each threw only that error before, so what a call does is
  unchanged, and a `do`/`catch` around one needs no general `catch`. A
  `catch let error as MessageEditError` (or `as BuilderError`) now warns that the cast always
  succeeds: a build that treats warnings as errors must remove the cast and any general
  `catch` after it. (#49)

## [3.35.0]

### Added

- A path may name a segment alone: `Path("PID")` and `Path("OBX[3]")` parse, with
  `Path.isSegmentOnly` true and `field` 0, and print back as written.
  `Path(segmentID:segmentIndex:)` builds one, and `Message.segment(at:)` returns the segment a
  path names, with or without a field. Such a path holds no value: the path subscript gives nil
  and an edit throws `MessageEditError.invalidPath`. Both forms threw `PathError` before. (#46)
- `Message.wireText(at:)`: the text the serialiser writes for the field, repetition, component
  or subcomponent a path names, escapes kept (`A\S\B^C`), so a value with parts can be shown
  or copied as one string that parses back. A field path gives the whole field, every
  repetition. (#47)

### Changed

- `WireLocation.path` gives a segment-only path (`OBX[3]`) for a place that names a segment
  alone. It gave nil in 3.34.0. A change to default output. (#46)

## [3.34.0]

### Added

- `Parser.sourceMap(of:)` returns a `SourceMap`: the byte range in the input of every segment,
  field, repetition, component and subcomponent the parse produces, as written (an escape sequence
  is covered as its wire text, an empty value has an empty range). Offsets count from the first
  byte of the `Data` as given, a byte-order mark included. `WireLocation` names a place, and
  converts from an `IssueLocation` and to a `Path`. `SourceMap.location(at:)` gives the deepest
  value at a byte, a delimiter answering the value that encloses it, and `utf16Range(_:)` converts
  a byte range to UTF-16 offsets of the decoded text. `Parser.parseWithSourceMap(_:)` returns the
  message and its map from one parse. (#37)

### Changed

- **Not additive: Linux is no longer supported and the Swift floor rises.** CI builds and tests on
  macOS only, with Swift 6.4 (Xcode 27.1), and `Package.swift` declares swift-tools-version 6.3,
  which CI does not test; a consumer on an older toolchain, or on Linux, stays on 3.33.0. No API
  change. (#45)
- **Not additive, under `LineTerminatorPolicy.strict` only:** `BatchParser` and
  `StreamingBatchParser` follow the policy. They read `\r\n` and `\n` as segment terminators
  whatever the options said; under `.strict` they now throw
  `ParseError.lineFeedAfterSegmentTerminator(position:)` where `Parser` throws it, and keep any
  other line feed as data. A caller that passed `.strict` to a batch parser and fed it line feed
  endings gets the error; `.lenient`, the default, reads them as before. (#43)

### Fixed

- `DataTypeGrammarTable.grammar(_:version:)` resolves `Version.grammarVersion`, as
  `grammar(segment:field:version:)` does: for `.v2_7` and `.v2_8` it answered nil and now gives
  the v2.7.1 and v2.8.2 component tables. (#44)
- Under `LineTerminatorPolicy.lenient` (the default) every `\n` and `\r\n` ends a segment. The text
  replacement this supersedes missed a line feed directly followed by a character that extends the
  one before it (such as a nonspacing or enclosing mark, some spacing marks, a zero-width
  non-joiner, an emoji skin-tone modifier or a tag character): a lone `\n` there stayed in the
  value, and the `\n` of a `\r\n` stayed at the start of the next segment. `BatchParser` splits
  the same way. A change to default behaviour. (#37)

## [3.33.0]

### Added

- `SegmentGrammarTable.table(for:)` and `grammar(_:version:)`: the segment grammars the validator
  applies to a version, v2.7 and v2.8 included. The `MessageViewer` example calls them instead of
  its own copy of the switch. (#35)
- `SegmentGrammar.name`, the segment's name as its version's print gives it: its Appendix A
  segment list, or the chapter heading where Appendix A is defective. Also
  `init(segmentID:name:version:fields:)`. The 505 schemas that carried the segment ID as their
  description now carry the printed name, and 201 more whose description differed from their
  version's print now match it (76 in wording, 125 in letter case only). In a name taken from
  Appendix A, a trailing "segment" printed in lower case, the generic noun, is not part of the
  name; a capitalised one, as in "General Segment", is. A chapter heading used as the fallback
  loses the "segment" or "Segment" it appends. A `SegmentGrammar`'s equality and hash include its
  name. (#36)
- `Parser.wire(fromCarried:)` for `Data` and `String`: wire form from pasted or saved text (line
  endings, a byte-order mark, blank lines, an MLLP frame). The `MessageViewer` example calls it.
  (#41)
- `IssueLocation.repetitionIndex` and an initialiser that takes it. (#38)
- `Validator.validate(_:isCancelled:)` and `BatchValidator.validate(_:isCancelled:)`: validation
  that asks before each segment (each message, for a batch) whether to stop, and throws
  `CancellationError` when told to. `validate(_:)` is unchanged. (#39)

### Changed

- The 1007 message for an MSH-12 whose version ID is empty quotes MSH-12 as written
  (`MSH-12 '^AUS' is populated but ...`). The code and its payload are unchanged. A change to
  default output. (#42)
- A value-level issue names its repetition, so `pathDescription` and every message that quotes it
  read `PID[1]-3~2.1` where they read `PID[1]-3.1`. Field-level issues are unchanged. An
  `IssueLocation`'s equality and hash include the repetition, so a value-level location no longer
  equals one built with the older initialiser. A change to default output. (#38)
- `Parser.parse`, `BatchParser.parse`, `StreamingBatchParser.feed` and `finish`, and
  `CharacterEncoding.detect(in:)` are `throws(ParseError)`; `Path.init(_:)` is `throws(PathError)`.
  They threw nothing else before. Code that catches generally is unaffected; a
  `catch let error as ParseError` may now warn that the cast always succeeds. ADR-014 records the
  rule. (#40)

### Fixed

- Under `ParserOptions.strict` a message whose segments end in `\n` alone throws
  `lineFeedAfterSegmentTerminator`, as `\r\n` endings do. It was read as a single MSH segment. Three
  shapes throw: a segment that starts with `\n` (`\r\n` endings), a line feed followed by a segment
  ID and the field separator (`\n` endings), and a line feed as the last byte of the input. Any
  other line feed is kept; a value that holds a line feed directly before text shaped like a
  segment ID and the field separator is rejected too. `BatchParser` and `StreamingBatchParser`
  still read `\r\n` and `\n` as terminators under any preset (#43). A change to default behaviour
  under `.strict`. (#33)
- `LICENSE` carries the full Apache License 2.0 text. The earlier copy was abridged: section 3 had
  no patent-termination clause, and sections 7 and 8 lost most of their warranty and liability
  wording. The package was always offered under Apache 2.0; the file now holds all of it.

### Security

- Under a key, a date's shift took only 8 values over every key: it was read from the low bits of
  the FNV-1a seed, which only the low bits of each key byte reach. A few dates moved under one key
  narrowed each original to a handful without the key. A keyed salt is now the seed mixed through
  SplitMix64's step, so every value a keyed anonymiser writes changes once (see Migration). The seed
  handed to `replacingIdentifier`, and with it identifiers matching the FHIR counterpart's, and the
  output of `HL7v2KitAnonymise` are unchanged. The `key:` documentation says the key is a secret.

## [3.32.0]

### Added

- HL7 v2.9 and v2.9.1 as the eighth and ninth versions, each modelled from its own text (ADR-018):
  `Version.v2_9` (`"2.9"`) and `Version.v2_9_1` (`"2.9.1"`), with `HL7TableRegistry.v2_9`,
  `HL7TableRegistry.v2_9_1`, `SegmentGrammarTable.v2_9` and `SegmentGrammarTable.v2_9_1`. v2.9 is
  read from the December 2019 chapters with the technical correction of January 2021, v2.9.1 from
  ANSI/HL7 V2.9.1-2024. From the extractors: v2.9 has 187 segments, 789 code tables (5,588 rows),
  71 datatypes, and 196 message structures modelled with 74 registered; v2.9.1 has 190, 799
  (5,675 rows), 71, 196 and 74 (#26 to #31).
- Typed segments `CTR`, `DEV`, `DST`, `OH1`, `OH2`, `OH3` and `OH4` (v2.9 and v2.9.1) and `GSC`,
  `GSP` and `GSR` (v2.9.1), 198 in all, and accessors for the fields the two versions add to
  existing segments (#28, #31).
- On v2.9, the HL7 CTO's correction of 29 March 2021: in any structure holding PID, ARV directly
  follows MSA, or MSH when there is no MSA, and a body ARV draws a structure finding. v2.9.1 keeps
  ARV where its print puts it (#29, #31).
- Table 0953 on v2.9 and v2.9.1, which prints no rows, takes the 140 codes of the value set the
  print names: MSH-27, ARV-8, BHS-16 and FHS-16 draw `valueNotInTable` for a tuple naming `HL70953`
  (on v2.9.1 also by the table's OID) or a first tuple naming no coding system (#30, #31).
- The anonymiser covers GSP, GSR and GSC: every field but the set ID, the action code, GSR-8 (the
  acquisition date, an event date, kept as the others are) and GSC's context and evidence, a coded
  value becoming `[REDACTED]` whole, its coding system included. A date range moves both ends by one
  shift at the coarser end's precision, so it keeps its order. Library and tool alike (#31, #32).

### Changed

- A message whose MSH-12 declares `2.9` or `2.9.1` is validated against its own version, where it
  fell back to v2.5.1 with `versionNotRecognised`; `ParserOptions.strict` no longer throws
  `unsupportedVersion` for it (#28, #31).
- On v2.9 and v2.9.1, as their prints read: Table 0104 is closed (it stays open on v2.3 to v2.8.2);
  a value comparison ignores trailing blanks, by ST's own sentence, and a length still counts them;
  RXA-4 is optional ("If null ... is assumed"); 26 fields whose own words open a table carry
  `tableOpen`, nine of them `ID` fields; Tables 0291 and 0391 are open (#30, #31).
- A profile's grammar extension only adds a field the version lacks. Under the AU locale on v2.9
  and v2.9.1 the version's own MSH-27, its MSH-26 condition and Table 0953 stand, with the ADRM's
  LEN 250 and CWE rules on top. No earlier version's output changes (#30).
- `RTB_K13` and `RDY_K15` take any query event but a Z event or none, on v2.4 to v2.9.1, as CH05
  allows ("may specify a unique trigger event value"), so `RTB^K42^RTB_K13` is matched where it drew
  `messageStructureMismatch`, and a bare `RTB^K42` with a bad body now draws structure findings,
  errors under `.strict`. `QBP_Q11`, `QBP_Q13`, `QBP_Q15` and `RSP_K11` list no events on v2.4 to
  v2.8.2, as on v2.9 (#31).
- The anonymiser moves a date of month precision by one to four whole months, from the same salt or
  key as the week shift, keeping its precision and offset; a year is kept, as before, and a year or
  month with an offset (`2021+1000`) is read as such. Under the same key or salt, every valid date
  of day precision or finer outside a mixed-precision range comes out as in 3.31.0 (#31).
- Under the AU locale, ORR^O02 and OSR^Q06 take OBR alone after ORC, as the ADRM prints them
  (pp 280 to 281): an RXO, ODS or ODT in OBR's place, accepted before, draws HL7au:00060.1, as RQD
  and RQ1 do. ORM^O01 keeps the p 280 replacement for medication and diet orders, and HL7au:00060.1
  has no residual left (#32).
- The citation text of ADRM-prose:P-13 and of the ORR_O02, OSR_Q06 and REF_I12 profile structures no longer names
  who made the decision it cites; the decision and ruling references stay (#32).

### Fixed

- Released versions read again against their prints (#31). A lone `""` in a data field, or `""^`,
  draws no component finding on v2.3 to v2.8.2, as on v2.9; message-control segments keep theirs.
  A delete segment draws no field-level finding: from v2.6, `""` first and every other field empty
  or `""`; on v2.3 to v2.5.1, `""` in every field the segment defines. Table 0391 is open on v2.6,
  v2.7.1 and v2.8.2, RXV-2 and RXV-7 on v2.8.2, and Table 0291 admits a private subtype beginning
  with `Z` on v2.3 to v2.5.1. Over the printed examples, error rows fall from 7,431 to 7,419.
- Under the AU locale, the profile's component rules skip a lone `""`, as the base grammar does;
  a rule on the field's own value still reads it. Over every field of every v2.4 segment but MSH,
  under nine message types, AU errors fall from 2,469 to 68 (#31).
- `""^` is the HL7 null to the prohibitions, as `""` is, on every version: with OBX-11 = `O` it no
  longer draws `conditionalFieldProhibited` at OBX-2 (v2.3.1 to v2.8.2) or OBX-5 (v2.3.1 to
  v2.9.1), and under the AU locale it no longer draws ADRM-prose:P-11 (OBR-26), P-12 (ORC-24),
  P-13 (OBR-29) or HL7au:00060.4 at OBX-2. A value beside the null (`""^X`, `""~X`) still draws
  each. On a message-control segment a prohibition reads `""` as a value; no shipped rule is
  affected. ADRM-prose:P-12 cites p. 344, which changes the text of every P-12 issue (#31).
- `anyRepeat(X) != v` judges populated repetitions only, as `not in` does, so an empty repetition
  no longer satisfies it: on v2.9 and 2.9.1 an OBX-5 of `""~` draws neither OBX-2's
  `conditionalFieldMissing` nor OBX-32's `conditionalFieldProhibited`, as `""` draws neither (#32).
- IPR-8 (v2.6 to v2.9.1) and DON-3 to DON-33 less DON-9 to DON-11 (v2.8.2 to v2.9.1) follow their
  definitions, though the tables print `R`. `ADJ`, `ADJSUB`, `ADJZER` and `PAID` require IPR-8
  (`conditionalFieldMissing`) and `REJECT` prohibits it (`conditionalFieldProhibited`); `ACK`,
  `PEND` and `PRED` decide neither. The 28 DON fields are required on a DPR alone, as DON-1 and
  DON-2 are on v2.9 and v2.9.1, and draw `conditionalFieldMissing` there; a DEL or RSP^K34
  sending DON-9 to DON-11 alone draws none. On a DPR, 19 of them need another field to show their
  fact: the needle (DON-3 to DON-6, DON-8, DON-22), blood drawn (DON-23, DON-24), an interruption
  (DON-13), a phlebotomy issue (DON-14), an intended recipient (DON-16 to DON-20), an aphaeresis
  machine (DON-25, DON-26) or a tube collected (DON-31); DON-15 is never required, so a walk-out
  need not send what never happened (#32).
- On v2.9 and v2.9.1 the participation groups of PGL_PC6, PPR_PC1, PPP_PCB and PPG_PCG take ROL,
  printed with status B, as optional: a group sending PRT alone, as CH12's examples do, no longer
  draws `messageStructureSegmentUnexpected` for PRT, and ROL alone still draws PRT missing (#32).
- `RTB_K13` takes MSA as optional on v2.4 to v2.9.1: CH05 prints its deferred response with no
  MSA, under the same MSH-9 as the immediate one, so it no longer draws
  `messageStructureSegmentMissing`. Only the query's RCP-1 tells the modes apart, so an immediate
  response without MSA passes too (#32).
- `IHI` is out of the AU Table 0363, which never printed it: a Referral's PRD-7.2 `IHI` needs `VDI`
  at PRD-7.3, and under `auAssigningAuthorityTable` draws HL7au:00104.7.2.1 unless listed in
  `localTableExtensions["0363"]` (#31).

### Security

- The anonymiser replaced no date given only to the month, so a month of birth passed through in
  clear; it now moves (see Changed). A date repetition now moves only in the shape its type
  defines, under the tool and under a key: component 1 a valid DTM and, on a TS (v2.3 to v2.5.1),
  TS.2 empty or one of its six codes, which is kept. Any other repetition becomes `[REDACTED]` whole,
  at any length. 3.31.0 kept a value under eight characters in clear, read a longer one as a date
  from its first eight characters, keeping the rest, so `1980-06-15` became `1979121515` with the
  day of birth kept, and read only component 1's first subcomponent, so `19800615&1200` and
  `^19800615` passed unchanged and `19800615^19800615` kept its second copy. A range (GSP-6, GSR-9,
  GSC-5) becomes `[REDACTED]` whole when an end is not a DTM, `""` or empty, or when it holds a third
  component. The HL7 null `""` is kept (#31, #32).
- The anonymiser passed PRT, ROL and DEV through unchanged, so the people, organisations, places
  and devices they carry reached its output in clear, on v2.9 and v2.9.1 the ordering provider and
  a device's UDI and serial number among them. It now replaces every field of the three but the
  action code, the coded fields and the dates, each by the rule its type takes elsewhere: the
  person as a provider, the address and phone as in PID, and the instance, device, donation and
  contact identifiers as an EI's identifier, its other components kept, so DEV-2 still matches
  PRT-10. The organisation, the location and a device's lot, serial number and product names
  become `[REDACTED]` whole. The dates are event dates and are kept, as MSH-7, ORC-9 and OBR-7
  are: the tool moves every date of a file by one shift, so a moved event date beside the same
  instant in clear would give the shift away. The organisations and locations outside these three
  pass through, but for the employers and the place of worship (next entry). Library and tool alike
  (#32).
- The anonymiser passed through the fields of its segments whose types it replaces elsewhere, and
  MRG, SPM and IN2 whole, so a patient-linked identifier or a person's name, address or phone could
  reach its output in clear: the visit, pre-admit and alternate visit numbers (PV1-5, PV1-19,
  PV1-50), the order and specimen numbers, a merge's prior patient identifiers and name (MRG), the
  insured's social security, Medicare and employee numbers and mother's maiden name (IN2), the
  call-back phones, and providers such as ORC-19, OBX-25, IN1-30, NTE-5 and EVN-5. Each such field
  now takes the rule its type takes elsewhere: a CX, or an identifier held as text, as PID-3; an XCN
  as ORC-12; an XPN, XAD or XTN as in PID; an EI as PRT-10; an EIP as two EIs; an HD as MSH-4.
  Linked values map alike: a parent or specimen reference (OBR-29, ORC-8, OBX-33) names what the
  same number becomes, at every repetition; MRG-1 matches PID-3, and TXA-14 matches ORC-2, under
  the tool only at the same repetition. The patient's place of worship (PD1-14), an employer that
  is an organisation (NK1-13, IN1-11, GT1-51, IN2-70), a military unit and station (IN2-12,
  IN2-13), the county (PID-12), the pre-admission certification (IN1-28) and the referral's contact
  (RF1-21) become `[REDACTED]` whole. Of EVN, DG1, PR1, PV2, TXA, RF1 and PRD, the providers, RF1's
  source and the order numbers TXA-14 and TXA-15 are covered; their unlinked identifiers (DG1-20,
  PR1-19, TXA-12, RF1-6 and the like) pass through. Every other segment, Z-segments included,
  passes through unchanged; ACC, CTD, FT1, IN3, RXA, RXO, SCH and STF are among those that carry
  identifiers.
  Library and tool alike (#32).

## [3.31.0]

### Added

- `IssueCode.escapeSequenceUndefined` (3007) and `ValidationOptions.escapeSequenceSeverity` (a warning
  in default and strict, off in lenient): a run between two escape characters that the message's
  version does not define, or an escape character with no closing one (v2.5.1 section 2.7; v2.3 and
  v2.3.1 section 2.9, v2.4 section 2.10), once per value. `\P\` is defined from v2.7.1, and is
  reported only when MSH-12 names a modelled version that lacks it (`2.9` and `2.8.1` draw nothing
  for it). `\.sp+3\`, as the print writes it, is defined: `.sp` takes an optional plus sign. A
  message carrying an undefined escape now draws the warning by default (#20).
- `SegmentGrammar.conditionIssues()` and `ConditionIssue`: each atom of a grammar's field conditions
  (`condition`, `prohibitedWhen`, `additionalProhibitions`) that the condition language cannot read,
  with its field, source and reason. Such an atom never fires; run it on a `ZSegmentGrammar`'s grammar
  when building one. Validation is unchanged (#21).

### Changed

- A populated withdrawn (`W`) field of a caller-supplied Z-segment grammar is reported as "marked
  withdrawn (W) by its caller-supplied grammar", not "withdrawn from the standard (W)"; the code
  (`fieldNotSupported`) and severity are unchanged (#21).
- CI runs the fuzz suite on Linux (`RUN_FUZZ_TESTS=1`, a fixed seed, about 15 seconds) and the
  performance budgets in a release build on the current macOS runner. A macOS step builds
  `HL7v2KitAnonymise` and checks that it exits 1, writing no file, on a message declared `ASCII`
  that holds byte E9 (`scripts/check-anonymiser-byte-path.sh`), a regression guard for the binary
  linked at the macOS floor. `HL7v2KitAnonymise`'s error lines are now covered by tests (#22).
- The segment-line rules also change these: a path read on a field-less line returns nil where it
  returned `""` (`message["PID-1"]` on a bare `PID`), and `PID` and `PID|` no longer compare equal;
  with `allowUnknownSegments: false`, `MSHX|1|2` throws `unknownSegment`; a `BTSX|1` line with no
  open message makes `BatchParser.parse` throw `missingMSH`, as any stray line does; a BHS or FHS
  built in code holding only its placeholder is written as its ID alone, and a segment built in
  code with ID `MSHX` is no longer written as a separator segment; `HL7v2KitAnonymise` refuses
  `A|B|c` and `MSHX|1|2` with exit 1 and no output (#19).
- Parsing is faster: `Parser` splits each segment into fields, repetitions, components and
  subcomponents over slices of its line, where it copied the line to an array of characters and
  every level to a new string, and it copies each line once. Against 3.30.0 (release build, median
  of five, `Parser.parse(_: Data)`): a 2 MB ORU^R01 (400 TX OBX) parses in 0.118 s, from 0.261 s,
  55 percent faster; a 292-byte ADT gains 39 percent (500 parses in 0.021 s, from 0.034 s); 2 MB of
  UTF-8 emoji text gains 33 percent (0.169 s from 0.250 s); and 2 MB of ISO 8859-1 text gains 35
  percent (0.425 s from 0.649 s). No message class is slower than 3.30.0. Parsed values, the wire
  text kept for escaped values, and serialised output are unchanged (#24).

### Fixed

- A segment line with no field separator keeps no field and is written back as its ID alone, so
  `ZZZ`, `ZABC` and a bare `BHS` or `FHS` come back as written instead of as `ZZZ|` or `BHS|^~\&`.
  MSH is still always written with MSH-1 and MSH-2 (#19).
- A segment ID is the text before the first field separator, so `A|B|c` has ID `A` (1014) and
  comes back as written, where 3.30.0 read ID `A|B`. With a letter or digit as the field separator
  the ID is the first three characters when the line is three characters long or its fourth is the
  separator, so under `X` a bare `TXA` has ID `TXA` rather than `T` (v2.5.1 sections 2.5.2 and
  2.5.4) (#19).
- A later line starting `MSH` is a message header only when its fourth character is the message's
  field separator: `MSHX|1|2` is a segment with ID `MSHX` (1014) and comes back as written, instead
  of a second MSH with the `X` dropped (#19).
- `BatchParser` and `StreamingBatchParser` read a line starting `BTS` or `FTS` as a trailer only when
  it is that ID alone or its fourth character is the field separator of the last MSH, the last BHS
  or the last FHS read (`|` before any), so an envelope that uses a separator other than its
  messages' still has its trailers. `BTSX|1` and `FTSX|1` stay in the open message, where
  `BatchParser` closed the batch or file at them and `StreamingBatchParser` discarded them (#19).
  `StreamingBatchParser` compares one byte, so a multi-byte UTF-8 separator matches on its lead byte.
- An FHS or BHS whose fifth encoding character (the v2.7+ truncation character) repeats one of the
  four is reported as `batchEnvelopeMalformed` (1013) and read with the message's delimiters, as a
  repeat in MSH-2 already throws `invalidMSH` (#19).
- The Escape Sequences article dated the truncation escape `\P\` from v2.7; it is defined from v2.7.1
  (v2.7.1 section 2.5.5.2; v2.8.2 sections 2.7.1 and 2.7.2) (#20).
- The test target builds and runs on Swift 6.0: closures inside `@Test(arguments:)`, which crash the
  6.0 compiler, are hoisted into static properties, a throwing operand inside `#expect` is bound
  first, and the one exit test is compiled only from Swift 6.2. `scripts/ci-rehearsal.sh` gains a
  `test-linux-swift60` job that builds and runs the tests in `swift:6.0-jammy` (`--skip-swift60`
  leaves it out) (#23).
- On Swift 6.0 on Linux, a message declared ISO 8859-1 (`8859/1`) was misread and misserialised:
  swift-corelibs-foundation 6.0 returns `nil` when converting ISO Latin 1 text or bytes that hold
  a CR, so MSH-18 was never detected and a Latin-1 message serialised as UTF-8. The parser and the
  serialiser now convert ISO 8859-1 themselves, on every platform (#23).
- A delimiter now matches only its own spelling. Swift compares characters by canonical equivalence,
  so with `e` U+0301 as the field separator, U+00E9 in a value split the field and came back as
  `e` U+0301, and U+212A under a `K` separator and U+037E under `;` did the same. Values keep such
  text, the escape checks and encoded length read it as text, and `|^~\&` have no other spelling,
  so messages using them are unchanged. An MSH-2 that holds a delimiter in two spellings is still
  refused (#25).

## [3.30.0]

### Added

- `IssueCode.segmentIDMalformed` (1014, an error): a segment ID that is not three characters (v2.5.1
  section 2.5.2), in a parsed message or one built in code (#11).

### Fixed

- A segment ID whose fourth character is not the field separator is read up to the first field
  separator, so `ZABC|1` comes back as written rather than as `ZAB|C|1`, `AB|x` no longer comes back
  as `AB||x`, and `PIDX|1` is no longer read as a PID with PID-1 `X` (#11).
- `Anonymiser.anonymise(_:)` returns the segments it rewrites typed, so `firstSegment(PID.self)`
  reads its output without a re-parse, and the output equals its own parse; the serialised output is
  unchanged (#12).
- `HL7v2KitAnonymise` exits 1 with one line on standard error when it fails (a usage error, an
  unreadable file, a parse failure), instead of trapping with exit 133 (#18).
- An MSH-18 of `""` (the HL7 null), or a first repetition of `""`, reads as UTF-8 like an empty one,
  on both parse paths and through the MSH-18 edit, so setting MSH-18 to `""` no longer throws (#17).
  This extends the documented departure from v2.5.1 section 2.15.9.18, which reads an unvalued
  MSH-18 as 7-bit ASCII.
- `HL7v2KitAnonymise` refuses (exit 1) a message holding a segment whose ID is not three characters,
  which it would otherwise pass through unscrubbed now that such a line is no longer read as a typed
  segment.

## [3.29.0]

### Fixed

- A repeated MSH-18 parses: its first repetition names the message's character set, and later
  repetitions are kept (v2.5.1 section 2.15.9.18). It threw `unsupportedCharacterEncoding`. An
  edit to MSH-18 reads it the same way, and under the AU locale each repetition is checked (#15).
- Text the declared MSH-18 cannot encode (an `é` under `ASCII`) is refused:
  `Parser.parse(_:)` and `BatchParser.parse(_:)` given a `String` throw
  `unsupportedCharacterEncoding`, as do both given bytes declared ASCII that hold a byte above
  0x7F, on every platform (Foundation accepted such bytes in a binary linked against an older
  SDK). `BatchParser.parse(_:)` given bytes now also throws for a later message whose text its
  own MSH-18 cannot encode (a batch is decoded under the first message's character set). Such
  input parsed, and `serialize()` then wrote the whole message as UTF-8 (#16).
- MSH-18 is found when segments end in `\r\n` (accepted by the default line-terminator
  policy); a CRLF message whose MSH ends at MSH-18, or a CRLF batch that opens with FHS and
  BHS, was read with the wrong character set or refused.

### Added

- `IssueCode.characterNotEncodable(declared:)` (3006): a field of a message built in code holds a
  character its character set cannot encode, so `serialize()` would write the whole message as
  UTF-8. An error in every preset (#16).

## [3.28.0]

### Fixed

- A parsed value is written back exactly as it was read, escapes included: wire
  `C:\E\Users\E\me` no longer comes back as `C:\Users\me`, and non-canonical or invalid escapes
  (`\X0D\\X0A\`, `\X41\`, `\XZZ\`) are no longer rewritten. Values that decode alike still
  compare equal.
- Under the AU locale the escape prohibition (`\X..\`, `\C..\`, `\M..\`) reads escapes as they
  were sent in a parsed message: escaped text such as `\E\C2842\E\` is no longer reported, and a hex escape of a
  printable character (`\XC3A9\`) now is.

### Changed

- Field length counts a non-canonical escape as written: `\X41\` counts 3 characters, not 1
  (v2.8.2 section 2.7).
- A value built in code or set by an edit writes a `\…\` run as an escape only when the
  standard defines it (`\H\`, `\N\`, `\P\`, `\Z..\`, `\Cxxyy\`, `\Mxxyy(zz)\` and the
  formatting commands); any other run is text, so `C:\Users\me` is written `C:\E\Users\E\me`,
  and a body such as `\Q\` or a malformed `\C28\` is escaped. `\P\` is copied on every
  version because the encoder cannot see the message's version; the truncation escape is
  defined from v2.7. The rule also applies to a parsed value whose wire text cannot be used
  (a raw control character, a copy into a message with other delimiters or another escape
  character).

## [3.27.0]

### Added

- `ValidationOptions.zSegmentGrammars`: a caller-supplied `ZSegmentGrammar` for a Z-segment,
  optionally only for some sending applications (MSH-3.1), is applied by the validator like any
  segment grammar (its LEN cells read in the grammar's declared version), and `zSegmentPolicy`
  no longer applies to that segment. The package ships no Z-segment grammar; parsing is
  unchanged.
- Under the AU locale, MSH-27 Security Handling Instructions, which ADRM 2021 pre-adopts from
  v2.9, is validated as CWE, optional and repeating, LEN 250 (MSH attribute table p. 38). In
  orders, results and referrals the AU CWE rules (HL7au:00044.6) now reach it, as they reach
  every CWE field there. v2.3 defines no CWE, so there the field's length and the AU CWE rules
  are checked but its components are not.

## [3.26.0]

### Added

- Path-addressed editing: `Message.set(_:at:)`, `clear(at:)` and `insertRepetition(_:at:)`,
  in either path syntax. A field-level path with no repetition writes the whole field;
  missing nodes are created empty; values are text and are escaped on serialisation; an
  edited segment stays typed. A refused edit throws `MessageEditError` (segment not found,
  delimiter field, wildcard, not a repetition, invalid path, unsupported character set, a
  character the character set cannot encode) and changes nothing; an edit to MSH-12 or
  MSH-18 re-reads `version` or `characterEncoding`.

### Changed

- `Message.segments`, `version` and `characterEncoding` are `public internal(set) var` (were
  `let`); reading them is unchanged.

### Fixed

- The serialiser escapes a `\…\` run that holds a delimiter or a control character instead
  of copying it, so a value written in code cannot split a field or start a segment either.
  Output changes only for such runs, which earlier releases wrote back broken.

### Security

- Re-serialising a parsed message could split a field or start a new segment. A value whose
  escapes decode to a `\…\` run holding a delimiter or a carriage return (wire
  `\E\a\F\b\E\`, or `\E\x\X0D\ZZZ\F\evil\E\`) was written back with the run unescaped, which
  reached relays, the anonymiser and acknowledgements that echo the original's fields. Affects
  3.25.0 and earlier.

## [3.25.0]

### Added

- `Path` accepts the alternative path syntax beside the native one: the repetition in
  brackets after the field (`PID-3[2].1` reads as `PID-3~2.1`), and `[*]` for every segment
  occurrence or every repetition (`OBX[*]-5[*]`). A path that spells its repetition both
  ways (`PID-3[2]~1`) is malformed. `Message.values(at:)` reads every non-empty value a path
  names, wildcards included; the subscript returns `nil` for a wildcard path.
  `Path.description` gives the native form, keeping `[*]` for a repetition wildcard; as
  `Path` is now `CustomStringConvertible`, `"\(path)"` prints that form.
- `Message.populatedPaths()` lists every non-empty value with its path, in document order.
  Each `PathValue` path has every index set, so the same location has the same path in every
  message.

## [3.24.0]

### Changed

- CI runs on self-hosted runners. The macOS tests run on the current and the previous macOS
  release (27 and 26, both with Xcode 27.1); the Linux tests and the PHI scan run on arm64 Linux
  with Swift 6.2. Pull requests from forks run no jobs, and a CI step fails if any workflow names
  a GitHub-hosted runner. `scripts/ci-rehearsal.sh` runs a job on a `swift-X.Y` runner in the
  `swift:X.Y-jammy` image.

### Fixed

- A message whose last segment has no terminator now serialises without one, so it
  round-trips byte for byte. `Message.trailingSegmentTerminator` records what the parser read
  (a built message ends with one) and takes no part in equality; the anonymiser keeps it.
- The round-trip article's line-ending section now says what `.strict` does (an `\n` inside a
  line is data, written back as `\X0A\`) and lists lenient line-ending rewriting and dropped
  blank lines as exceptions.
- Under `LineTerminatorPolicy.strict` a message with `\r\n` line endings is rejected with the
  new `ParseError.lineFeedAfterSegmentTerminator(position:)`. It used to parse silently as one
  segment: the parser split on Characters, and `\r\n` is one Character.
- An MSH-2 carrying the v2.7+ truncation character (`MSH|^~\&#|`) now parses and round-trips;
  it was rejected as `invalidMSH`. On v2.3 to v2.6, which print MSH-2 as four characters, the
  fifth is reported as `fieldLengthOutOfRange` (a warning by default). `\P\` passes through
  verbatim.
- The acknowledgement builder echoes the original MSH-2, truncation character included.
- Under the AU locale the MSH-2 delimiter rule (HL7au:000024) reads the four encoding
  characters, so a fifth is reported only as a field length.
- BHS-2 and FHS-2 are measured on their literal characters like MSH-2; BHS-2 stays exempt
  where v2.3 to v2.5.1 print it as LEN 3.

## [3.23.0]

- **Added:** `IssueCode.correlatedValueMismatch` (3005) and `ValidationOptions.correlationSeverity`
  (`.warning` in default and strict, `nil` in lenient).
- **Changed:** ROL-4 is checked against STF-2 and STF-3 (v2.6 to v2.8.2): "it must be populated
  with the same values as the correlated field". Every component ROL-4 values is compared through
  a cited mapping (identifier to CX, name to XPN), and a mismatch is a warning by default.
- **Changed:** v2.8.2 OBR-32 and OBR-35 draw `conditionalFieldProhibited`, a warning, when the
  corresponding TXA-22 or TXA-11 is valued (CH09 sec 9.7.3.22 and 9.7.3.11: "OBR-32 must be blank";
  "OBR-32 shall be ignored").

## [3.22.0]

- **Changed:** TXA-22's authentication person and time stamp (PPN) go together on every repetition,
  in all seven versions, each in its own wording (v2.3 to v2.4: any of components 1 to 10
  requires the time stamp; v2.5.1 to v2.8.2: Chapter 2A's PPN.15 note and Chapter 9). A person
  without a time stamp is reported at TXA-22.15, a time stamp without a person at TXA-22, as
  `conditionalComponentMissing` at `requiredComponentSeverity`. PPN.15's `optionalityCode` reads `C`.
- **Added:** range terms (`<a>-<b> populated`, `<a>-<b> empty`) and group requirements ("at least one
  of these components") in the component-condition language.

## [3.21.0]

- **Added:** 18 opt-in conformance rules that require a coding-system version ID (CNE, CWE, CF and
  CSU .7 and kin, v2.5.1 to v2.8.2) when the coding system is not an HL7 table (`HL7nnnn`) or, in
  the newer wording, names a user-defined one; reported as `conformanceConditionMissing` when
  `ValidationOptions.conformanceConditionSeverity` is set. The default output is unchanged.

## [3.20.0]

- **Added:** `BatchFile.fileHeaderSegment` and `fileTrailerSegment`, `BatchGroup.headerSegment`
  and `trailerSegment`: the batch envelope parsed into typed segments beside the raw strings.
- **Added:** `IssueCode.batchCountMismatch(declared:actual:)` (2009),
  `IssueCode.batchEnvelopeMalformed(segmentID:)` (1013) and `ValidationOptions.batchEnvelopeSeverity`.
- **Changed:** `BatchValidator` checks the fields of FHS, BHS, BTS and FTS against their
  attribute tables (the version the batch's messages declare, v2.5.1 when there are none),
  under the options that govern message fields. A batch file may report findings it did not
  before.
- **Changed:** `BatchValidator` reports a BTS-1 or FTS-1 count that is not the number of messages
  in the batch or batches in the file, and an envelope segment out of the order
  `[FHS] { [BHS] { [MSH ...] } [BTS] } [FTS]` or with unreadable delimiters, at `.error` by
  default. Set `batchEnvelopeSeverity` to `nil` to turn them off.
- **Fixed:** `BatchParser` keeps the first FHS and FTS when a file carries a second, instead of
  replacing them, and a header line with no separator (`BHS` alone) no longer crashes the
  parser, in a batch or in a message.

## [3.19.0]

- **Fixed:** `HL7v2KitAnonymise` and `Anonymiser` scrub the guarantor (GT1) and the identifying
  fields they missed: PID-21, PID-23, PID-29 and PID-40; PD1-10; NK1-12, NK1-16, NK1-26, NK1-30
  to NK1-33, NK1-37, NK1-38, NK1-40 and NK1-41; IN1-36, IN1-44, IN1-49 and IN1-52. A date of
  birth or death with a degree-of-precision component, or in a repeating field, now moves too;
  before, it was left as it was.
- **Added:** `Anonymiser`, the library form of `HL7v2KitAnonymise`'s scrubbing.
  `Anonymiser(key:replacingIdentifier:)` replaces the identifying fields of a parsed message
  with synthetic values chosen from the caller's key. The same value under one key gives the
  same output in every message, so linkage across messages survives, and the output keeps the
  input's shape and validates as the input did. An optional closure supplies identifiers that
  must pass a check, such as an IHI.
- **Added:** `ValidationOptions.valueExcerpts`. Set it to `false` and an issue message writes
  `[value]` in place of each value it would quote from the message, so issue messages can go to
  logs and reports that must not carry message content. The values that describe the message's
  form are still written: the delimiters, MSH-9, MSH-12 and a structure's MFI or ERQ choice key.
  It is `true` in every preset, and the default output is unchanged.
- **Added:** `IssueCode.number`, a stable number for each check in six bands (1xxx structure
  and profile, 2xxx cardinality and type, 3xxx primitive and value, 4xxx binding and
  terminology, 5xxx invariant, 9xxx not evaluated). A number is never changed or reused; the
  Validation article lists them.

## [3.18.0]

- **Fixed:** `StreamingBatchParser` loses only the message that fails. When a message fails to
  parse, the parser keeps the messages completed before it and the input after it, and the
  next call to `feed(_:)` or `finish()` returns them. Before, the next message's MSH line and
  the rest of the chunk were dropped, so the following message failed, or parsed with segments
  missing. A NUL now drops the message it falls in, up to the next MSH or batch marker, instead
  of joining the bytes either side of it. `messages(from:options:)` yields the messages that
  completed before a failure, then throws.
- **Changed:** `MLLPUnframer` and `StreamingBatchParser` cap what they buffer, 64 MiB by
  default. `MLLPUnframer(maxFrameBytes:)` drops a longer frame, waits for the next start byte
  and counts it in `oversizedFrameCount`; `StreamingBatchParser(options:maxMessageBytes:)`
  drops a longer message and throws the new `ParseError.messageTooLarge(limit:)`. Before, a
  sender that never closed a frame or a line grew the buffer until the process ran out of
  memory. Pass `.max` to keep the old behaviour.
- **Fixed:** `HL7v2KitAnonymise` scrubs the fields it missed: the insured's name, date of birth
  and address (IN1-16, IN1-18, IN1-19), more patient identifiers (PID-2, PID-4, PID-19,
  PID-20), and the providers in ORC-10 to ORC-12, OBR-28, OBR-33 to OBR-35, OBX-16, PV1-52 and
  PD1-4. A date of birth now moves by one to four whole weeks, so it keeps its day of the week
  and is never left unchanged. The tool has its first tests.
- **Fixed:** `StreamingBatchParser` decodes each message by its own MSH-18, as
  `Parser.parse(_: Data)` does. A message declaring ISO 8859-1 was read as UTF-8, so its
  accented letters became U+FFFD with no error. A message that declares ASCII but carries other
  bytes now throws `unsupportedCharacterEncoding`, as `Parser` does, and a UTF-8 byte-order
  mark before the first MSH is ignored.
- **Fixed:** validating under the AU profile compiles each message-structure matcher once. A
  profile structure and the base structure it shares an ID with used to evict each other from
  the matcher cache, so both were recompiled for every message.

## [3.17.0]

The public release. No API change; one platform change, set out in the Migration guide's
"Public release (v3.17.0)" section.

- **Breaking:** iOS, tvOS, watchOS and visionOS are no longer declared; the package supports
  macOS 12 and Linux. A consumer building for the other platforms stays on 3.16.0.
- The library builds with Swift 6.0: `Package.swift` no longer sets the `StrictConcurrency`
  upcoming feature, which Swift 6 language mode turns on anyway. Swift 6.0 refused the flag for
  being already on, a Holly-grade announcement of what everyone already knew. Checking is
  unchanged. The test suite needs Swift 6.2 (exit tests); CI runs macOS 15 with the newest
  release Xcode and fails by name below 6.2.
- Linux is built and tested in CI only (`swift:6.2-jammy`); `.gitattributes` keeps the fixtures' CR
  segment terminators intact on any checkout.
- `Examples/QuickStart` (`swift run QuickStart`): parse, path and typed access, validation
  under `.default` and AU `.strict`, the round trip and the ACK. The README and Getting
  Started quote it, and a test runs the same steps.
- `Examples/MessageViewer` (`swift run MessageViewer`, macOS only): a SwiftUI window that
  shows a pasted message as a grid, one row per segment and one cell per field, each cell
  tinted yellow or red by the worst validation issue on it, with the field's name and issues
  in a pane below. The grid model is tested.
- The Validation article answers "will this catch X?" on one page: every check with its issue
  code and option, the presets, the caller assertions, and every Blocking and Permanent gap
  the register records. A test fails if an `IssueCode` case is not linked from it.
- The architecture decisions are one document, `docs/design/architecture-decisions.md`, with
  an anchor per ADR; the original files are kept outside the repository.
- The public documents carry no dates and are shorter. The limitations register records the
  batch envelopes (FHS, BHS, BTS, FTS kept as raw text, BTS-1 and FTS-1 not compared) as
  Blocking, and states which component lengths are checked.
- `SECURITY.md` (private reporting, scope, coordinated disclosure), `NOTICE` (what under
  `Resources/` derives from the HL7 v2.x standard and the ADRM 2021.1), the DocC catalogue
  published to GitHub Pages on each push to `main`, issue templates for bugs and
  spec-reading disagreements, `.editorconfig` (fixtures left byte for byte), and a conduct
  note in `SUPPORT.md`. The copyright line names the author.
- This log is condensed; the full log, with dates, is kept outside the repository. `scripts/check-changelog-links.py`
  checks every heading has a compare link with the right base.
- CI: a `docc` job fails on any documentation warning, since `xcodebuild docbuild` treats a
  warning as a mere flesh wound and exits zero; jobs get only the permissions they need;
  `scripts/ci-rehearsal.sh` runs every step on a clean clone of `HEAD` before a push. The PHI
  scan checks IHI, HPI-I and HPI-O prefixes, Medicare numbers by check digit, DVA file numbers,
  AU mobile numbers and licensed-content signatures, across every commit with `--history`;
  test identifiers that could pass for real ones are replaced.

## [3.16.0]

The ADRM-2021 profile behind `.auLocalisation` completed. Conformance points move from
74 / 18 / 8 to 79 / 17 / 5 shipped / partial / registered of 263. The AU behaviour changes
are set out in the Migration guide's "AU profile completion (v3.16.0)" section.

### Added

- The AU profile structures: the Appendix 8 simplified REF_I12, selected by the profile the
  message declares in MSH-12.3; ORR^O02; the OSR^Q06 order detail.
- `StructureVariant.profileIdentifiers` and `ValidationOptions.auAssigningAuthorityTable`
  (caller-asserted Table 0363 membership for PRD-7.2).
- New AU rules: the display OBX last in its OBR/OBX group (000008.1.5); the component
  separator on Referrals and on FHS and BHS (000024); CX-5 against Table 0203; HD namespace
  presence on MSH-4 and MSH-6 under `auNASHTransport`; MSH-6 on an order; VDI for vendor
  assigning authorities on a REF.
- Ten synthetic AU fixtures, one a batch.

### Changed

- An AA query response with QAK-2 NF may carry an informational ERR in the no-data head.
- Every NASH rule is limited to Orders, Results and Referrals.

### Fixed

- HL7au:000034.1/.2 coding-system precedence fired on conformant messages carrying two public
  systems; it now fires when the primary system is local, as the ADRM prints it.
- The AU Table 0203 `NNxxx` pattern row is accepted.
- `localTableExtensions` reaches the profile's Table 0074, 0200 and 0203 value sets.
- The ADRM's 15 printed field lengths apply under the AU locale (a 61-character MSH-12 is
  valid there).
- The AU MIME Tables 0191 and 0291 are modelled, open to IANA types, so the ADRM's own PDF
  display form validates clean.
- Validation of a long AU REF^I12 is linear again (800 added segments in 9.9 ms, was 39.3 ms);
  the 5,002-segment ORU^R01 validates in about half the time.

## [3.15.0]

Spec completeness: the base-spec checks of register section G closed, and 1,190 message
structures modelled with 183 registered (1,107 and 266 before).

### Added

- Issue codes `componentLengthOutOfRange`, `componentNotSupported`, `conditionNotEvaluated`,
  `segmentWithdrawnInVersion` and `profileMaximumExceeded`.
- `StructureRegistration`, with `MessageStructureTable.registration(_:version:)` and
  `registrations(for:)`, so a consumer can tell a registered structure from an unknown one.
- Structure model extensions: the open slot, field-keyed choice, structure alias, per-trigger
  variants (`MessageStructure.variants`, `StructureVariant`), withdrawn segments, and the
  CH05 5.6.5 error and no-data responses.

### Changed

- New default warnings for component length and for populated B, W and X components;
  withdrawn segments are reported at information.
- An information issue when a gated condition cannot be evaluated, and for AU segments beyond
  the ADRM maxima.
- `MessageStructure.elements` follows the CH02 print for ACK on v2.6 to v2.8.2 and the K22
  print for v2.6 RSP_K21.
- Validation is faster: the 5,000-segment ORU^R01 in about 153 / 205 ms on v2.5.1 / v2.8.2,
  against 218 / 260.

### Fixed

- Query error responses (AE, AR) on v2.4 to v2.8.2 match the 5.6.5 head instead of drawing
  their missing body.

## [3.14.0]

The review remediation: version handling, code tables, conditions, datatype grammar, message
structures and the API surface, with HL7 v2.7.1 added.

### Added

- HL7 v2.7.1 as a seventh version; MSH-12 `2.7` validates as v2.7.1 and `2.8` as v2.8.2, each
  with an information issue (ADR-018).
- Message structures (ADR-019): segment order, groups and required segments checked against
  1,107 structures extracted from each version's print; warnings in `.default`, errors in
  `.strict`, off in `.lenient`. The ADRM-2021 structures apply HL7au:00060.1.
- Field length, normative length, value format, extra components and repetition bounds
  checked, each with its own severity option.
- `ValidationOptions.localTableExtensions` for locally extended HL7 tables (closed by
  default); `HL7Table.patterns`.
- `MessageStructure`, `StructureElement`, `MessageStructureTable`;
  `DataTypeGrammarTable.grammar(segment:field:version:)`.
- `CompositeView` and `TypedSegment` helpers and 1,148 generated accessors across versions
  (ADR-020).
- `MessageBuilder.acknowledgment(to:code:messageControlID:dateTime:)` and
  `AcknowledgmentCode`.
- `SUPPORT.md` and `CONTRIBUTING.md`: what is promised, and that contributions are not
  accepted at this stage.

### Changed

- Conditions are full predicates where the spec states them (ADR-021); OBR-2/3 and the
  new-order legs no longer misfire.
- Table 0203 is open; the code-table registry reads Appendix A as printed, with misprints
  corrected only by cited errata.

### Fixed

- A message that accurately copies v2.3.1 Table 0354's misprinted structure IDs (`PIN_107`,
  `RPI_I0I`, `SIIU_S12` and seven more) is no longer flagged as wrong; quoted errata read the
  print as intended.
- Many schema, table and condition corrections found by the audits, each cited to the print;
  see the full log.

## [3.13.0]

### Added

- `ValidationOptions.auNASHTransport`: the caller asserts NASH transport, and HL7au:00044.2.2
  and .2.3 check the HD addressing format on MSH-4 and MSH-6.

## [3.12.0]

### Added

- `ValidationOptions.auPathologySender` and `auDisplayIntended`: caller assertions that turn
  on HL7au:00050.1.5 and 00044.4.3.

## [3.11.0]

### Added

- v2.8.2 XAD.7 Address Type is required when the address field repeats.

## [3.10.0]

### Added

- The 32 "as of v2.7" component conditions as an opt-in tier
  (`ValidationOptions.conformanceConditionSeverity`, off by default).

## [3.9.0]

### Added

- Conditional components where the spec states the condition: 36 rules, each cited; the
  rest registered with the reason.

## [3.8.0]

### Added

- Printed lengths recorded on every field and component (`FieldGrammar.length`,
  `ComponentGrammar.length`); not yet enforced in this release.

## [3.7.3]

### Fixed

- Four v2.3 tables printed only in their chapters (0298, 0299, 0301, 0336) added; the 39
  unbound prose table mentions read and classified.

## [3.7.2]

### Changed

- Documentation only: the required-field errors on the spec's own example messages triaged.

## [3.7.1]

### Fixed

- 19 fields carried another version's repeatability; the depth audit now compares it.

## [3.7.0]

### Added

- `ValidationOptions.requiredComponentSeverity`.

### Fixed

- 185 field names and one missing field, found by comparing every name with the print.

## [3.6.5]

### Fixed

- 30 fields carried another version's optionality; the depth audit now compares it.

## [3.6.4]

### Added

- The spec's example messages, extracted and run through the validator as a triage source.

### Fixed

- The waveform value types `NA`, `MA` and `CD` are accepted in OBX-2 on v2.3 to v2.6,
  where Table 0125 omits them but Chapter 7 uses them.

## [3.6.3]

### Added

- The spec's printed datatype examples as a standing audit.

### Fixed

- `NA.1` is not required on v2.5.1 and v2.6; `AHS` is accepted in Table 0528.

## [3.6.2]

### Added

- HD's universal ID and its type are valued together or not at all.

### Fixed

- A false error on the spec's own HD example (`Random` in Table 0301).

## [3.6.1]

### Fixed

- Three either-or component rules rejected the spec's own examples, an exchange of the
  "this isn't an argument, it's just contradiction" kind; they are removed, and every
  rule is now faithful to the examples.

## [3.6.0]

### Changed

- Required components come from each version's printed component table; from v2.5, MSH-9
  needs all three components. `checkComponentGrammar = false` suppresses it.

### Fixed

- Eight hand-written required-component rules contradicted the spec they cited.

## [3.5.0]

### Added

- The component check runs on v2.3, v2.3.1 and v2.4, with the datatype grammar recovered from
  their prose under a three-test evidence rule.
- Nested composites and OBX-5 in the component check.
- The AU HL7v2 VMR sub-ID tree (ADRM-2021 Appendix 9).

### Fixed

- AU locale false errors: OBX-2 of `CWE`, `DR`, `CNE` or `EI`, and an `AUSNATA` universal ID
  type; HD.3 of `L`, `M` or `N`.

## [3.4.0]

### Added

- Per-version datatype component grammar (ADR-017) and the code-table check on composite
  components.

### Fixed

- Code-table registry defects: empty v2.8.2 tables, Table 0354 no longer closed, v2.5.1
  Table 0210 restored, a mis-decoded no-break space in v2.6 Table 0550.

## [3.3.0]

### Added

- The per-version code-table registry (ADR-016): HL7 table bindings on every field of every
  schema, and locale tables for the AU profile.
- `HL7Table` and `HL7TableRegistry` (`table(_:version:)`, `table(_:locale:)`);
  `FieldGrammar.table`, `IssueCode.valueNotInTable(table:)` and
  `ValidationOptions.checkCodeTables` (default `true`).
- Variable-column segments (SEQ 1-n) modelled: `FieldGrammar.variableColumns` and the plural
  accessors `RDT.columnValues` and `ADD.addendumContinuationPointers`.

### Changed

- `valueNotInTable` is on by default for `ID` fields bound to a closed table; set
  `checkCodeTables = false` to turn it off.
- `.lenient` turns the code-table check off, as its documentation always promised.

### Fixed

- One generated grammar file took 16 minutes to type-check, which is not three million
  years in stasis but felt like it; codegen now emits one constant per segment.
- Extracted code tables cleared of ellipsis rows, absent-field rows, prose bleed and
  mis-decoded quotes; a v2.3 Table 0207 misprint corrected.

## [3.2.0]

### Added

- `BatchValidator`: batch-scope validation, with the AU batch rules.
- Base-spec ORC/OBR paired-field equality.
- The ADRM-2021 prose sweep: prose-only narrowings and the escape-sequence prohibition.

## [3.1.0]

### Added

- All 188 segments the six specs then supported define, modelled on every version that
  defines them.
- The remaining ADRM-2021 points: OBX-2-driven datatype resolution (ED, RP), correspondence
  maps, the composite value sets and the referral gates.

## [3.0.0]

### Changed

- **Breaking:** `OBX.observationValue` is `Field?` (was `String?`): OBX-5's type is chosen by
  OBX-2, and a string flattened structured values. Append `?.stringValue` for a scalar read.

### Added

- The ADRM-2021 localisation audit and its first rules: MSH envelope literals, XCN required
  components, the prohibitions, PRD exactly-one, referral display formats.

### Fixed

- AU composite overrides and usage narrowings fired outside their message-type scope.

## Earlier releases

**2.0 and 2.1.** The over-engineering review removed public surface that nothing used
(the 2.0 boundary, listed in the Migration article); v2.4 lab-automation and personnel
segments followed.

**1.0 to 1.4.** The API froze at 1.0 under the ADR-014 evolution policy; segment coverage
grew by extraction from the print (ADR-015), with the per-version depth audit and
element-name fidelity.

**0.1 to 0.19.** The parser, round trip, typed segments by code generation, MLLP, batch and
streaming parsers, the validator and its condition language, the AU profile's first rules,
and v2.3 to v2.8.2 as first-class versions.
