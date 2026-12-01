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
