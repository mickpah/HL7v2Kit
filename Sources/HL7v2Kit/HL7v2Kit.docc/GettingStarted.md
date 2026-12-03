# Getting Started

Install HL7v2Kit, parse a message, access a field, serialise it back to bytes.

## Overview

The repository's example program, `Examples/QuickStart/main.swift`, takes one synthetic ORU^R01 through every step: parse, read, validate, round-trip and acknowledge. Run it from the repository root:

```
swift run QuickStart
```

A second example, `Examples/MessageViewer` (`swift run MessageViewer`, macOS only), opens a window: paste a message, and it is shown as a grid, one row per segment and one cell per field. A cell is tinted yellow for a warning and red for an error; the pane under the grid names the cell under the pointer and lists its issues. File > Open reads a message file; Edit > Copy Issues puts every issue on the clipboard, one per line. The grid is built from ``IssueLocation`` alone, which is how any consumer maps a report back onto a message.

The code below is quoted from it. For deeper dives, see <doc:TypedSegments>, <doc:Validation> and <doc:RoundTripGuarantee>.

## Install

Add HL7v2Kit to your `Package.swift`:

```swift
.package(url: "https://github.com/mickpah/HL7v2Kit", from: "3.48.0")
```

Then add `"HL7v2Kit"` to your target's `dependencies`. HL7v2Kit has no transitive dependencies; Foundation only.

## Parse

```swift
/// HL7 v2 ends every segment with a carriage return.
let wire = Data((segments.joined(separator: "\r") + "\r").utf8)

let message = try Parser().parse(wire)
```

``Parser/parse(_:)-(Data)`` decodes MSH-18 to determine the character set, then structurally parses the message. It throws ``ParseError`` for structural failures (empty input, missing MSH, unsupported declared charset).

## Read a field

```swift
// Path lookups work for any field of any segment.
print("PID-5.1 family name: \(message["PID-5.1"] ?? "-")")
print("OBX-5 result value:  \(message["OBX-5"] ?? "-")")
// Typed accessors cover the segments HL7v2Kit generates structs for.
let givenName = message.firstSegment(PID.self)?.patientName?.givenName
```

Both reach the same AST. Path strings suit one-off scripts; typed accessors give compile-time checking of segment and field names. See <doc:TypedSegments>.

Paths also have an alternative spelling and wildcards; see "Path syntax" below.

## Validate

```swift
let report = Validator(options: .default).validate(message)
let auReport = Validator(options: .strict, locale: .auLocalisation).validate(message)
```

``Validator/validate(_:)`` does not throw: it always returns a ``ValidationReport``, and ``ValidationReport/isValid`` is `true` when no issue has `.error` severity. The program prints each issue with its ``ValidationIssue/severity``, ``ValidationIssue/code``, ``ValidationIssue/location`` and ``ValidationIssue/message``. The second report layers the Australian profile (<doc:AustralianLocalisation>) and the ``ValidationOptions/strict`` preset over the same message. What each check covers, and what none does, is in <doc:Validation>.

## Edit a field

These examples are not part of the QuickStart program.

`set(_:at:)`, `clear(at:)` and `insertRepetition(_:at:)` change one value in place, by path in either syntax. Every node the edit does not touch serialises exactly as it was read.

```swift
var edited = message
try edited.set("Citizen", at: Path("PID-5.1"))
try edited.clear(at: Path("PID-13"))
try edited.insertRepetition("SYN-2", at: Path("PID-3[1]"))
```

A field-level path that names no repetition (`PID-13`) writes the whole field. The value is text, so delimiters in it are escaped; write a structure one path at a time. MSH-1 and MSH-2 are not writable, and an edit never adds a segment. Editing MSH-12 or MSH-18 updates `version` or `characterEncoding`.

## Serialise

```swift
let roundTripped = message.serialize() == wire
```

For messages produced by ``Parser``, the output equals the input bytes, escape sequences (<doc:EscapeSequences>) and the originating character set (``CharacterEncoding``) included. The program exits non-zero if they differ. See <doc:RoundTripGuarantee>.

## Acknowledge

```swift
let ack = try MessageBuilder.acknowledgment(
    to: message,
    code: .applicationAccept,
    messageControlID: "SYN-ACK-0001",
    dateTime: "20260101120005+1000"
)
```

The caller chooses the ``AcknowledgmentCode``; the builder echoes MSH-10 into MSA-2 and swaps the sending and receiving addresses.

## What you should see

PID-7 is written as `1980-01-01` on purpose, so the default run has one warning to show:

```
== Read
PID-5.1 family name: Synthetic
OBX-5 result value:  140
PID typed given name: Alex

== Validate (ValidationOptions.default, international rules)
valid: true, 0 error(s), 1 warning(s), 0 info
  warning (1)
    warning valueFormatInvalid(dataType: "TS") at PID[1]-7~1: PID[1]-7~1 repetition 1 value "1980-01-01" does not match the v2.4 TS format

== Validate (ValidationOptions.strict, HL7Locale.auLocalisation)
valid: false, 17 error(s), 1 warning(s), 0 info
issues: 1 under default, 18 here (17 more)

== Round trip
serialised bytes match the input: true

== Acknowledgement
MSH|^~\&|SYNTH_EMR|SYNTH_CLINIC|SYNTH_LAB|SYNTH_PATH|20260101120005+1000||ACK^R01^ACK|SYN-ACK-0001|P|2.4
MSA|AA|SYN-MSG-0001
```

The sixteen AU errors are ADRM-2021 rules a plain v2.4 message does not meet, on MSH-12, MSH-15, MSH-16, MSH-17, MSH-19, OBR-2, OBR-3 and the OBR segment.

## Path syntax

These examples are not part of the QuickStart program.

Paths have two spellings that read the same location: the native `PID-3~2.1` and the alternative syntax `PID-3[2].1`, which puts the repetition in brackets after the field. `[*]` stands for every segment occurrence (`OBX[*]-5`) or every repetition (`PID-3[*].1`). Read a wildcard path with `values(at:)`, which returns every non-empty match in document order; the subscript returns `nil` for it.

```swift
let identifiers = message.values(at: try Path("PID-3[*].1"))
```

A path held without wildcards takes them with `withWildcards(segment:repetition:)`: `PID[2]-3[1].1` becomes `PID[*]-3[*].1` with both, so a search starting from one place can read them all.

`populatedPaths()` lists every non-empty value with its fully indexed path (`PID[1]-5~1.1.1`), in document order: the starting point for an index or field statistics.

A whole-field read of a structured value (a CX, an XPN) returns `nil` from the subscript and is skipped by `values(at:)`: read a component (`PID-3[*].1`) or walk `populatedPaths()`. Trailing component and subcomponent separators are no value, so `F^` reads as `F`. For the value as one string, `wireText(at:)` returns the text as the serialiser writes it, escapes kept (`A\S\B^C`); for `PID-3` it is the whole field, every repetition. With `trailingEmptyParts: .omitted` it leaves trailing empty components and subcomponents out, so `F^` and `F` compare equal; a segment in hand gives the same without a scan of the message, through `wireText(field:repetition:encoding:trailingEmptyParts:)`.

A path may name a segment alone: `PID`, or `OBX[3]` for the third. `isSegmentOnly` says so, and `segment(at:)` returns the segment a path names, with or without a field; `indexOfSegment(at:)` returns its index in `segments`. Such a path holds no value, so the subscript returns `nil` for it and an edit throws. A segment ID is read for its shape alone (two to four letters or digits, of any case) and is not checked against known segments, so a plain word such as `Help` parses as a segment-only path; where a path is typed beside free text, test the shape or ask `segment(at:)`.

```swift
let third = message.segment(at: try Path("OBX[3]"))
let asWritten = message.wireText(at: try Path("PID-3"))
```

## See Also

- <doc:RoundTripGuarantee>
- <doc:TypedSegments>
- <doc:Validation>
- <doc:AustralianLocalisation>
