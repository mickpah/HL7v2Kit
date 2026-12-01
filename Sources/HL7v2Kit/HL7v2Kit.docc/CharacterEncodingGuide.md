# Character Encoding

How HL7v2Kit detects the message charset from MSH-18 and uses it for both parse and serialise.

## Overview

HL7 v2 messages carry their character set declaration in **MSH-18**. A sender writing `MSH|^~\&|...|2.5.1|||||||8859/1` is telling the receiver "the body of this message is encoded as ISO-8859-1, even though my header bytes are ASCII-safe".

HL7v2Kit detects the declared charset on parse, decodes the bytes accordingly, and re-emits them in the same charset on serialise. The detected charset is exposed on the parsed ``Message`` via ``Message/characterEncoding``.

## Supported charsets

Every set HL7 Table 0211 names, on the versions that name it, except `JAS2020` (v2.3 only):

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
| `ISO IR14` | ``CharacterEncoding/isoIR14`` | JIS X 0201: ASCII below 0x80, half-width katakana at 0xA1 to 0xDF |
| `ISO IR87` (v2.3: `JIS X 0202`) | ``CharacterEncoding/iso2022JP`` | ISO-2022-JP |
| `ISO IR159` | ``CharacterEncoding/iso2022JP1`` | ISO-2022-JP-1 |

The IANA names (`ISO-8859-5`, `EUC-KR`, `ISO-2022-JP`) are accepted as well, case-insensitively. If MSH-18 is absent, empty or the HL7 null `""` (or its first repetition is empty or `""`), the parser defaults to ``CharacterEncoding/utf8``, and so does an edit that sets it so. This departs from v2.5.1 section 2.15.9.18, which reads an unvalued MSH-18 as 7-bit ASCII; UTF-8 contains ASCII, so a conformant message decodes the same, and a message with no MSH-18 that holds non-ASCII text is accepted.

Two readings the print leaves open: the print gives `KS X 1001` no byte form, so it is read as EUC-KR, and a message bearing ISO-2022-KR's designator is refused rather than misread; and JIS X 0201's YEN SIGN and OVERLINE at 0x5C and 0x7E are read as `\` and `~`, since the print requires the delimiters in 7-bit ASCII.

## Repeated MSH-18

MSH-18 repeats. The first repetition names the character set of the whole message; later repetitions name alternate character sets, used only in FT, ST and TX values (v2.9 section 2.14.9.18). HL7v2Kit decodes and writes the message in one set, keeps the later repetitions as data, and keeps HL7's `\C..\` and `\M..\` switching escapes verbatim, undecoded (the Validation article lists this), so `8859/1~ISO IR87` reads as ``CharacterEncoding/iso8859_1``.

One alternate is read: when the first repetition is empty or ASCII, a later one names `ISO IR87` or `ISO IR159`, and MSH-20 is `ISO 2022-1994`, the message is read as ISO-2022-JP (or -1), whose switches are raw ISO 2022 escapes in the bytes (`ESC $ B`, back with `ESC ( B`). A message holding such escapes (`ESC $`) and not read that way is refused, since its 7-bit bytes would collide with the delimiters. An unrecognised first repetition throws, naming it. ``CharacterEncoding/from(mshField18:)`` maps one value; a repeated one maps to `nil`.

## How detection works

``CharacterEncoding/detect(in:)`` is the entry point:

```swift
let probe = String(data: bytes, encoding: .isoLatin1) ?? ""
let charset = try CharacterEncoding.detect(in: probe)       // throws on unrecognised MSH-18
```

The probe uses ISO-8859-1 because it's a 1:1 byte-to-codepoint mapping — every byte yields a valid String, and the structural ASCII characters (`MSH`, `|`, the encoding chars) survive untouched. Any non-ASCII body bytes show up as arbitrary Latin-1 codepoints but are past MSH-18 so they don't affect the lookup.

The snippet shows the steps; the parser itself converts ISO-8859-1 without `String.Encoding.isoLatin1`, because swift-corelibs-foundation 6.0 on Linux returns `nil` for any ISO Latin 1 text holding a CR.

``Parser/parse(_:)-(Data)`` uses this internally:

1. UTF-16 or UTF-32, whose header is not ASCII bytes, are found first: by a byte-order mark, or by `MSH`, `FHS` or `BHS` spelt in that form. MSH-18 must then name that form, or `UNICODE`.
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

## String input

``Parser/parse(_:)-(String)`` still consults MSH-18 even though the input is already decoded text, so ``Message/characterEncoding`` reflects what the wire declared. An unrecognised value throws the same way. So does text the declared character set cannot encode (an `é` under `ASCII`, a `€` under `8859/1`): it throws ``ParseError/unsupportedCharacterEncoding(declared:)`` with the declared set, as the same message given as bytes would. ``BatchParser`` parses each message through it.

## Text the character set cannot encode

Every way into a message refuses a character its character set cannot encode, except building one in code: both parse paths throw, and ``Message/set(_:at:)`` throws ``MessageEditError/characterNotEncodable(_:)``. A message built with ``MessageBuilder`` or ``Message/init(version:encodingCharacters:segments:characterEncoding:locale:)`` can still hold one. ``Validator`` reports each such field as ``IssueCode/characterNotEncodable(declared:)``, an error in every preset (field values only: the delimiters and segment IDs are not checked), and ``Message/serialize()`` writes that message entirely as UTF-8, so one `€` under `8859/1` turns an `é` from `E9` into `C3 A9`. Validate a built message before sending it.

## See Also

- <doc:RoundTripGuarantee>
- <doc:EscapeSequences>
- ``CharacterEncoding``
- ``Message``
