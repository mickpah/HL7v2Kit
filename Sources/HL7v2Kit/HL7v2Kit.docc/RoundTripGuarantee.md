# Round-Trip Guarantee

What "byte equality after parse and serialise" means, what's covered, and what isn't.

## Overview

HL7v2Kit's primary correctness invariant is: for any input the parser accepts, writing the result over its source map yields **exactly** the input bytes back, and serialising it does too outside the forms listed under "What round-trip does not promise".

```swift
let (message, map) = try Parser().parseWithSourceMap(originalBytes)
assert(message.serialize(keepingBytesOf: map) == originalBytes)   // always true
assert(message.serialize() == originalBytes)                      // true outside the listed forms
```

This is non-negotiable. Failed round-trip is treated as a bug in HL7v2Kit, not in the test. The property has its own test suite (`Tests/HL7v2KitTests/RoundTripTests.swift`) and forms the acceptance criterion for any future Rust/Go port of the parser kernel (see `ADR-006`).

## What round-trip covers

The library guarantees byte equality across:

- **Segment terminators.** `\r` is preserved exactly, including its absence after the last segment (``Message/trailingSegmentTerminator``). Under `.lenient`, ``Message/serialize(keepingSegmentTerminators:)`` preserves `\n` and `\r\n` the same way, each segment's own, mixed ones too (``Message/segmentTerminators``). Under `LineTerminatorPolicy.strict` only `\r` ends a segment. A segment that starts with `\n` (a `\r\n` line ending), a line feed followed by a segment ID and the field separator (`\n` line endings), and a line feed as the last byte of the input are rejected with ``ParseError/lineFeedAfterSegmentTerminator(position:)``; any other `\n` is data and stays in the value it falls in. The check reads bytes, not meaning: a value that holds a line feed directly before text shaped like a segment ID and the field separator is rejected under `.strict` too. ``BatchParser`` and ``StreamingBatchParser`` follow the same policy over a whole file, envelope lines included; a stream with line feed endings alone has no `\r` to end a line at, so ``StreamingBatchParser`` reports it no later than ``StreamingBatchParser/finish()``, or as ``ParseError/messageTooLarge(limit:)`` if it first passes the size limit.
- **Empty trailing fields.** `PID|1|||\r` retains its trailing pipes after a round trip — the parser does not omit empty subsequences.
- **Segment IDs.** Outside MSH, BHS and FHS a segment ID is the text before the first field separator (the whole line when there is none), so `ZABC|1` comes back as written rather than as `ZAB|C|1`, and `A|B|c` has ID `A`. The site chooses the delimiters (v2.5.1 section 2.5.4), and a letter or digit can stand inside an ID, so with one as the field separator the ID is the first three characters when the line is three characters long or its fourth is the separator: under `X`, `TXA` and `TXAX1X2` both have ID `TXA`. The validator reports an ID that is not three characters (``IssueCode/segmentIDMalformed``).
- **Lines with no field.** A line with no field separator, such as `ZZZ`, `ZABC` or a bare `BHS` or `FHS`, keeps no field and is written back as its ID alone; `ZZZ|` keeps its one empty field. MSH is the exception: it is always written with MSH-1 and MSH-2, so a bare `MSH` line later in a message comes back as `MSH|^~\&`.
- **Envelope-like lines.** A later line starting `MSH` is read as a message header only when its fourth character is the message's field separator, so `MSHX|1|2` is a segment with ID `MSHX` (reported as 1014) and comes back as written. In ``BatchParser`` and ``StreamingBatchParser`` a line starting `BTS` or `FTS` is a trailer only when it is that ID alone or its fourth character is the field separator of the last MSH, the last BHS or the last FHS read (`|` before any), so an envelope may use a separator other than its messages'; otherwise, as with `BTSX|1`, it stays in the open message. ``StreamingBatchParser`` compares one byte, so a multi-byte UTF-8 separator matches on its lead byte.
- **Repetitions, components, and subcomponents.** Every layer of nesting that exists on the wire is preserved as a distinct AST node. See ``Field``, ``Repetition``, ``Component``, ``Subcomponent``.
- **Edits.** After ``Message/set(_:at:)``, ``Message/clear(at:)`` or ``Message/insertRepetition(_:at:)``, every segment and field the edit did not touch serialises as it was read; in the edited field, only the named node and any empty nodes created to reach it change; an edit to MSH-18 re-encodes every segment in the new character set. To keep the input's bytes as well, write over the source map (see Writing over the source, below).
- **Escape sequences.** A parsed value is written back exactly as it was read, escapes and all: `\F\`, `\S\`, `\T\`, `\R\`, `\E\`, `\X..\` (non-canonical and invalid forms such as `\X0D\\X0A\`, `\X41\` and `\XZZ\` included), `\Z..\` and any other body. A value set by an edit or built in code is encoded instead. See <doc:EscapeSequences>. Equality compares decoded values, so a message parsed from `\X41\` equals one parsed from `A`, though each serialises as read.
- **Character set.** MSH-18 is detected on parse; the same charset is used on serialise, UTF-16 and UTF-32 in the byte order read. Every Table 0211 set but the ISO 2022 ones and `JAS2020` is read; see <doc:CharacterEncodingGuide>.
- **MSH-2 encoding characters.** Custom delimiter characters (non-default field separator, component separator, etc.) round-trip exactly via ``EncodingCharacters``. A fifth MSH-2 character (the v2.7+ truncation character) is kept in MSH-2's literal value and written back unchanged; the validator reports it, as a field length, on versions that print MSH-2 as four characters.
- **Delimiter spelling.** A delimiter matches only its own spelling. With `é` as U+00E9 for the field separator, `e` U+0301 in a value stays in the value and comes back as written; the same goes for U+212A under a `K` separator and U+037E under `;`. Two spellings of one character still do not count as distinct delimiters: ``Parser`` refuses an MSH-2 that holds both.

## What round-trip does not promise

- **Inputs the parser rejected.** A malformed message that fails ``Parser/parse(_:)-(Data)`` is not in the round-trip set. The serialiser is only run on successful parses. Two byte-level rejections worth knowing about (both added post-v0.1.0 — see <doc:Migration>):
  - **Embedded NUL bytes** (`0x00`) are rejected with ``ParseError/truncatedMessage(atByte:)``. Real v2 wire never carries NUL; an embedded one is almost always transport truncation. This rejection makes the invariant honest without a NUL carve-out — every *accepted* message is NUL-free, so the serialiser never has to worry about preserving a control byte the wire shouldn't carry.
  - **A leading byte-order mark** (UTF-8's `EF BB BF`, and UTF-16's or UTF-32's) is silently stripped on the byte-input path. A BOM-prefixed input parses successfully but the serialised output is BOM-free — the serialiser never re-emits a BOM; a write over the source map keeps it (see Writing over the source). So a BOM round trip is `BOM + body in → body only out` (canonicalisation, not byte-equality). The String-input path is unaffected.
- **Uncommon byte forms in GB 18030 and EUC-TW.** A few codes in each read as a character the set writes under another code (GB 18030's `A3 A0` as U+3000, written `A1 A1`; its single byte `80` as €, written `A2 E3`; some of its four-byte codes; 189 EUC-TW codes): the text is kept, the bytes are written in the usual form.
- **Bytes synthesised by ``MessageBuilder``.** Builder-produced messages round-trip if you parse-then-serialise them, but the builder API does not enforce that *every* combination of typed accessor writes produces a byte-equal stream of the user's original bytes (because there were no original bytes to compare to).
- **Character-set conversion loss.** If a sender declares MSH-18 = `ASCII` but populates a body byte outside ASCII range, `Parser.parse(_ data:)` throws ``ParseError/unsupportedCharacterEncoding(declared:)``; text given to `Parser.parse(_:)` as a `String` throws the same way when the declared character set cannot encode it. There is no "best-effort" lossy decode. A message built in code that holds such a character is written entirely as UTF-8 and is reported by the validator (``IssueCode/characterNotEncodable(declared:)``).
- **Switching escapes written another way.** A message that switches character sets with ISO 2022 escapes is written back in one canonical form: what the default set writes stands as it is, anything else switches by its set's escape (`ESC $ B` for JIS X 0208, `ESC $ ( D` for JIS X 0212, `ESC ( J` for JIS-Roman, `ESC ( I` for katakana, `ESC - F` for an ISO 8859 part), and the value returns to the default before every character the default writes and at its end (`ESC ( B`, or for an 8-bit default's G1 its own designation, `ESC - A` under 8859/1). A message written that way round-trips byte for byte; one written otherwise is written in this form, the characters unchanged: a redundant escape, JIS-Roman for plain letters, `ESC $ @` for `ESC $ B`, katakana by `ESC ) I`, or a G1 return by `ESC ( B`. Of the characters a read past a switching fault (``CharacterSetFault``) kept, a vendor-row kanji is written back under its code, and any other character no declared set writes (the U+FFFD standing for a fault) is written as `?`, the rest of the message keeping its bytes. ``Message/serialize(keepingBytesOf:)`` keeps such a run as read wherever an edit does not reach it.
- **Line endings under `.lenient`.** `LineTerminatorPolicy.lenient` (the parser's default) reads `\r\n` and `\n` as segment terminators. ``Message/serialize()`` writes `\r`; ``Message/serialize(keepingSegmentTerminators:)`` writes each segment's own, but not a blank line (skipped on parse) or a byte-order mark, and a message read by ``BatchParser`` or ``StreamingBatchParser`` keeps `\r`, since they frame each message with it. Under `.strict` a `\r\n` line ending, or a `\n` standing where a segment terminator would be, is rejected, so `.strict` suits input that ends its segments with `\r` alone.
- **Blank lines.** An empty line between segments (`\r\r`, and under `.lenient` `\n\n` or `\r\n\r\n`) is skipped on parse and not re-emitted, by ``Message/serialize()`` or ``Message/serialize(keepingSegmentTerminators:)``; ``Message/serialize(keepingBytesOf:)`` keeps it. Under `.lenient`, `\n\r` and `\r\r\n` also read as a terminator and a blank line, so a file whose line ends were converted twice comes back with one terminator per segment.
- **Batch headers inside one message.** ``Parser`` reads a BHS or FHS line inside a message with the message's delimiters, so one that declares others (`BHS#^~\&#APP`, or `BHSX|1`, in a message whose field separator is `|`) comes back with the message's field separator. ``BatchParser`` keeps each envelope line as written.
- **Raw control characters.** A control character inside a value, such as an `\n` read under `.strict`, is written back as a hex escape (`\X0A\`); a raw one cannot stand inside a field on the wire. The decoded value is unchanged. This holds inside a locally defined escape too: `\Za<TAB>b\` comes back as `\E\Za\X09\b\E\`, the same text written escaped. ``Message/serialize(keepingBytesOf:)`` keeps a raw one as read wherever an edit does not reach it.

## Writing over the source

``Message/serialize()`` rebuilds a message from its values, so the exceptions above are its own. Two writes keep the
input's bytes instead, from the ``SourceMap`` that ``Parser/parseWithSourceMap(_:)`` returns with the message: the map
holds the input it was made from.

```swift
let (message, map) = try Parser().parseWithSourceMap(data)
var edited = message
try edited.set("M", at: Path("PID-8"))
let bytes = edited.serialize(keepingBytesOf: map)   // only PID-8's bytes differ from data
```

- **An edited message.** ``Message/serialize(keepingBytesOf:)`` writes each segment, field, repetition, component and
  subcomponent equal to its source as the bytes it was read from, and only a part that differs as
  ``Message/serialize()`` writes it. Everything between segments is kept: terminators, blank lines, a byte-order mark.
  With no edit it gives the input, for any input the parser accepts. An edit to MSH-18 or MSH-20, or a message that is
  not the map's, is written as ``Message/serialize(keepingSegmentTerminators:)`` writes it.
- **Edited text.** ``SourceMap/bytes(for:)`` writes ``SourceMap/text`` as a person edited it, which need not parse, in
  the message's character sets and switching scheme, keeping the bytes of the text left unchanged at its start and its
  end, so unchanged text gives the input. In a switched message the changed span widens to where the input is back in
  its default set and is written in the canonical form above: two edits written in one call rewrite a run written in
  another form between them, so write once per edit to keep it. A character that would not read back as itself (in
  no declared set, or an ESC or HL7's switching escape typed as text) is refused at its UTF-16 offset
  (``SourceMap/WriteError``).

## Carried text

Text pasted from an email or a log, or saved by an interface engine, often carries LF or CRLF
line endings, a byte-order mark, blank lines or an MLLP frame. ``Parser/wire(fromCarried:)-(Data)``
(and its `String` overload) turns it into wire form. The result is not the original bytes, so the
guarantee runs from the result, not from the carried text. ``Parser`` never applies it itself.
A message that ends every segment with a carriage return and holds no line feed and no blank line
comes back unchanged; a line feed inside a value becomes a segment boundary, so wire form that
`.strict` accepts should not be passed through it. An MLLP start byte at the start and an end byte
at the end are each dropped where present.

Carried text may hold more than one message. ``Parser/messageRanges(inCarried:)`` gives the byte
range of each without changing a byte, so each can be parsed, or normalised, on its own. It ends
a message at an MLLP byte wherever it stands; with ``CarriedTextOptions/framingBytesInValues``
a framing byte inside a value stays in its message, as `parse` reads it, and with
``CarriedTextOptions/indentedMessageStarts`` a message start indented by spaces or tabs is found.

## How to debug a failed round trip

If you find a real-world fixture where `parse(bytes).serialize() != bytes`:

1. Diff `bytes` against the rebuilt output. Most often the discrepancy is in MSH (the field-separator / encoding-character handling is the fiddliest path).
2. Confirm the parser accepted the message at all (vs. silently failing — it should always throw on rejection).
3. File an issue with the fixture (PHI-scrubbed). The library should accept any v2-conformant byte stream byte-for-byte.

## See Also

- <doc:EscapeSequences>
- <doc:CharacterEncodingGuide>
- ``Parser``
- ``Message``
