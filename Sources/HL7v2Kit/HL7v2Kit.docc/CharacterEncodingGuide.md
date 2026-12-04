# Character Encoding

How HL7v2Kit detects the message charset from MSH-18 and uses it for both parse and serialise.

## Overview

HL7 v2 messages carry their character set declaration in **MSH-18**. A sender writing `MSH|^~\&|...|2.5.1|||||||8859/1` is telling the receiver "the body of this message is encoded as ISO-8859-1, even though my header bytes are ASCII-safe".

HL7v2Kit detects the declared charset on parse, decodes the bytes accordingly, and re-emits them in the same charset on serialise. The detected charset is exposed on the parsed ``Message`` via ``Message/characterEncoding``.

## Supported charsets

Every set HL7 Table 0211 names, on the versions that name it, except `JAS2020` (v2.3 only, which the print defines only as "a subset of ISO2020"):

| MSH-18 (Table 0211 code) | ``CharacterEncoding`` case | Bytes |
|---|---|---|
| `UNICODE UTF-8` (default), and `UNICODE` as its bytes show | ``CharacterEncoding/utf8`` | UTF-8 |
| `ASCII`, `ISO IR6` | ``CharacterEncoding/ascii`` | 7-bit ASCII |
| `8859/1` | ``CharacterEncoding/iso8859_1`` | ISO 8859-1 |
| `8859/2` to `8859/9`, `8859/15` | ``CharacterEncoding/iso8859_2`` to ``CharacterEncoding/iso8859_9``, ``CharacterEncoding/iso8859_15`` | ISO 8859-2 to -9, -15 |
| `GB 18030-2000` | ``CharacterEncoding/gb18030`` | GB 18030 |
| `BIG-5` | ``CharacterEncoding/big5`` | Big5 |
| `KS X 1001` | ``CharacterEncoding/ksX1001`` | EUC-KR |
| `CNS 11643-1992` | ``CharacterEncoding/cns11643`` | EUC-TW |
| `UNICODE UTF-16`, and `UNICODE` in that form | ``CharacterEncoding/utf16BigEndian``, ``CharacterEncoding/utf16LittleEndian`` | UTF-16, the byte order read |
| `UNICODE UTF-32`, and `UNICODE` in that form | ``CharacterEncoding/utf32BigEndian``, ``CharacterEncoding/utf32LittleEndian`` | UTF-32, the byte order read |
| `ISO IR14` (v2.3: `JIS X 0201-1976`) | ``CharacterEncoding/isoIR14`` | JIS X 0201: ASCII below 0x80, half-width katakana at 0xA1 to 0xDF |
| `ISO IR87` (v2.3: `JIS X 0208-1990`) | ``CharacterEncoding/isoIR87`` | ASCII, JIS X 0208 by ISO 2022 escapes (`ESC $ B`) |
| `ISO IR159` (v2.3: `JIS X 0212-1990`) | ``CharacterEncoding/isoIR159`` | ASCII, JIS X 0212 by ISO 2022 escapes (`ESC $ ( D`) |
| `JIS X 0202` (v2.3) | ``CharacterEncoding/jisX0202`` | ASCII, and the Japanese sets by ISO 2022 escapes |

The IANA names (`ISO-8859-5`, `EUC-KR`) are accepted as well, case-insensitively. If MSH-18 is absent, empty or the HL7 null `""` (or its first repetition is empty or `""`), the parser defaults to ``CharacterEncoding/utf8``, and so does an edit that sets it so, unless later repetitions name alternates and the message switches to them: then ASCII (2.15.9.18 b; see Switching character sets below). ``CharacterEncoding/detect(in:)`` gives the same default. This departs from v2.5.1 section 2.15.9.18, which reads an unvalued MSH-18 as 7-bit ASCII; UTF-8 contains ASCII, so a conformant message decodes the same, and a message with no MSH-18 that holds non-ASCII text is accepted.

Two readings the print leaves open: the print gives `KS X 1001` no byte form, so it is read as EUC-KR, and a message bearing ISO-2022-KR's designator is refused rather than misread; and JIS X 0201's YEN SIGN and OVERLINE at 0x5C and 0x7E are read as `\` and `~`, since the print requires the delimiters in 7-bit ASCII.

## Repeated MSH-18

MSH-18 repeats. The first repetition names the character set of the whole message; later repetitions name alternate character sets, used only in FT, ST and TX values (v2.9 section 2.14.9.18). ``Message/characterEncoding`` is the first repetition's set, so `8859/1~ISO IR87` reads as ``CharacterEncoding/iso8859_1``, and ``Message/alternateCharacterSets`` lists the later ones. A message that switches is read in all of them (see Switching character sets).

A message holding ISO 2022 designations (`ESC $`, `ESC (`, `ESC )`, `ESC -`) is read by switching, under a one-byte default or an ISO 2022 set (see Switching character sets below); under a multi-byte or Unicode default, or with an escape HL7 does not list, it is refused, naming `ISO 2022-1994`. An unrecognised first repetition throws, naming it. ``CharacterEncoding/from(mshField18:)`` maps one value; a repeated one maps to `nil`.

## How detection works

``CharacterEncoding/detect(in:)`` is the entry point:

```swift
let probe = String(data: bytes, encoding: .isoLatin1) ?? ""
let charset = try CharacterEncoding.detect(in: probe)       // throws on unrecognised MSH-18
```

The probe uses ISO-8859-1 because it's a 1:1 byte-to-codepoint mapping — every byte yields a valid String, and the structural ASCII characters (`MSH`, `|`, the encoding chars) survive untouched. Any non-ASCII body bytes show up as arbitrary Latin-1 codepoints but are past MSH-18 so they don't affect the lookup.

The snippet shows the steps; the parser itself converts ISO-8859-1 without `String.Encoding.isoLatin1`, because swift-corelibs-foundation 6.0 on Linux returns `nil` for any ISO Latin 1 text holding a CR.

``Parser/parse(_:)-(Data)`` uses this internally:

1. UTF-16 or UTF-32, whose header is not ASCII bytes, are found first: by a byte-order mark, or by `MSH`, `FHS` or `BHS` spelt in that form. MSH-18 must then name that form, `UNICODE`, or nothing. ``StreamingBatchParser`` finds the form from a stream's first bytes the same way and splits the stream on its code units; one form per stream. ``CharacterEncoding/wideForm(of:)`` gives the form and the mark's length, so input the parser refuses can still be read as text with ``CharacterEncoding/decode(_:)``.
2. Otherwise, ISO-8859-1 probe-decode the bytes and look up MSH-18 via ``CharacterEncoding/detect(in:)``.
3. Re-decode the original bytes with the chosen charset.
4. Parse the resulting String. Decoding comes first, as the print requires ("character position, not byte offset"), so a multi-byte trail byte equal to a delimiter byte (Big5's 0x5C) stays inside its character.

## Strict on unrecognised

An MSH-18 value HL7v2Kit doesn't recognise (e.g. `EBCDIC`, `KOI8-R`, or Table 0211's `JAS2020`) throws ``ParseError/unsupportedCharacterEncoding(declared:)``. There is no "best-effort" lossy decode; the policy is strict to avoid silently mojibake-ing message content. Add the charset to ``CharacterEncoding`` (and `Resources/schemas/` if the codegen needs to know) if your traffic uses it.

## Round-trip with Latin-1

```swift
// A real sender writes "Café au lait" as a Latin-1-encoded byte stream:
var bytes = Data("MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|||ORU^R01^ORU_R01|MSG00001|P|2.5.1||||||8859/1\r".utf8)
bytes.append(Data("OBX|1|TX|MSG^TEXT||Caf".utf8))
bytes.append(0xE9)                                          // 'é' in Latin-1
bytes.append(Data(" au lait\r".utf8))

let message = try Parser().parse(bytes)
print(message.characterEncoding)                            // .iso8859_1
print(message["OBX-5"])                                     // "Café au lait"

let rebuilt = message.serialize()
assert(rebuilt == bytes)                                    // byte-perfect, Latin-1 preserved
```

## Round-trip with ISO-2022-JP

```swift
// MSH-18 "~ISO IR87": ASCII by default, JIS X 0208 as an alternate; MSH-20 names the scheme.
var bytes = Data("MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|||ADT^A01|MSG00001|P|2.5.1||||||~ISO IR87||ISO 2022-1994\r".utf8)
bytes.append(Data("PID|1||X1^^^H^MR||".utf8))
bytes.append("山田".data(using: .iso2022JP)!)                 // ESC $ B, two bytes a kanji, ESC ( B
bytes.append(Data("^".utf8))
bytes.append("太郎".data(using: .iso2022JP)!)
bytes.append(Data("\r".utf8))

let message = try Parser().parse(bytes)
print(message.characterEncoding)                            // .ascii: an unvalued first repetition, switched
print(message.alternateCharacterSets)                       // [.isoIR87]
print(message["PID-5.1"] ?? "")                             // "山田"
assert(message.serialize() == bytes)                        // written back with the same escapes
```

## String input

``Parser/parse(_:)-(String)`` still consults MSH-18 even though the input is already decoded text, so ``Message/characterEncoding`` reflects what the wire declared. An unrecognised value throws the same way. So does text the declared character set cannot encode (an `é` under `ASCII`, a `€` under `8859/1`): it throws ``ParseError/unsupportedCharacterEncoding(declared:)`` with the declared set, as the same message given as bytes would. ``BatchParser`` parses each message through it.

## Text the character set cannot encode

Every way into a message refuses a character its character set cannot encode, except building one in code: both parse paths throw, and ``Message/set(_:at:)`` throws ``MessageEditError/characterNotEncodable(_:)``. A message built with ``MessageBuilder`` or ``Message/init(version:encodingCharacters:segments:characterEncoding:locale:)`` can still hold one. ``Validator`` reports each such field as ``IssueCode/characterNotEncodable(declared:)``, an error in every preset (field values only: the delimiters and segment IDs are not checked), and ``Message/serialize()`` writes that message entirely as UTF-8, so one `€` under `8859/1` turns an `é` from `E9` into `C3 A9`. Validate a built message before sending it.

## See Also

- <doc:RoundTripGuarantee>
- <doc:EscapeSequences>
- ``CharacterEncoding``
- ``Message``

## Switching character sets

A value may switch to the alternate sets MSH-18's later repetitions name, by the scheme MSH-20 names (Table 0356). With `ISO 2022-1994` the ISO 2022 escapes themselves stand in the bytes: `ESC $ B` to JIS X 0208, `ESC $ ( D` to JIS X 0212, `ESC ( J` to JIS-Roman, `ESC ( I` or `ESC ) I` to katakana, `ESC - A` to `ESC - M` to the ISO 8859 parts, and `ESC ( B` back to the default. HL7v2Kit reads every set HL7 lists for switching (v2.5.1 section 2.7.2), under ASCII, an ISO 8859 part, `ISO IR14`, or an ISO 2022 set as the first repetition. When the first repetition is itself an ISO 2022 set (`ISO IR87`) no MSH-20 is needed; a switched message whose first repetition is unvalued (`~ISO IR87`) takes ASCII as its default, as section 2.15.9.18 b) says.

With `2.3`, HL7's own escapes stand for the ISO 2022 ones, spelling the same bytes in hexadecimal: `\M2442\` to JIS X 0208, `\M242844\` to JIS X 0212, `\C284A\` to JIS-Roman, `\C2949\` to katakana, `\C2D41\` to `\C2D4D\` to the ISO 8859 parts, and `\C2842\` back. They are read at a character boundary, and any other HL7 escape is read whole, so `\E\M2442\E\` stays text; v2.3, which has no MSH-20, reads both schemes. A message written back keeps its scheme. Without MSH-20 `2.3` elsewhere, HL7's switching escapes are kept as text and reported.

A character only an alternate set writes may stand in FT, ST and TX values (v2.5.1 section 2.7.2), and on v2.3 and v2.3.1 in PN and XPN fields (section 2.9.2); elsewhere the validator reports it. The default set's own characters (kanji under `ISO IR87`) may stand anywhere.

Delimiters are read only in the basic set, so a JIS X 0208 byte equal to `|` stays inside its character, and JIS-Roman's 0x5C and 0x7E read as `¥` and `‾`. ``Message/alternateCharacterSets`` and ``Message/characterSetSwitching`` read MSH-18 and MSH-20 as they stand.

``Message/serialize()`` writes a switched message back with the ISO 2022 escapes, returning to the default set before every delimiter (the canonical form is in the Round-Trip Guarantee article). ``Message/set(_:at:)`` and ``Message/insertRepetition(_:at:)`` take a value an alternate set writes only when switching is declared (the first repetition is an ISO 2022 set, or MSH-20 names `ISO 2022-1994`), and an edit to MSH-18 or MSH-20 that would leave a value no declared set can write is refused with ``MessageEditError/characterNotEncodable(_:)``. A message built in code that needs an alternate while MSH-20 names no scheme draws ``IssueCode/characterSetFault(_:)`` at MSH-20.

``Message/serialize(keepingBytesOf:)`` keeps a run in the form it was read wherever an edit does not reach it, and ``SourceMap/bytes(for:)`` writes edited text in the declared sets and scheme, refusing a character none of them writes (<doc:RoundTripGuarantee>).

Every parse path reads a switched message: `Parser.parse(_:)` from bytes, and from a String, which is read as the bytes its escapes spell (every scalar below U+0100) or, when already decoded, against the default set and its alternates; ``BatchParser``, each fault on its own message; and ``StreamingBatchParser``, whatever its chunks. ``SourceMap`` ranges are byte-exact, a value's escapes included.

A message that breaks the switching rules (a value left switched at a delimiter, a set MSH-18 does not name, an alternate switched to without MSH-20's scheme, a byte above 0x7F under a 7-bit set, a code the set does not define, the message ending switched) is read as ``CharacterSetFault`` says, and ``Validator`` reports ``IssueCode/characterSetFault(_:)``; under ``ParserOptions/strict`` the parser refuses it with ``ParseError/characterSetFault(_:atByte:)``. A missing return before `^`, `\` or `&`, which are also bytes of JIS X 0208, cannot be seen. A vendor row the platform reads (NEC's row 13, IBM's rows 89 to 91, which Windows-encoded ISO-2022-JP uses) is read as its character with an undefined-code fault and written back under its code; IBM's row 92 leads with `|`, which ends a run. A two-byte code the platform maps to an ASCII character (JIS X 0212's tilde) reads as its full-width form, so a two-byte set never yields a delimiter.

