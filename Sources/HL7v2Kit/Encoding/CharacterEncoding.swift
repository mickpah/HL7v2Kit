// CharacterEncoding.swift
// MSH-18 character-set declarations. This file is intentionally the
// Foundation edge of the kernel — String ↔ Data conversion happens here.
// Not added to the PORTABLE KERNEL set; ports will substitute their own
// charset lookup (Rust `encoding_rs`, Go `golang.org/x/text/encoding`, etc.).

import Foundation

/// The HL7 v2 character sets HL7v2Kit can decode and re-emit.
///
/// MSH-18's first repetition names the message's character set from HL7 Table 0211; this type
/// maps each code (and the common names it goes by) to the conversion between `Data` and `String`.
/// Unrecognised declarations cause `Parser.parse(_:)` to throw
/// `ParseError.unsupportedCharacterEncoding(declared:)`.
///
/// - Note: More of Table 0211 may become cases in a minor release (#70): switch with a `default`
///   where a new set should not stop the build.
public enum CharacterEncoding: Sendable, Equatable, Hashable {
    /// `UNICODE UTF-8` (or no MSH-18 declared). The default.
    case utf8
    /// 7-bit `ASCII` / `US-ASCII`.
    case ascii
    /// `8859/1` / ISO-8859-1 / Latin-1. Common in legacy AU senders.
    case iso8859_1
    /// `8859/2`, ISO-8859-2: Latin alphabet 2 (Central European).
    case iso8859_2
    /// `8859/3`, ISO-8859-3: Latin alphabet 3 (South European).
    case iso8859_3
    /// `8859/4`, ISO-8859-4: Latin alphabet 4 (North European).
    case iso8859_4
    /// `8859/5`, ISO-8859-5: Cyrillic.
    case iso8859_5
    /// `8859/6`, ISO-8859-6: Arabic.
    case iso8859_6
    /// `8859/7`, ISO-8859-7: Greek.
    case iso8859_7
    /// `8859/8`, ISO-8859-8: Hebrew.
    case iso8859_8
    /// `8859/9`, ISO-8859-9: Latin alphabet 5 (Turkish).
    case iso8859_9
    /// `8859/15`, ISO-8859-15: Latin alphabet 9 (Latin-1 with the euro sign), from v2.6.
    case iso8859_15
    /// `GB 18030-2000`: Chinese, from v2.5.1; all of Unicode, with no escape sequences.
    case gb18030
    /// `BIG-5`: Traditional Chinese (Taiwan), from v2.5.1, with no escape sequences.
    case big5
    /// `KS X 1001`: Korean, from v2.5.1, carried as EUC-KR. The print gives no byte form; a
    /// message bearing ISO-2022-KR's designator (`ESC $ ) C`) is refused rather than misread.
    case ksX1001
    /// `CNS 11643-1992`: Traditional Chinese (Taiwan), from v2.5.1, carried as EUC-TW, with no
    /// escape sequences.
    case cns11643
    /// `UNICODE UTF-16` (v2.5.1 to v2.7.1), big-endian: the form a message arrives in, found by its
    /// byte-order mark or by its header's bytes, is the form it is written back in (without the mark).
    case utf16BigEndian
    /// `UNICODE UTF-16`, little-endian.
    case utf16LittleEndian
    /// `UNICODE UTF-32` (v2.5.1 to v2.7.1), big-endian.
    case utf32BigEndian
    /// `UNICODE UTF-32`, little-endian.
    case utf32LittleEndian
    /// `ISO IR14`, JIS X 0201 (v2.3.1 on), read by hand: bytes below 0x80 as ASCII, so `\` and `~`
    /// stay HL7's delimiters as the print requires (JIS X 0201's YEN SIGN and OVERLINE readings of
    /// 0x5C and 0x7E are not taken), and 0xA1 to 0xDF as half-width katakana (U+FF61 to U+FF9F).
    case isoIR14
    /// `ISO IR87`, JIS X 0208 (v2.3.1 on; v2.3's `JIS X 0202`), as ISO-2022-JP: its switches are raw
    /// ISO 2022 escapes (`ESC $ B`, back with `ESC ( B`). Also read when a later MSH-18 repetition
    /// names it and MSH-20 is `ISO 2022-1994`.
    case iso2022JP
    /// `ISO IR159`, JIS X 0212 (v2.3.1 on), as ISO-2022-JP-1, which adds it to ISO IR87.
    case iso2022JP1

    /// `String.Encoding` used to encode and decode message bytes.
    public var stringEncoding: String.Encoding {
        switch self {
        case .utf8: return .utf8
        case .ascii: return .ascii
        case .iso8859_1: return .isoLatin1
        case .iso8859_2: return .isoLatin2
        case .iso8859_3: return Self.platform(.isoLatin3)
        case .iso8859_4: return Self.platform(.isoLatin4)
        case .iso8859_5: return Self.platform(.isoLatinCyrillic)
        case .iso8859_6: return Self.platform(.isoLatinArabic)
        case .iso8859_7: return Self.platform(.isoLatinGreek)
        case .iso8859_8: return Self.platform(.isoLatinHebrew)
        case .iso8859_9: return Self.platform(.isoLatin5)
        case .iso8859_15: return Self.platform(.isoLatin9)
        case .gb18030: return Self.platform(.GB_18030_2000)
        case .big5: return Self.platform(.big5)
        case .ksX1001: return Self.platform(.EUC_KR)
        case .cns11643: return Self.platform(.EUC_TW)
        case .utf16BigEndian: return .utf16BigEndian
        case .utf16LittleEndian: return .utf16LittleEndian
        case .utf32BigEndian: return .utf32BigEndian
        case .utf32LittleEndian: return .utf32LittleEndian
        case .isoIR14: return .ascii  // read and written by hand; the platform has no JIS X 0201
        case .iso2022JP: return .iso2022JP
        case .iso2022JP1: return Self.platform(.ISO_2022_JP_1)
        }
    }

    /// ISO-2022-KR's designator, `ESC $ ) C`: bytes in that form would decode as EUC-KR to wrong text.
    private static let iso2022KRDesignator = Data([0x1B, 0x24, 0x29, 0x43])

    private static func platform(_ encoding: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }

    /// Message bytes as text in this character set, or `nil` when Foundation cannot read them in
    /// it (bytes that are not UTF-8, for one). ISO 8859-1 reads each byte as the character of its
    /// value, so `0xE9` is `é`; it is read by hand, the same on every platform, rather than through
    /// `stringEncoding`. The parser also strips a leading byte-order mark, refuses a NUL byte, and
    /// checks the text with ``encodes(_:)``, so an ASCII message with a byte above 0x7F is refused
    /// whatever this returns: do the same to read bytes as the parser does. Use it with
    /// ``encode(_:)`` to show a message's bytes as text and write the text back (#66).
    public func decode(_ data: Data) -> String? {
        if self == .ksX1001, data.firstRange(of: Self.iso2022KRDesignator) != nil { return nil }
        if self == .isoIR14 {
            var scalars = String.UnicodeScalarView()
            for byte in data {
                switch byte {
                case 0x00...0x7F: scalars.append(Unicode.Scalar(byte))
                case 0xA1...0xDF: scalars.append(Unicode.Scalar(0xFF61 + UInt32(byte - 0xA1))!)
                default: return nil
                }
            }
            return String(scalars)
        }
        guard self == .iso8859_1 else { return String(data: data, encoding: stringEncoding) }
        if data.allSatisfy({ $0 < 0x80 }) { return String(decoding: data, as: UTF8.self) }
        // Each byte is the scalar of its value: one UTF-8 byte below 0x80, two from there up.
        var utf8: [UInt8] = []
        utf8.reserveCapacity(data.count + data.count / 2)
        for byte in data {
            if byte < 0x80 {
                utf8.append(byte)
            } else {
                utf8.append(0xC0 | byte >> 6)
                utf8.append(0x80 | byte & 0x3F)
            }
        }
        return String(decoding: utf8, as: UTF8.self)
    }

    /// `text` as bytes in this character set, as ``Message/serialize()`` writes them, or `nil`
    /// when it holds a character the set cannot write (see ``encodes(_:)``). ISO 8859-1 writes
    /// each character up to U+00FF as the byte of its value, by hand, as ``decode(_:)`` reads it.
    public func encode(_ text: String) -> Data? {
        if self == .isoIR14 {
            var bytes: [UInt8] = []
            for scalar in text.unicodeScalars {
                switch scalar.value {
                case 0x00...0x7F: bytes.append(UInt8(scalar.value))
                case 0xFF61...0xFF9F: bytes.append(UInt8(scalar.value - 0xFF61 + 0xA1))
                default: return nil
                }
            }
            return Data(bytes)
        }
        guard self == .iso8859_1 else { return text.data(using: stringEncoding) }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            guard scalar.value <= 0xFF else { return nil }
            bytes.append(UInt8(scalar.value))
        }
        return Data(bytes)
    }

    /// The canonical MSH-18 wire string for this charset.
    public var wireValue: String {
        switch self {
        case .utf8: return "UNICODE UTF-8"
        case .ascii: return "ASCII"
        case .iso8859_1: return "8859/1"
        case .iso8859_2: return "8859/2"
        case .iso8859_3: return "8859/3"
        case .iso8859_4: return "8859/4"
        case .iso8859_5: return "8859/5"
        case .iso8859_6: return "8859/6"
        case .iso8859_7: return "8859/7"
        case .iso8859_8: return "8859/8"
        case .iso8859_9: return "8859/9"
        case .iso8859_15: return "8859/15"
        case .gb18030: return "GB 18030-2000"
        case .big5: return "BIG-5"
        case .ksX1001: return "KS X 1001"
        case .cns11643: return "CNS 11643-1992"
        case .utf16BigEndian, .utf16LittleEndian: return "UNICODE UTF-16"
        case .utf32BigEndian, .utf32LittleEndian: return "UNICODE UTF-32"
        case .isoIR14: return "ISO IR14"
        case .iso2022JP: return "ISO IR87"
        case .iso2022JP1: return "ISO IR159"
        }
    }

    /// Whether `text` can be written in this character set: UTF-8 writes every character,
    /// ASCII the scalars up to 0x7F, ISO 8859-1 those up to 0xFF. The same rule
    /// ``Message/set(_:at:)`` applies to a value (``MessageEditError/characterNotEncodable(_:)``),
    /// `Parser.parse(_: String)` to text, and the validator to a message built in code (#16), so
    /// an editor can refuse a typed character as the package would.
    public func encodes(_ text: String) -> Bool {
        let limit: UInt32
        switch self {
        case .utf8: return true
        case .ascii: limit = 0x7F
        case .iso8859_1: limit = 0xFF
        case .isoIR14: return text.unicodeScalars.allSatisfy { $0.value <= 0x7F || (0xFF61...0xFF9F).contains($0.value) }
        default: return text.canBeConverted(to: stringEncoding)
        }
        return !text.unicodeScalars.contains { $0.value > limit }
    }

    /// Whether MSH-18's first repetition is unvalued: empty, or the HL7 null `""` (v2.5.1
    /// section 2.5.3). Either is read as UTF-8 (#17), a documented departure from section
    /// 2.15.9.18, which reads both as 7-bit ASCII. Shared by ``detect(in:)`` and the MSH-18 edit.
    static func isUnvalued(_ declared: String) -> Bool {
        declared.isEmpty || declared == "\"\""
    }

    /// Map an MSH-18 wire string to a known charset. Returns `nil` if the
    /// value is empty (caller should treat as "default to UTF-8") or if it
    /// is non-empty but unrecognised (caller should throw).
    ///
    /// The match is case-insensitive and tolerates the common aliases each
    /// charset is known by in real-world AU traffic.
    ///
    /// The string is one value: a repeated MSH-18 (`8859/1~ISO IR87`) maps to `nil`.
    /// ``detect(in:)`` reads the first repetition.
    public static func from(mshField18 raw: String) -> CharacterEncoding? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        switch trimmed.uppercased() {
        // UNICODE, deprecated as of v2.5, reads as its bytes show (owner, 1 Dec): from a name alone,
        // UTF-8; the parser takes UTF-16 or UTF-32 when the bytes are in that form.
        case "UNICODE UTF-8", "UTF-8", "UTF8", "UNICODE":
            return .utf8
        case "UNICODE UTF-16", "UTF-16", "UTF-16BE":
            return .utf16BigEndian
        case "UTF-16LE":
            return .utf16LittleEndian
        case "UNICODE UTF-32", "UTF-32", "UTF-32BE":
            return .utf32BigEndian
        case "UTF-32LE":
            return .utf32LittleEndian
        case "ISO IR14", "ISO-IR-14", "JIS X 0201":
            return .isoIR14
        case "ISO IR87", "ISO-IR-87", "ISO-2022-JP", "JIS X 0202":
            return .iso2022JP
        case "ISO IR159", "ISO-IR-159", "ISO-2022-JP-1":
            return .iso2022JP1
        case "ASCII", "US-ASCII", "ISO IR6", "ISO-IR-6":
            return .ascii
        case "8859/1", "ISO-8859-1", "ISO 8859-1", "ISO-IR-100", "LATIN1", "LATIN-1":
            return .iso8859_1
        default:
            return iso8859Parts[trimmed.uppercased()] ?? multiByteNames[trimmed.uppercased()]
        }
    }

    /// The ISO 8859 sets after part 1, by their Table 0211 code (`8859/2`) and IANA names
    /// (`ISO-8859-2`, `ISO 8859-2`).
    private static let iso8859Parts: [String: CharacterEncoding] = {
        let parts: [(Int, CharacterEncoding)] = [(2, .iso8859_2), (3, .iso8859_3), (4, .iso8859_4), (5, .iso8859_5),
                                                 (6, .iso8859_6), (7, .iso8859_7), (8, .iso8859_8), (9, .iso8859_9),
                                                 (15, .iso8859_15)]
        var names: [String: CharacterEncoding] = [:]
        for (part, encoding) in parts {
            for name in ["8859/\(part)", "ISO-8859-\(part)", "ISO 8859-\(part)"] { names[name] = encoding }
        }
        return names
    }()

    /// Whether this reads ISO 2022 escapes (`ESC $ ...`) as switches.
    var readsISO2022: Bool { self == .iso2022JP || self == .iso2022JP1 }

    /// Whether this is UTF-16 or UTF-32, whose header is not ASCII bytes.
    var isWide: Bool {
        switch self {
        case .utf16BigEndian, .utf16LittleEndian, .utf32BigEndian, .utf32LittleEndian: return true
        default: return false
        }
    }

    /// The UTF-16 or UTF-32 form of a wire buffer, and the length of its byte-order mark: by the mark,
    /// or by `MSH`, `FHS` or `BHS` spelt in that form. `nil` for every ASCII-compatible buffer.
    static func wideForm(of data: Data) -> (encoding: CharacterEncoding, markLength: Int)? {
        let head = Array(data.prefix(12))
        // UTF-32 little-endian's mark begins as UTF-16 little-endian's does, so it is tried first.
        for (mark, encoding) in [([0xFF, 0xFE, 0x00, 0x00], utf32LittleEndian), ([0x00, 0x00, 0xFE, 0xFF], utf32BigEndian),
                                 ([0xFE, 0xFF], utf16BigEndian), ([0xFF, 0xFE], utf16LittleEndian)] as [([UInt8], CharacterEncoding)]
        where head.starts(with: mark) {
            return (encoding, mark.count)
        }
        for encoding in [utf32LittleEndian, utf32BigEndian, utf16BigEndian, utf16LittleEndian] {
            for header in ["MSH", "FHS", "BHS"] where header.data(using: encoding.stringEncoding).map({ head.starts(with: $0) }) == true {
                return (encoding, 0)
            }
        }
        return nil
    }

    /// MSH-18's first repetition as written, or `nil` when the text has no MSH or MSH-18.
    static func declaredName(in text: String) -> String? { probeMSH18(text) }

    /// The multi-byte sets with no escape sequences, by their Table 0211 code and common names.
    private static let multiByteNames: [String: CharacterEncoding] = [
        "GB 18030-2000": .gb18030, "GB18030": .gb18030, "GB-18030": .gb18030,
        "BIG-5": .big5, "BIG5": .big5,
        "KS X 1001": .ksX1001, "EUC-KR": .ksX1001,
        "CNS 11643-1992": .cns11643, "EUC-TW": .cns11643,
    ]

    /// Detect the character set declared in MSH-18 of a v2 message header.
    ///
    /// The first MSH line (batch FHS / BHS envelope lines are skipped; lines
    /// terminate at `\r` or `\n`) is split on the field separator, and the first
    /// repetition of field 18 is mapped via `from(mshField18:)`. MSH-18 repeats: the
    /// first repetition names the message's character set, and later ones name
    /// alternate sets used through the `\C..\` and `\M..\` escapes, which HL7v2Kit keeps
    /// verbatim (v2.5.1 section 2.15.9.18). If no MSH line exists, or MSH-18 or its first
    /// repetition is absent, empty or the HL7 null `""`, defaults to `.utf8`; the print reads
    /// an unvalued MSH-18 as 7-bit ASCII, which UTF-8 contains, so a conformant message
    /// decodes the same. If the first repetition names a charset HL7v2Kit does not recognise,
    /// throws `ParseError.unsupportedCharacterEncoding(declared:)` with that repetition.
    ///
    /// The probe is structural — it doesn't require a fully-decoded message,
    /// only enough of the leading bytes to find the field-separator and
    /// MSH-18 slot. Callers building byte-level workflows can pass a Latin-1
    /// 1:1 decode of the input bytes.
    public static func detect(in raw: String) throws(ParseError) -> CharacterEncoding {
        let first = probeMSH18(raw)
        if first.map({ isUnvalued($0) || from(mshField18: $0) == .ascii }) ?? true, let alternate = iso2022Alternate(in: raw) {
            return alternate
        }
        guard let declared = first, !isUnvalued(declared) else {
            return .utf8
        }
        guard let known = from(mshField18: declared) else {
            throw ParseError.unsupportedCharacterEncoding(declared: declared)
        }
        return known
    }

    /// Pull MSH-18 (the character-set declaration) out of the first MSH
    /// line of the probe. Batch wires carry FHS / BHS envelope lines ahead
    /// of the first message header, so the scan walks lines until it finds
    /// one prefixed `MSH`. Returns nil when no MSH line exists, the header
    /// is malformed, or it simply does not have an 18th field.
    private static func probeMSH18(_ probe: String) -> String? {
        guard let (field, repetition) = mshField(18, in: probe) else { return nil }
        // MSH-18 repeats; its first repetition names the message's character set
        // (v2.5.1 section 2.15.9.18). The repetition separator is MSH-2's second character (#15).
        guard let repetition, let end = field.firstIndex(where: { $0.isDelimiter(repetition) }) else { return String(field) }
        return String(field[..<end])
    }

    /// ISO IR87 or ISO IR159 named in a later MSH-18 repetition with MSH-20 `ISO 2022-1994` (owner, R3,
    /// 1 Dec): the message switches by raw ISO 2022 escapes, so it is read as ISO-2022-JP (or -1).
    private static func iso2022Alternate(in probe: String) -> CharacterEncoding? {
        guard let (field, repetition) = mshField(18, in: probe), let repetition,
              let (scheme, _) = mshField(20, in: probe),
              scheme.trimmingCharacters(in: .whitespaces).uppercased() == "ISO 2022-1994" else { return nil }
        let alternates = field.split(omittingEmptySubsequences: false) { $0.isDelimiter(repetition) }.dropFirst()
            .map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
        if alternates.contains("ISO IR159") { return .iso2022JP1 }
        if alternates.contains("ISO IR87") { return .iso2022JP }
        return nil
    }

    /// MSH-`index` as written (every repetition) and MSH-2's repetition separator, from the first
    /// MSH line of `probe`, or `nil` when there is no MSH or it is shorter.
    private static func mshField(_ index: Int, in probe: String) -> (value: Substring, repetition: Character?)? {
        var lineStart = probe.startIndex
        while lineStart < probe.endIndex {
            // "\r\n" is one Character (#15); isNewline would also take U+0085, Latin-1 byte 0x85.
            let lineEnd = probe[lineStart...].firstIndex(where: { $0 == "\r" || $0 == "\n" || $0 == "\r\n" })
                ?? probe.endIndex
            let line = probe[lineStart..<lineEnd]
            if line.hasPrefix("MSH") {
                guard line.count >= 4 else { return nil }
                let fieldSep = line[line.index(line.startIndex, offsetBy: 3)]
                // Splitting "MSH|^~\\&|sendingApp|..." on '|': parts[N - 1] = MSH-N for N >= 2.
                let parts = line.split(omittingEmptySubsequences: false) { $0.isDelimiter(fieldSep) }
                guard parts.count > index - 1 else { return nil }
                let head = Array(line.prefix(6))
                let repetition = head.count == 6 && !head[5].isDelimiter(fieldSep) ? head[5] : nil
                return (parts[index - 1], repetition)
            }
            guard lineEnd < probe.endIndex else { return nil }
            lineStart = probe.index(after: lineEnd)
        }
        return nil
    }
}
