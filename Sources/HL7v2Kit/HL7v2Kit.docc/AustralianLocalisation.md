# Australian localisation

Validate a message against HL7 Australia's localisation profile, ADRM 2021.1, and know what it
checks, what it checks in part, and what no message can tell it.

## Overview

``HL7Locale/auLocalisation`` is the Australian Diagnostics and Referral Messaging localisation
of HL7 v2.4 (`HL7AUSD-STD-OO-ADRM-2021.1`, here "the ADRM"). The ADRM narrows v2.4 for pathology
and radiology orders and results and for referrals: it fixes the separators and the version
declaration, requires identifier and coding-system components, defines display segments and
constrains the message structures. Appendix 5 lists its 263 conformance points, each with an
`HL7au:` identifier; every finding the profile raises names one.

The profile governs a message of every version, by design. AU senders
also declare v2.3.1 and v2.5.1 and later, and the ADRM's rules are field-level, so:

- **Field rules apply on every version.** Each field, component, value-set, prohibition and
  cardinality rule is evaluated on the message, read through its own version's grammar, with the
  rule's own gate (message code, PRD-1 and so on). HL7au:000040.1/.2 itself reports an MSH-12.1
  other than `2.4` on ORM, ORU, REF, RRI and ACK.
- **Profile structures apply only on base v2.4.** The six ADRM message structures (ORU_R01,
  ORM_O01, ORR_O02, REF_I12 with its Appendix 8 variant, RRI_I12, OSR_Q06) are v2.4 structures.
  A v2.5.1 or later message draws no HL7au:00060.1 structure finding, and its base structure
  findings are kept as the base match reports them.

## Turning it on

The localisation is written for HL7 v2.4, which ``HL7Locale/baseVersion`` gives. Its field rules apply to a
message of any version; to apply it only to messages that declare v2.4, compare that with ``Message/version``
and validate the rest under ``HL7Locale/international``.

Pass the locale to ``Validator`` (or to ``BatchValidator`` for a batch file):

```swift
var options = ValidationOptions.strict
options.auPathologySender = true      // only when the sender is a pathology provider
let report = Validator(options: options, locale: .auLocalisation).validate(message)
for issue in report.issues {
    if case .profileConstraintViolation(let rule) = issue.code, rule.hasPrefix("HL7au:00060.1") {
        // a segment the ADRM structure requires is missing
    }
}
```

The international locale (the default) applies none of the AU rules.

### The five caller assertions

Five rules are scoped by a fact the wire does not carry. Each is a ``ValidationOptions`` property,
`false` by default (the rule stays silent), set by mutation, and read only under
``HL7Locale/auLocalisation``. Set one only when the fact holds for every message you validate
with those options.

- ``ValidationOptions/auPathologySender``: the sender is a pathology provider. HL7au:00050.1.5
  is scoped "Senders (Pathology only)" (p 466), and no field says which discipline sent the
  result; when set, OBX-6.3 must be `UCUM` on Results.
- ``ValidationOptions/auDisplayIntended``: the coded elements are meant for display. HL7au:00044.4.3
  requires CE `<text>`, but "in some locations user display is not intended and the text may be
  blank", and those locations are not on the wire; when set, CE-2 must be valued.
- ``ValidationOptions/auNASHTransport``: the message travels by Secure Message Delivery secured with
  NASH certificates. When set, HL7au:00044.2.2 and 00044.2.3 require the MSH-4 and MSH-6
  Universal ID to be `1.2.36.1.2001.1003.0.` and a 16-digit HPI-O with Universal ID Type `ISO`,
  HL7au:00044.3.3/.3.4 constrain the EI universal ID the same way, and HL7au:000043.1 and
  00044.2.1 require the organisation name in MSH-4.1 and MSH-6.1. All the NASH rules, MSH and EI
  alike, run on ORM, ORU and REF only, the scope Appendix 5 defines on p 416 ("Orders = ORM
  messages").
- ``ValidationOptions/auAssigningAuthorityTable``: PRD-7 assigning authorities come from Table 0363
  as printed (p 310) plus the vendor authorities you list in
  ``ValidationOptions/localTableExtensions`` under `"0363"`. HL7au:00104.7.2.1 requires the table,
  and the ADRM lets it "be extended to allow for secure messaging vendor assigning authorities"
  (p 334); which vendors a site has agreed is not on the wire. When set, PRD-7.2 is checked on
  Referrals.
- ``ValidationOptions/auMessagingService``: the message is sent by a messaging service, not used
  inside one organisation. PV1-9 is conditional in the ADRM: "Field is required for addressing
  when messages are to be sent by a messaging service. Field is optional when message is used
  internally" (p 76), its first repetition naming a result's target provider (p 530). When set,
  PV1-9 is required in an ORU.

## What the profile checks

A broken field-level rule is reported as ``IssueCode/profileConstraintViolation(localeRule:)`` at
`.error`; `localeRule` opens with the conformance point (for example `"HL7au:000024.1 — ..."`),
so match it with `hasPrefix`. The groups below follow the ADRM's own sections.

A field holding only the HL7 null on a data segment (`""`, or `""^`) draws no AU component rule,
and the ADRM's "not used" rules and HL7au:00060.4 skip it. A rule on the field's own value still
reads it, so OBR-24 = `""` on an ORU draws HL7au:000032. On v2.4, a segment holding `""` in every
field draws no AU field rule either.

**Message addressing and NASH.** MSH-6 must be valued on an order (HL7au:000001, p 417: an order
"is addressed using MSH-6 Receiving facility"). MSH-12 must declare `2.4^AUS&Australia&ISO3166_1`
and the profile in MSH-12.3 (HL7au:000040.1 to .4): `HL7AU-OO-201701&&L` on Orders and Results,
and on Referrals and RRI one of the Appendix 8 identifiers. The NASH rules are the
`auNASHTransport` ones above. Example: `HL7au:00044.2.3` (Universal ID Type `ISO`).

**Identifiers and Table 0203.** CX-1, XCN-1 and EI-1 must be valued, and CX-5, XCN-13 and PRD-7.3
must be valued from the ADRM's own Table 0203 (pp 301 to 309, with its printed `NNxxx` row).
Example: `HL7au:00044.1.3` (CX-5).

**Coding systems and Table 0396.** LOINC must be the primary coding system, not the alternate,
on Orders and Results (HL7au:00044.4.4). When OBX-3 or a coded OBX-5 carries both a public and a
local code, the public code is primary: a local primary (`L` or `99zzz`, Table 0396 p 144) with
a public system of the ADRM's Table 0396 in the alternate fires. Example: `HL7au:000034.1`.

**Display segments and PDF.** A display OBX is recognised by OBX-3.3 `AUSPDI`; its OBX-2 must
match the display format in OBX-3.1, ED for RTF, HTML and PDF and FT for TXT and PIT (p 247;
HL7au:000008.1.3), it must be last in its OBR/OBX group, a digital
signature OBX excepted (HL7au:000008.1.5), and an RTF display needs an HTML, PDF or TXT sibling
in the same group (HL7au:000008.3.2). An encapsulated (ED) or reference (RP) display's MIME
subtype must agree with its type (HL7au:00044.10.1.5/.6, 00044.11.1.5/.6), so `^application^pdf`
is accepted and `^text^pdf` is not. Example: `HL7au:000008.1.5`.

**Required segments and the profile structures.** With
``ValidationOptions/messageStructureSeverity`` set (the default and strict presets), a v2.4
ORU^R01, ORM^O01, ORR^O02, REF^I12, RRI^I12 or OSR^Q06 is matched against the ADRM structure as
well as the base one, and a segment the ADRM structure requires and the message lacks is
reported with `localeRule` `"HL7au:00060.1"`, at that severity. A REF^I12 that declares
`HL7AU-OO-REF-SIMPLIFIED-201706` or `HL7AU-OO-REF-SIMPLIFIED-201706-L1` in MSH-12.3.1 is matched
against the Appendix 8 simplified structure (A8.5, pp 484 to 485) instead (by design;
see ``StructureVariant/profileIdentifiers``); RRI^I12 is unchanged by A8.5. ORR^O02 follows its print (pp 280 to 281) with PID
optional, as the base v2.4 reading has it (a cited erratum). An occurrence beyond a maximum the
ADRM narrows (a second IN1, PV1 or PV2 on REF^I12, p 324) is reported as
``IssueCode/profileMaximumExceeded(localeRule:)`` at `.info`.

**Separators and batch headers.** MSH-1 and MSH-2 must carry the standard separators
(HL7au:000024.1 to .5); ``BatchValidator`` applies the same to FHS and BHS, runs every message's
AU rules (the per-message acknowledgement of HL7au:000022.1), and reports a REF batched with any
other message (HL7au:000022.3). Example: `HL7au:000024.1`.

**Field lengths the ADRM varies.** The ADRM's attribute tables print a LEN other than v2.4's for
16 fields: MSH-10, MSH-12, PV1-10, PV1-21, AL1-1, AL1-5, OBR-2, OBR-3, OBR-9, OBX-5, OBX-18, ORC-2,
ORC-3, ORC-4, RF1-6 and RF1-11, and one for MSH-27, which v2.4 does not have. Under the profile the
length check reads the ADRM's figure, so a 250-character order number is clean and a five-digit
AL1-1 is not. OBX-5's is "16 MB" (p 235), read as 16,777,216 characters, the figure HL7au:000019
gives for 16 MB (p 439). A breach is
``IssueCode/fieldLengthOutOfRange(length:actual:)`` naming the ADRM length, at
``ValidationOptions/fieldLengthSeverity``. MSH-27 Security Handling Instructions, which the ADRM
pre-adopts from v2.9, is validated under the AU locale as CWE, optional and repeating; the v2.4
grammar has no MSH-27. v2.3 defines no CWE, so there the field's length and the AU CWE rules
are checked but its components are not. On v2.9 and v2.9.1 the version's own MSH-27 stands,
with its MSH-26 condition and Table 0953, and the ADRM's length and CWE rules apply on top.

**The MIME tables.** The ADRM prints Table 0191 with the IANA types added (`application`, `image`,
`text` and others, pp 167 to 168) and Table 0291 with the subtypes `pdf`, `png`, `xml` and `emf`
added (pp 169 to 170), and says MIME types "are imported from" IANA (p 168).
Both AU tables are therefore open: any registered type or subtype is admitted, where the
international locale reports ``IssueCode/valueNotInTable(table:)`` for a value v2.4 does not list.
Because the profile governs every version (G-AU1), the open AU Table 0191 also admits a value
the message's own version rejects: a TXA-3 of `PDF` on a v2.7.1 or v2.8.2 message is clean under
the AU locale though the base Table 0191 of those versions does not list it (four rows of the
validation digest over the v2.7.1 and v2.8.2 Chapter 9 examples). That is the ruling's effect,
kept by decision (below).

## Reading a field's usage

``HL7Locale/fieldUsage(segment:field:)`` returns the usage the ADRM's own segment attribute table
prints for a field, with the page, without running the validator:

```swift
let usage = HL7Locale.auLocalisation.fieldUsage(segment: "MSH", field: 15)
usage?.usage.rawValue    // "R"
usage?.citation          // "HL7AUSD-STD-OO-ADRM-2021.1, MSH attribute table, p 37"
```

The ADRM defines six usage codes (R, RE, O, C, CE, X) but prints its 23 segment attribute tables
with the OPT column of HL7 v2.4, so a field carries R, O, C, B or X: 397 rows, none of them RE or
CE, and twelve of them B. The read returns the cell as printed whether or not it differs from
v2.4 (``FieldGrammar/optionality`` gives the base standard's). It returns `nil` for a segment the
ADRM prints no table for, and for the six rows it prints with no code (the reserved MSH-22 to
MSH-26, and PV2-39).

A conformance statement can give a field another usage in particular messages: MSH-6 is O in the
attribute table and required in an ORM. ``HL7Locale/fieldUsage(at:in:)`` takes the message and
applies the usage statements of the profile, with the validator's own reading of when each
holds, so a field the validator reports as profile-required reads as required:

```swift
let inThisMessage = HL7Locale.auLocalisation.fieldUsage(at: try Path("MSH-6"), in: message)
inThisMessage?.source    // .conformanceStatement in an ORM, .attributeTable otherwise
```

The citation is one string with the package's notes. Its parts are also given apart, so a viewer
need not cut the string: ``LocaleFieldUsage/page``, ``LocaleFieldUsage/section`` (`"MSH attribute
table"`, or `"Appendix 5 Conformance Statements (Normative)"`), and
``LocaleFieldUsage/statements``, each statement's number, page and text as the ADRM prints it, and
the revision its mark gives: MSH-17 gives HL7au:000041 with revision 2, as Appendix 5 prints
"HL7au:000041 (r2)".
In an ORM, MSH-6 gives one statement, HL7au:000001 on p 417. OBR-24 gives the statement for the
message: HL7au:000032 (p 443) in a result, HL7au:000032.2 (p 444) in a referral. PID-1's statement has no number: it
is the package's reading of a footnote to the PID attribute table (p 61).

The read and the validator are not the same thing, in two ways.

- **A usage statement is the only kind the read applies.** The profile also enforces statements
  that a field should not be valued (OBR-26 and OBR-29 in orders, results and referrals; ORC-24
  in referrals), and the table's X on OBR-5 and OBR-6, both struck through and deprecated
  (pp 207, 213), in every ADRM message that carries OBR. Because OBR-29 is "Not used in
  Australian messages" (p 229), the base v2.4 requirement on it for a child order (ORC-1 `CH`
  with ORC-8 empty) is lifted in orders, results and referrals; ORC-8 keeps its requirement,
  which the ADRM states for a child order: "Whenever a child order is transmitted in a message
  the ORC segment's ORC-8-parent is valued" (pp 286-287). Where the ADRM varies a field's code
  from v2.4's, the message version's "deprecated (B)" or "not supported (X)" warning gives way
  to the ADRM in the messages it covers: a valued PV1-9 (printed C, "Changed to conditional",
  p 76) draws none, OBR-5 and OBR-6 draw the profile's warning alone, and OBR-16 and ORC-12,
  which v2.7.1 on deprecates, are not reported deprecated where the ADRM requires one of them.
  Where the ADRM repeats v2.4's code (OBR-14, C in both and B on v2.5.1 and v2.6), and in a
  message the ADRM does not cover (an OML, an ADT), the version's warning stands.
  Those are not usage codes, so the read keeps the table's code for them (OBR-26 reads O) while
  the validator warns when one is valued.
- **The table read is what the document prints, which is more than the validator checks.** Of the
  21 cells where the ADRM's table differs from v2.4, seven carry a usage statement the validator
  enforces, each in the messages its statement names and nowhere else: MSH-15 and MSH-16 (ORM,
  ORU, REF), MSH-17 and MSH-19 (ORM, ORU, REF, RRI, ACK), PID-1 (ORM, ORU, REF, RRI), OBR-24
  (ORU, REF), and PRD-7, printed C and required in a REF when PRD-1 is `IR`. So MSH-15 reads R
  in an ORR, from the table, and the validator does not report it missing there. The validator
  also enforces three cells the table prints R as printed, in the messages that carry the
  segment: PV1-1 (ORM, ORU, REF; "required in the Australian context", p 76), RF1-1 and RF1-7
  (REF, RRI; p 326, and Appendix 7, p 480). Their read is the table's. And six cells printed C
  are required where the ADRM's printed condition holds, which the read quotes as their source:
  PV1-9 in an ORU sent by a messaging service (``ValidationOptions/auMessagingService``, p 76);
  PV1-10 for trigger events A01, A02, A05, A14 and A15 (p 80); OBR-1 when more than one OBR is
  sent (p 210); OBR-16 when the associated ORC-12 does not carry the ordering provider, or an
  ORU has no ORC for the OBR (where the message's structure gives each ORC one OBR, as ORU and
  ORM from v2.4 do, an OBR's ORC is the one in its own order group, so a second OBR with no ORC
  before it has none; where no structure resolves, it takes the ORC before it), and ORC-12 when the associated OBR-16 does not, in orders and
  results (p 223), and where both carry a provider they must hold the same one ("If both ... are
  valued, then both must contain the same value", p 223), which the base ORC and OBR pairing
  checks in every locale on v2.3 to v2.8.2, comparing the whole field:
  ``IssueCode/pairedFieldMismatch(item:)`` for item 00226, an error; PRD-2 on the PRD that
  addresses a referral (p 331). Elsewhere they read C.
  The read evaluates with the default options, so it cannot see a caller's assertion: PV1-9
  reads C there even when you validate with ``ValidationOptions/auMessagingService`` set.
  Only the required half of the C code is read: Table 1-1 also says a sender "must NOT send
  the element" when the predicate is false, which would report OBR-1 on every message with one
  OBR, as the ADRM's own examples send (pp 16-19).
  Two cells carry no rule, by reading the print: ORC-8, printed O, keeps the base child-order
  requirement the ADRM states (pp 286-287); and PV2-39 has no code printed, which
  the ADRM does not define (Table 1-1, pp 11-12), so the base O stands and the read gives `nil`.

## Coverage

``HL7Locale/conformancePoints`` gives every conformance point of Appendix 5 as data, 263 of them, each a
``ConformancePoint`` with its identifier, revision, printed page, whom it binds, the classes of message it
applies to, its ``ConformancePoint/status`` and the package's own note. A point carries none of the ADRM's
wording: read the statement at the page given.

| ``ConformancePoint/Status`` | Points | Meaning |
| --- | ---: | --- |
| `enforced` | 80 | enforced in full |
| `partlyEnforced` | 16 | the wire-decidable half enforced; the note says what is not |
| `registered` | 5 | a known limitation, recorded as such |
| `enforcedByBase` | 9 | already enforced by the base v2.4 checks; the profile adds nothing |
| `receiverBehaviour` | 74 | what a receiver must do, not what a message must contain |
| `outOfScope` | 76 | out of scope by nature: transport, payload content, cross-message state |
| `withdrawn` | 3 | removed by the ADRM's revision r2 |

```swift
let points = HL7Locale.auLocalisation.conformancePoints
let partial = points.filter { $0.status == .partlyEnforced }
for point in partial { print(point.id, "p", point.page, point.note ?? "") }
```

An Australian finding names the points it enforces, so a report can be read against the list:

```swift
for issue in report.issues {
    guard let citation = issue.citation, citation.source == .adrm2021 else { continue }
    let enforced = points.filter { point in
        citation.rules.contains { point.id == $0 || point.id.hasPrefix($0 + ".") }
    }
    print(issue.location.pathDescription, enforced.map(\.id), citation.page ?? "")
}
```

The prefix test is for the two rules that name a heading (`HL7au:000040`, `HL7au:00044.2`): a heading stands
for the points numbered under it. A rule named `ADRM-prose:P-n` enforces a sentence of the ADRM's body, which
has no Appendix 5 point; its citation gives the section and page instead. Two identifiers
(`HL7au:00044.3.4`, `HL7au:00104.1.1`) are printed on two rows each, so an identifier can name two points.
One point sits oddly in the join, as intended: `HL7au:000022.1` is enforced by running `HL7au:00047.1` and
`HL7au:00047.2` on every batched message, so no finding names it.

The page and revision of a citation in Appendix 5 are those of the first point it names, as the print gives
them; ``IssueCitation/revision`` is the first revision marked on a point the rule names. For each point's
own, read ``ConformancePoint/revision``.

### What is partial, and what you can check yourself

- **PRD-7 component matches.** HL7au:00104.7.1.4 checks the pairs p 334 prints, and `VDI` for an
  authority outside the printed Table 0363; AUSDVA, AUSNATA and AUSLINK have no printed pair and
  are not checked. `IHI` is not in the AU Table 0363, which prints five rows (p 310), so a PRD-7.2
  of `IHI` needs `VDI` at PRD-7.3, and under `auAssigningAuthorityTable` draws HL7au:00104.7.2.1
  unless you list it in ``ValidationOptions/localTableExtensions`` under `"0363"`.
- **Terminology halves.** HL7au:000034.1/.2 skip a public system outside the printed Table 0396
  and a local system spelt other than `L` or `99zzz`. The presence halves of 00044.1.1, 00044.3.1
  and 00044.7.1 ship; whether the identifier is valid for its scheme does not.
- **Other halves.** OBR-24 "appropriate for the content" (000032.2), RTF "same content" as its
  sibling (000008.3.2), the Z message code leg of 000020, and uniqueness across messages
  (00044.3.1) are judgements or state no single message carries.
- **Halves the wire does not carry.** HL7au:000001 requires MSH-6 on an order (checked); the NATA
  number and name of 000001.2 need the NATA register. HL7au:000022.1's individual acknowledgement
  is checked on every batched message; "no information from the file header/footer or batch
  segments must be used" is what a receiver does.
- **MIME subtype to type.** HL7au:00044.10.1.5 and 00044.11.1.5 check the ED and RP subtype
  against its type for the pairs the ADRM states; any other IANA subtype is not checked.

Every PARTIAL point, with what is not enforced, is a row of the limitations register and
of the generated conformance register (both private records); the Validation article
summarises them.

### What is permanent, and why

- **Terminology equivalence.** HL7au:000034.3, 00044.4.7, 00044.5.7 and 00044.6.7 ask that two
  codes "reflect the same concept", and HL7au:00100.1 needs SNOMED CT-AU subsumption to find the
  referral summary group; both need a terminology service, outside this package.
- **The NASH directory and certificate halves.** Whether MSH-4.1 is the name "registered by in
  the Medicare Australia HPOS/HI service" (00044.2.1) needs the HI directory; the points that
  compare against a vendor X.509 certificate need PKI.
- **Timezone correctness.** HL7au:00044.8.1 requires an offset on a timestamp of hour precision or
  finer (checked); whether the offset is correct for the sender's local time is not decidable.
- **Receiver behaviour.** The 74 RECEIVER points describe what a receiver does.
- **Digital signatures beyond p 438.** The signature OBX is recognised by p 438's description only
  (OBX-3 identifier starting `AUSETAV`, coding system `L`); the signature content HB 308-2011
  defines is not reproduced in the ADRM and is not checked.

### Decided readings

- **Level 1 of the simplified referral.** A8.2.1.1 (p 482) describes Level 1 as "baseline
  receiving capability of a single OBR observation group". The `-L1` identifier selects the same
  structure as Level 2, and the OBR group stays uncapped.
- **HL7au:000040.4 on a Chapter 7 REF.** The point requires every Referral to declare an Appendix 8
  identifier in MSH-12.3, and Table 0104x (p 43) gives none for a referral that follows the
  Chapter 7 structure, so such a REF^I12 draws 000040.4. That is the print's rule, and it stays.
- **Tables 0191 and 0291 open on every version.** The AU locale's open MIME tables admit a
  value the base table of a later version rejects (a TXA-3 `PDF` on v2.7.1 and v2.8.2). Each
  locale applies its own tables on every version, the base table under the international locale
  and the AU table under ``HL7Locale/auLocalisation``, and that stays.
- **The order detail of ORR^O02 and OSR^Q06.** Both responses print OBR alone after ORC (pp 280
  to 281). On p 280 another order detail segment replaces OBR "for medication and diet orders"
  in ORM^O01, and that replacement is not carried over to the responses: an RXO, ODS or ODT in
  OBR's place there draws HL7au:00060.1, as RQD and RQ1 do. ORM^O01 keeps the replacement.

## Worked examples

The synthetic fixtures under `Tests/Fixtures/` are clean except where noted under
``ValidationOptions/strict`` with the AU locale, with and without the four assertions
(`AUFixtureTests`): `au_ref_i12.hl7` draws HL7au:000040.4 by the print. Each also pins one rule
family by changing one field.

| Fixture | What it shows |
| --- | --- |
| `au_oru_r01_pathology.hl7` | NASH HD and EI addressing, LOINC with UCUM units, an HTML display OBX last in its group |
| `au_oru_r01_pathology_pdf.hl7` | the PDF display form `^application^pdf` with base64 content |
| `au_oru_r01_radiology.hl7` | a TXT (FT) display OBX and the FT escape `\.br\` |
| `au_orm_o01.hl7` | an order addressed by MSH-6 (000001) |
| `au_orr_o02.hl7` | the ORR^O02 print with PID (G-AU2) |
| `au_osr_q06.hl7` | the AU OSR^Q06 structure with QRD |
| `au_ref_i12.hl7` | a Chapter 7 referral; it draws HL7au:000040.4 (see the decided readings) |
| `au_ref_i12_simplified.hl7` | a Level 2 Appendix 8 referral selected by MSH-12.3 |
| `au_rri_i12.hl7` | MSA with the echoed RF1, PRD and PID |
| `Batches/au_batch_oru_r01.hl7` | two results in FHS/BHS through ``BatchValidator`` |

## Local table extensions

A site may extend an HL7 table locally. List the codes in
``ValidationOptions/localTableExtensions`` keyed by four-digit table number. Besides the base
code-table check, four AU value sets honour the entry: Table 0074 (OBR-24), Table 0200 (XCN-10),
Table 0203 (CX-5, XCN-13, PRD-7.3) and, under `auAssigningAuthorityTable`, Table 0363 (PRD-7.2).
AU rules that pin a field to fixed literals (the separators, MSH-12) are not affected.

## See Also

- <doc:Validation>
- ``HL7Locale``
- ``ValidationOptions``
- ``BatchValidator``
