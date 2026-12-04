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
        let text = Self.wire("8859/5", "x").replacingOccurrences(of: "C^Code^L", with: "C^Проверка^L")
        let bytes = try #require(text.data(using: Self.encoding("ISO-8859-5")))
        let out = Anonymiser(key: 7).anonymise(try Parser().parse(bytes)).serialize()
        #expect(try Parser().parse(out).characterEncoding.wireValue == "8859/5")
        // The code's text is kept, so its ISO 8859-5 bytes are in the output; a UTF-8 fallback would differ.
        #expect(out.firstRange(of: try #require("Проверка".data(using: Self.encoding("ISO-8859-5")))) != nil)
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
        // The public decode refuses it for itself, not only the parser's ISO 2022 check.
        #expect(CharacterEncoding.ksX1001.decode(Data([0x1B, 0x24, 0x29, 0x43, 0x0E, 0x3D, 0x43, 0x0F])) == nil)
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
        #expect(batch.batches.first?.messages.first?.characterEncoding == .utf16LittleEndian)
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

    // #73 reads the sets P10 withdrew (owner, 2 Dec): the guards that pinned the refusal now pin the reading.
    @Test("Table 0211's ISO 2022 codes and v2.3's JIS names are read (#73)",
          arguments: [("ISO IR87", true), ("JIS X 0202", true), ("JIS X 0208-1990", true), ("ISO IR159", false), ("JIS X 0212-1990", false)])
    func iso2022Read(code: String, declaresKanji: Bool) throws {
        let bytes = try #require(Self.wire(code, "検査").data(using: Self.iso2022JP))
        let message = try Parser().parse(bytes)
        #expect(message["OBX-5"] == "検査")
        // JIS X 0208 kanji under ISO IR159 alone is a switch to a set MSH-18 does not name.
        let faults = Validator().validate(message).issues.filter { if case .characterSetFault = $0.code { true } else { false } }
        #expect(faults.map(\.code) == (declaresKanji ? [] : [.characterSetFault(.undeclaredSet)]))
    }

    @Test("ISO-2022-JP is not a Table 0211 code and stays refused by name")
    func iso2022JPName() throws {
        let bytes = try #require(Self.wire("ISO-2022-JP", "検査").data(using: Self.iso2022JP))
        #expect(throws: ParseError.unsupportedCharacterEncoding(declared: "ISO-2022-JP")) { try Parser().parse(bytes) }
    }

    @Test("ISO 2022 designations: read on both parse paths under a one-byte default (an unvalued first repetition is ASCII), refused under UTF-8")
    func iso2022Designations() throws {
        // ESC $ B (JIS X 0208), ESC ( J (JIS-Roman), ESC ( I (katakana; ﾜ is 0x5C).
        let kanji = try #require(String(data: Data([0x1B, 0x24, 0x42, 0x38, 0x21, 0x1B, 0x28, 0x42]), encoding: Self.iso2022JP))
        let switches: [([UInt8], String)] = [([0x1B, 0x24, 0x42, 0x38, 0x21, 0x1B, 0x28, 0x42], kanji),
                                             ([0x1B, 0x28, 0x4A, 0x41, 0x1B, 0x28, 0x42], "A"), ([0x1B, 0x28, 0x49, 0x5C, 0x1B, 0x28, 0x42], "ﾜ")]
        for (bytes, value) in switches {
            for declared in ["ASCII", "~ISO IR87", "ISO IR14"] {
                let message = try Parser().parse(Self.wire(declared, replacingXWith: bytes))
                #expect(message["OBX-5"] == value, "\(declared)")
            }
            let utf8 = Self.wire("UNICODE UTF-8", replacingXWith: bytes)
            #expect(throws: ParseError.unsupportedCharacterEncoding(declared: "ISO 2022-1994")) { try Parser().parse(utf8) }
            // A String spelling the escapes reads as the bytes it spells (owner, 2 Dec).
            let text = String(decoding: Self.wire("ASCII", replacingXWith: bytes), as: UTF8.self)
            #expect(try Parser().parse(text)["OBX-5"] == value)
        }
        // An unvalued first repetition is ASCII when the message switches (2.15.9.18 b; owner, 2 Dec), UTF-8 otherwise (#17).
        #expect(try Parser().parse(Self.wire("~ISO IR87", replacingXWith: switches[0].0)).characterEncoding == .ascii)
        #expect(try Parser().parse(Self.wire("~ISO IR87", replacingXWith: Array("x".utf8))).characterEncoding == .utf8)
    }

    @Test("v2.3's JIS X 0201-1976 names ISO IR14")
    func jisX0201v23() {
        #expect(CharacterEncoding.from(mshField18: "JIS X 0201-1976") == .isoIR14)
    }

    @Test("JAS2020 (v2.3 only) stays refused: its byte form is not one the platform reads")
    func jas2020() {
        #expect(CharacterEncoding.from(mshField18: "JAS2020") == nil)
    }
}

// MARK: - Review fixes (P10-6)

extension CharacterSetTests {
    @Test("encodes and encode hold to a true round trip: a character the platform would write as something else is refused")
    func encodesRoundTrip() throws {
        for (encoding, text) in [(CharacterEncoding.iso8859_3, "Œuvre"), (.iso8859_4, "Œ"), (.cns11643, "Ĳ"), (.big5, "①")] {
            #expect(!encoding.encodes(text), "\(encoding.wireValue) \(text)")
            #expect(encoding.encode(text) == nil, "\(encoding.wireValue) \(text)")
        }
        var message = try Parser().parse(try #require(Self.wire("8859/3", "Ĉiuĵaŭde").data(using: Self.encoding("ISO-8859-3"))))
        #expect(throws: MessageEditError.self) { try message.set("Œuvre", at: try Path("OBX-5")) }
    }

    /// Each multi-byte set and UTF form, its words' bytes located in the data independently.
    static let mapped: [(code: String, encoding: String.Encoding, bom: [UInt8], words: String)] = [
        ("GB 18030-2000", encoding("GB18030"), [], "测试 😀"), ("BIG-5", encoding("Big5"), [], "測試許功"),
        ("KS X 1001", encoding("EUC-KR"), [], "시험"), ("CNS 11643-1992", encoding("EUC-TW"), [], "測試"),
        ("CNS 11643-1992", encoding("EUC-TW"), [], "乂測"),  // 乂 is plane 2: 8E A2 A1 A1
        ("UNICODE UTF-16", .utf16LittleEndian, [0xFF, 0xFE], "Δοκιμή 😀"), ("UNICODE UTF-16", .utf16BigEndian, [], "測試"),
        ("UNICODE UTF-32", .utf32BigEndian, [0x00, 0x00, 0xFE, 0xFF], "测试"),
    ]

    @Test("The source map gives each value's bytes in every multi-byte set and UTF form", arguments: mapped)
    func sourceMapWidths(code: String, encoding: String.Encoding, bom: [UInt8], words: String) throws {
        let data = Data(bom) + (try #require(Self.wire(code, words + "|after").data(using: encoding)))
        let (message, map) = try Parser().parseWithSourceMap(data)
        #expect(message["OBX-5"] == words)
        let wordBytes = try #require(words.data(using: encoding))
        let expected = try #require(data.firstRange(of: wordBytes))
        #expect(map.range(of: WireLocation(segmentID: "OBX", segmentIndex: 1, fieldIndex: 5)) == expected.lowerBound - data.startIndex..<expected.upperBound - data.startIndex)
        let after = try #require(map.range(of: WireLocation(segmentID: "OBX", segmentIndex: 1, fieldIndex: 6)))
        #expect(after.count == (try #require("after".data(using: encoding))).count)
        let utf16 = map.utf16Range(expected.lowerBound..<expected.upperBound)
        let start = try #require(map.text.range(of: words))
        #expect(utf16 == start.lowerBound.utf16Offset(in: map.text)..<start.upperBound.utf16Offset(in: map.text))
        // A bound inside a character moves back to the character's first byte.
        #expect(map.utf16Range(expected.lowerBound + 1..<expected.upperBound) == utf16)
    }

    @Test("An MSH-18 edit keeps a UTF-16 message's byte order when it names that form or UNICODE")
    func wideEditKeepsOrder() throws {
        let bytes = Data([0xFF, 0xFE]) + (try #require(Self.wire("UNICODE UTF-16", "Δ").data(using: .utf16LittleEndian)))
        for value in ["UNICODE UTF-16", "UNICODE"] {
            var message = try Parser().parse(bytes)
            try message.set(value, at: try Path("MSH-18"))
            #expect(message.characterEncoding == .utf16LittleEndian, "\(value)")
        }
    }

    @Test("The streaming batch parser reads UTF-16 and UTF-32 as Parser does (#85; StreamingBatchWideTests)")
    func streamingReadsWide() throws {
        for (code, encoding) in [("UNICODE UTF-16", String.Encoding.utf16LittleEndian), ("UNICODE UTF-32", .utf32BigEndian)] {
            var parser = StreamingBatchParser()
            let data = try #require(Self.wire(code, "Δ").data(using: encoding))
            #expect(try parser.feed(data) + parser.finish() == [try Parser().parse(data)], "\(code)")
        }
    }

    @Test("A byte-order mark alone is empty input; an unvalued MSH-18 over UTF-16 bytes reads as the bytes show")
    func wideEdges() throws {
        #expect(throws: ParseError.emptyInput) { try Parser().parse(Data([0xFF, 0xFE])) }
        #expect(throws: ParseError.emptyInput) { try Parser().parse(Data([0x00, 0x00, 0xFE, 0xFF])) }
        let unvalued = try Parser().parse(try #require(Self.wire("", "Δ").data(using: .utf16BigEndian)))
        #expect(unvalued.characterEncoding == .utf16BigEndian)
        #expect(unvalued["OBX-5"] == "Δ")
    }
}

// MARK: - Re-review fixes (P10-7)

extension CharacterSetTests {
    /// The ASCII wire, its OBX-5 bytes replaced by `value` and OBX-6 holding `after` in `encoding`.
    static func wire(_ declared: String, rawOBX5 value: [UInt8], after: String, encoding: String.Encoding) throws -> Data {
        let head = Data(wire(declared, "x").utf8)
        let at = head.lastIndex(of: UInt8(ascii: "x"))!
        return head[..<at] + Data(value) + Data("|".utf8) + (try #require(after.data(using: encoding))) + Data("\r".utf8)
    }

    @Test("The source map stays aligned where a set reads a single non-ASCII byte as a character")
    func sourceMapSingleBytes() throws {
        // GB 18030 reads 0x80 as €, one byte; EUC-TW reads 0x85 as U+0085, one byte.
        for (code, iana, byte) in [("GB 18030-2000", "GB18030", UInt8(0x80)), ("CNS 11643-1992", "EUC-TW", UInt8(0x85))] {
            let data = try Self.wire(code, rawOBX5: [byte], after: "測試", encoding: Self.encoding(iana))
            let (_, map) = try Parser().parseWithSourceMap(data)
            let wordBytes = try #require("測試".data(using: Self.encoding(iana)))
            let expected = try #require(data.firstRange(of: wordBytes))
            #expect(map.range(of: WireLocation(segmentID: "OBX", segmentIndex: 1, fieldIndex: 6)) == expected, "\(code)")
            #expect(map.range(of: WireLocation(segmentID: "OBX", segmentIndex: 1, fieldIndex: 5))?.count == 1, "\(code)")
        }
    }

    @Test("A UTF-16 or UTF-32 body that is not whole units is refused as truncated")
    func wideStrayByte() throws {
        let body = try #require(Self.wire("UNICODE UTF-16", "AB").data(using: .utf16LittleEndian))
        #expect(throws: ParseError.self) { try Parser().parse(Data([0xFF, 0xFE]) + body + Data([0x0A])) }
        let body32 = try #require(Self.wire("UNICODE UTF-32", "AB").data(using: .utf32BigEndian))
        #expect(throws: ParseError.self) { try Parser().parse(body32 + Data([0x00, 0x0A])) }
    }

    @Test("An MSH-18 edit naming the other byte order switches to it")
    func wideEditOtherOrder() throws {
        let bytes = try #require(Self.wire("UNICODE UTF-16", "Δ").data(using: .utf16BigEndian))
        var message = try Parser().parse(bytes)
        try message.set("UTF-16LE", at: try Path("MSH-18"))
        #expect(message.characterEncoding == .utf16LittleEndian)
    }

    @Test("ISO 2022 designations are refused in UTF-16 bytes too")
    func wideISO2022() throws {
        let bytes = try #require(Self.wire("UNICODE UTF-16", "a\u{1B}(Jb").data(using: .utf16LittleEndian))
        #expect(throws: ParseError.unsupportedCharacterEncoding(declared: "ISO 2022-1994")) { try Parser().parse(bytes) }
    }

    @Test("A later message in a UTF-16 batch that names another set is refused, as its bytes alone would be")
    func wideBatchOtherSet() throws {
        let text = "FHS|^~\\&|SND|FAC\rBHS|^~\\&|SND|FAC\r" + Self.wire("UNICODE UTF-16", "Δ") + Self.wire("8859/1", "x") + "BTS|2\rFTS|1\r"
        #expect(throws: ParseError.unsupportedCharacterEncoding(declared: "8859/1")) {
            try BatchParser().parse(try #require(text.data(using: .utf16LittleEndian)))
        }
    }

    @Test("A UTF-16 stream shorter than twelve bytes is read at finish, with Parser's error for the same bytes (#85)")
    func streamingShortWide() throws {
        let bytes = Data([0xFF, 0xFE, 0x4D, 0x00])
        var parser = StreamingBatchParser()
        #expect(try parser.feed(bytes).isEmpty)
        var streamed: ParseError?, parsed: ParseError?
        do { _ = try parser.finish() } catch { streamed = error }
        do { _ = try Parser().parse(bytes) } catch { parsed = error }
        #expect(streamed != nil && streamed == parsed)
    }

    @Test("GB 18030 writes a value that starts with U+FEFF")
    func gb18030LeadingFEFF() {
        #expect(CharacterEncoding.gb18030.encodes("\u{FEFF}x"))
        #expect(CharacterEncoding.gb18030.encode("\u{FEFF}x").flatMap(CharacterEncoding.gb18030.decode) == "\u{FEFF}x")
    }
}
