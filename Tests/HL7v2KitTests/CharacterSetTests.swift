// CharacterSetTests.swift
// P10 (#70): the character sets of HL7 Table 0211. Synthetic messages holding test words, no patient data.
// The bytes come from CoreFoundation's IANA names, independent of the package's own mapping.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Character sets of Table 0211 (P10, #70)")
struct CharacterSetTests {
    /// A v`version` message declaring `declared` in MSH-18, its OBX-5 holding `text`.
    static func wire(_ declared: String, _ text: String, version: String = "2.6") -> String {
        "MSH|^~\\&|SND|FAC|RCV|FAC|20261201120000||ORU^R01^ORU_R01|P10|P|\(version)||||||\(declared)\r"
            + "PID|1||1^^^H^MR\rOBR|1|P1\rOBX|1|ST|C^Code^L||\(text)\r"
    }

    /// The platform encoding for an IANA character-set name.
    static func encoding(_ iana: String) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringConvertIANACharSetNameToEncoding(iana as CFString)))
    }

    /// Table 0211 code, the IANA name of its bytes, and test words only that set (of these) covers.
    static let iso8859: [(code: String, iana: String, words: String)] = [
        ("8859/2", "ISO-8859-2", "Žluťoučký"),
        ("8859/3", "ISO-8859-3", "Ĉiuĵaŭde"),
        ("8859/4", "ISO-8859-4", "ĀĒĪĶĻŅŪ"),
        ("8859/5", "ISO-8859-5", "Проверка"),
        ("8859/6", "ISO-8859-6", "اختبار"),
        ("8859/7", "ISO-8859-7", "Δοκιμή"),
        ("8859/8", "ISO-8859-8", "בדיקה"),
        ("8859/9", "ISO-8859-9", "Ölçüm ğış"),
        ("8859/15", "ISO-8859-15", "€ Œuvre"),
    ]

    @Test("Each ISO 8859 set reads its letters and writes the same bytes back", arguments: iso8859)
    func iso8859RoundTrip(code: String, iana: String, words: String) throws {
        let bytes = try #require(Self.wire(code, words).data(using: Self.encoding(iana)), "the test words fit \(iana)")
        let message = try Parser().parse(bytes)
        #expect(message.characterEncoding.wireValue == code)
        #expect(message["OBX-5"] == words)
        #expect(message.serialize() == bytes)
        #expect(!message.characterEncoding.encodes("測"))
        var edited = message
        #expect(throws: MessageEditError.self) { try edited.set("測", at: try Path("OBX-5")) }
    }

    @Test("MSH-18 names each set by its Table 0211 code and its IANA name", arguments: iso8859)
    func iso8859Names(code: String, iana: String, words: String) throws {
        let byCode = try #require(CharacterEncoding.from(mshField18: code), "\(code)")
        #expect(CharacterEncoding.from(mshField18: iana) == byCode)
        #expect(CharacterEncoding.from(mshField18: iana.lowercased()) == byCode)
    }

    @Test("ISO IR6 is ASCII by its ISO-IR name")
    func isoIR6() throws {
        #expect(CharacterEncoding.from(mshField18: "ISO IR6") == .ascii)
        let message = try Parser().parse(Data(Self.wire("ISO IR6", "plain").utf8))
        #expect(message.characterEncoding == .ascii)
    }

    @Test("The anonymiser writes an ISO 8859-5 message back in ISO 8859-5")
    func anonymiserKeepsTheSet() throws {
        let bytes = try #require(Self.wire("8859/5", "Проверка").data(using: Self.encoding("ISO-8859-5")))
        let out = Anonymiser(key: 7).anonymise(try Parser().parse(bytes)).serialize()
        #expect(try Parser().parse(out).characterEncoding.wireValue == "8859/5")
        #expect(String(data: out, encoding: Self.encoding("ISO-8859-5")) != nil)  // OBX-5's text is replaced
    }

    @Test("A byte the declared ISO 8859 set leaves undefined is refused")
    func iso8859UndefinedByte() {
        // ISO 8859-3 defines no character at 0xA5.
        var bytes = Data(Self.wire("8859/3", "x").utf8)
        bytes[bytes.lastIndex(of: UInt8(ascii: "x"))!] = 0xA5
        #expect(throws: ParseError.self) { try Parser().parse(bytes) }
    }
}

// MARK: - The multi-byte sets with no escape sequences (P10-2; Table 0211 from v2.5.1)

extension CharacterSetTests {
    /// Table 0211 code, the IANA name of its bytes (KS X 1001 as EUC-KR: owner, 1 Dec), and test words.
    static let multiByte: [(code: String, iana: String, words: String)] = [
        ("GB 18030-2000", "GB18030", "测试中文"),
        ("BIG-5", "Big5", "測試 許功蓋"),
        ("KS X 1001", "EUC-KR", "시험"),
        ("CNS 11643-1992", "EUC-TW", "測試"),
    ]

    @Test("Each multi-byte set reads its characters and writes the same bytes back", arguments: multiByte)
    func multiByteRoundTrip(code: String, iana: String, words: String) throws {
        let bytes = try #require(Self.wire(code, words).data(using: Self.encoding(iana)), "the test words fit \(iana)")
        let message = try Parser().parse(bytes)
        #expect(message.characterEncoding.wireValue == code)
        #expect(message["OBX-5"] == words)
        #expect(message.serialize() == bytes)
        #expect(CharacterEncoding.from(mshField18: iana) == message.characterEncoding)
        // GB 18030 covers all of Unicode; the others lack Thai.
        #expect(message.characterEncoding.encodes("ก") == (code == "GB 18030-2000"))
    }

    @Test("Big5 trail bytes equal to the escape and component delimiters stay inside their characters")
    func big5TrailBytes() throws {
        // 許, 功 and 蓋 end in 0x5C (`\`); 么 (0xA4 0x5E) ends in `^`.
        let bytes = try #require(Self.wire("BIG-5", "許功蓋^么").data(using: Self.encoding("Big5")))
        #expect(bytes.contains(0x5C))
        let message = try Parser().parse(bytes)
        #expect(message["OBX-5.1"] == "許功蓋")
        #expect(message["OBX-5.2"] == "么")
        #expect(message.serialize() == bytes)
    }

    @Test("KS X 1001 is read as EUC-KR; an ISO-2022-KR designator is refused rather than misread")
    func ksX1001ISO2022Refused() throws {
        var bytes = Data(Self.wire("KS X 1001", "x").utf8)
        bytes.replaceSubrange(bytes.lastIndex(of: UInt8(ascii: "x"))!...bytes.lastIndex(of: UInt8(ascii: "x"))!,
                              with: [0x1B, 0x24, 0x29, 0x43, 0x0E, 0x3D, 0x43, 0x0F])
        #expect(throws: ParseError.self) { try Parser().parse(bytes) }
    }
}

// MARK: - UTF-16 and UTF-32 (Table 0211 on v2.5.1 to v2.7.1), and UNICODE as its bytes show (P10-3)

extension CharacterSetTests {
    /// The declared code, the byte form, and the byte-order mark the bytes start with (none, or the form's own).
    static let wideForms: [(code: String, encoding: String.Encoding, bom: [UInt8])] = [
        ("UNICODE UTF-16", .utf16BigEndian, []), ("UNICODE UTF-16", .utf16BigEndian, [0xFE, 0xFF]),
        ("UNICODE UTF-16", .utf16LittleEndian, []), ("UNICODE UTF-16", .utf16LittleEndian, [0xFF, 0xFE]),
        ("UNICODE UTF-32", .utf32BigEndian, []), ("UNICODE UTF-32", .utf32BigEndian, [0x00, 0x00, 0xFE, 0xFF]),
        ("UNICODE UTF-32", .utf32LittleEndian, []), ("UNICODE UTF-32", .utf32LittleEndian, [0xFF, 0xFE, 0x00, 0x00]),
    ]

    @Test("UTF-16 and UTF-32 in either byte order, with or without a byte-order mark, read and write back", arguments: wideForms)
    func wideRoundTrip(code: String, encoding: String.Encoding, bom: [UInt8]) throws {
        let words = "Δοκιμή 测试 😀"
        let body = try #require(Self.wire(code, words).data(using: encoding))
        let message = try Parser().parse(Data(bom) + body)
        #expect(message.characterEncoding.wireValue == code)
        #expect(message["OBX-5"] == words)
        #expect(message.serialize() == body)  // the byte order kept; a byte-order mark dropped, as UTF-8's is
    }

    @Test("A UTF-16 batch file is read through the same detection")
    func wideBatch() throws {
        let text = "FHS|^~\\&|SND|FAC\rBHS|^~\\&|SND|FAC\r" + Self.wire("UNICODE UTF-16", "Δοκιμή") + "BTS|1\rFTS|1\r"
        let batch = try BatchParser().parse(try #require(text.data(using: .utf16LittleEndian)))
        #expect(batch.batches.first?.messages.first?["OBX-5"] == "Δοκιμή")
    }

    @Test("UNICODE reads as its bytes show: UTF-8 when MSH is ASCII bytes, UTF-16 when it is UTF-16 (R1)")
    func bareUnicode() throws {
        let words = "Δοκιμή"
        let utf8 = try Parser().parse(Data(Self.wire("UNICODE", words).utf8))
        #expect(utf8.characterEncoding == .utf8)
        #expect(utf8["OBX-5"] == words)
        let utf16 = try Parser().parse(Data([0xFF, 0xFE]) + (try #require(Self.wire("UNICODE", words).data(using: .utf16LittleEndian))))
        #expect(utf16.characterEncoding.wireValue == "UNICODE UTF-16")
        #expect(utf16["OBX-5"] == words)
    }

    @Test("A declaration the bytes contradict is refused")
    func wideMismatch() throws {
        // The declaration is refused for itself, not left to fail later as garbage text, at either parity.
        for text in ["x", "xy"] {
            #expect(throws: ParseError.unsupportedCharacterEncoding(declared: "UNICODE UTF-16")) {
                try Parser().parse(Data(Self.wire("UNICODE UTF-16", text).utf8))
            }
            #expect(throws: ParseError.unsupportedCharacterEncoding(declared: "UNICODE UTF-32")) {
                try Parser().parse(Data(Self.wire("UNICODE UTF-32", text + "zz").utf8))
            }
        }
        let latin1InUTF16 = try #require(Self.wire("8859/1", "x").data(using: .utf16BigEndian))
        #expect(throws: ParseError.self) { try Parser().parse(latin1InUTF16) }
        let utf32InUTF16 = try #require(Self.wire("UNICODE UTF-32", "x").data(using: .utf16BigEndian))
        #expect(throws: ParseError.self) { try Parser().parse(utf32InUTF16) }
    }

    @Test("A NUL character in UTF-16 text is refused, as in every other set")
    func wideNul() throws {
        let bytes = try #require(Self.wire("UNICODE UTF-16", "a\u{0}b").data(using: .utf16BigEndian))
        #expect(throws: ParseError.self) { try Parser().parse(bytes) }
    }
}

// MARK: - The Japanese sets (P10-4; owner rulings R2 and R3)

extension CharacterSetTests {
    /// The wire with `segment` text in place of `x` in OBX-5, as bytes: ASCII around `bytes`.
    static func wire(_ declared: String, replacingXWith bytes: [UInt8], version: String = "2.6") -> Data {
        var data = Data(wire(declared, "x", version: version).utf8)
        let at = data.lastIndex(of: UInt8(ascii: "x"))!
        data.replaceSubrange(at...at, with: bytes)
        return data
    }

    @Test("ISO IR14 (JIS X 0201): ASCII below 0x80, half-width katakana at 0xA1 to 0xDF, `\\` still the escape (R2)")
    func isoIR14() throws {
        // ﾃｽﾄ (half-width "test"): C3 BD C4.
        let bytes = Self.wire("ISO IR14", replacingXWith: [0xC3, 0xBD, 0xC4])
        let message = try Parser().parse(bytes)
        #expect(message.characterEncoding.wireValue == "ISO IR14")
        #expect(message["OBX-5"] == "ﾃｽﾄ")
        #expect(message.serialize() == bytes)
        #expect(message.characterEncoding.encodes("ﾃｽﾄ"))
        #expect(!message.characterEncoding.encodes("テ"))  // full-width katakana is JIS X 0208's
        // 0x5C reads as the escape delimiter, not as JIS X 0201's YEN SIGN.
        let escaped = try Parser().parse(Self.wire("ISO IR14", replacingXWith: Array("A\\F\\B".utf8)))
        #expect(escaped["OBX-5"] == "A|B")
        // 0x80 is outside JIS X 0201.
        #expect(throws: ParseError.self) { try Parser().parse(Self.wire("ISO IR14", replacingXWith: [0x80])) }
    }

    static let iso2022JP = encoding("ISO-2022-JP")

    @Test("ISO IR87 (JIS X 0208) as the first repetition reads as ISO-2022-JP and writes back (R3)")
    func isoIR87() throws {
        let bytes = try #require(Self.wire("ISO IR87", "検査").data(using: Self.iso2022JP))
        #expect(bytes.firstRange(of: Data([0x1B, 0x24, 0x42])) != nil)  // ESC $ B
        let message = try Parser().parse(bytes)
        #expect(message.characterEncoding.wireValue == "ISO IR87")
        #expect(message["OBX-5"] == "検査")
        #expect(message.serialize() == bytes)
        #expect(!message.characterEncoding.encodes("시"))
    }

    @Test("ISO IR87 as an alternate with MSH-20 ISO 2022-1994 reads as ISO-2022-JP (R3)")
    func isoIR87Alternate() throws {
        let text = "MSH|^~\\&|SND|FAC|RCV|FAC|20261201120000||ORU^R01^ORU_R01|P10|P|2.6||||||~ISO IR87||ISO 2022-1994\r"
            + "PID|1||1^^^H^MR\rOBR|1|P1\rOBX|1|ST|C^Code^L||検査\r"
        let message = try Parser().parse(try #require(text.data(using: Self.iso2022JP)))
        #expect(message.characterEncoding.wireValue == "ISO IR87")
        #expect(message["OBX-5"] == "検査")
    }

    @Test("ISO 2022 multi-byte designations in a message not read as ISO-2022-JP are refused, not misread")
    func iso2022Unannounced() throws {
        // ~ISO IR87 without MSH-20, and UTF-8 declared: the JIS bytes would collide with the delimiters.
        for declared in ["~ISO IR87", "UNICODE UTF-8"] {
            let bytes = try #require(Self.wire(declared, "検査").data(using: Self.iso2022JP))
            #expect(throws: ParseError.self, "\(declared)") { try Parser().parse(bytes) }
        }
    }

    @Test("ISO IR159 (JIS X 0212) reads as ISO-2022-JP-1; v2.3's JIS X 0202 as ISO-2022-JP (R3)")
    func isoIR159AndJISX0202() throws {
        // 丂 (U+4E02) is in JIS X 0212, not JIS X 0208.
        let jp1 = try #require(Self.wire("ISO IR159", "丂").data(using: Self.encoding("ISO-2022-JP-1")))
        let supplementary = try Parser().parse(jp1)
        #expect(supplementary.characterEncoding.wireValue == "ISO IR159")
        #expect(supplementary["OBX-5"] == "丂")
        #expect(supplementary.serialize() == jp1)
        let v23 = try #require(Self.wire("JIS X 0202", "検査", version: "2.3").data(using: Self.iso2022JP))
        #expect(try Parser().parse(v23)["OBX-5"] == "検査")
    }

    @Test("JAS2020 (v2.3 only) stays refused: its byte form is not one the platform reads")
    func jas2020() {
        #expect(CharacterEncoding.from(mshField18: "JAS2020") == nil)
    }
}
