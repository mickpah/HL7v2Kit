// ISO2022ReadingTests.swift
// #73 (P12-1): the ISO 2022 state machine. Synthetic bytes, no patient data. Expected kanji come from the platform's
// own ISO-2022-JP decoder, apart from the code under test.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("ISO 2022 reading (#73)")
struct ISO2022ReadingTests {
    static let esc: UInt8 = 0x1B
    static let toASCII: [UInt8] = [esc, 0x28, 0x42]
    static let toKanji: [UInt8] = [esc, 0x24, 0x42]
    static let delimiters: Set<UInt8> = [0x7C, 0x5E, 0x7E, 0x5C, 0x26]

    static func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }
    static func platform(_ bytes: [UInt8]) -> String { String(data: Data(bytes), encoding: .iso2022JP) ?? "?" }
    static func read(_ bytes: [UInt8], _ defaultSet: CharacterEncoding = .ascii, declared: Set<ISO2022Set>? = nil) -> ISO2022Reading {
        ISO2022.read(Data(bytes), defaultSet: defaultSet, delimiters: delimiters, declared: declared)
    }

    @Test("Each G0 designation reads its set, and ESC ( B returns to ASCII")
    func designations() {
        let kanji = Self.toKanji + [0x30, 0x21] + Self.toASCII
        #expect(Self.read(Self.ascii("A") + kanji + Self.ascii("B")).text == "A亜B")
        #expect(Self.read([Self.esc, 0x24, 0x40, 0x30, 0x21] + Self.toASCII).text == "亜")
        #expect(Self.read([Self.esc, 0x28, 0x4A, 0x41, 0x5C, 0x7E] + Self.toASCII).text == "A¥‾")
        #expect(Self.read([Self.esc, 0x28, 0x49, 0x31, 0x5E] + Self.toASCII).text == "ｱﾞ")
        #expect(Self.read([Self.esc, 0x24, 0x28, 0x44, 0x30, 0x21] + Self.toASCII).text == "丂")
        for bytes in [kanji, [Self.esc, 0x28, 0x4A, 0x41] + Self.toASCII] {
            #expect(Self.read(bytes).faults.isEmpty)
        }
    }

    @Test("A G1 designation reads bytes above 0x9F in its set: the ISO 8859 parts and JIS X 0201 katakana")
    func g1() {
        #expect(Self.read([Self.esc, 0x2D, 0x46, 0xE1, 0xE2]).text == "αβ")
        #expect(Self.read([Self.esc, 0x2D, 0x41, 0xE9]).text == "é")
        #expect(Self.read([Self.esc, 0x2D, 0x4C, 0xB0]).text == "А")
        #expect(Self.read([Self.esc, 0x29, 0x49, 0xB1]).text == "ｱ")
        #expect(Self.read([Self.esc, 0x2D, 0x46, 0xE1] + Self.toASCII).faults.isEmpty)
        // A switch to ASCII is the return to the default, G1 included.
        #expect(Self.read([Self.esc, 0x2D, 0x46, 0xE1] + Self.toASCII + [0xE9], .iso8859_1).text == "αé")
    }

    @Test("A kanji whose bytes equal a delimiter stays one character (defect 3's cause)")
    func delimiterBytesInKanji() {
        for low: UInt8 in [0x7C, 0x5E, 0x7E, 0x5C, 0x26] {
            let bytes = Self.toKanji + [0x30, low] + Self.toASCII
            let reading = Self.read(Self.ascii("|") + bytes + Self.ascii("|"))
            #expect(reading.text == "|" + Self.platform(bytes) + "|", "0x30\(String(low, radix: 16))")
            #expect(reading.text.unicodeScalars.count == 3)
            #expect(reading.faults.isEmpty)
        }
    }

    @Test("A byte above 0x7F under a 7-bit default is a fault, not Latin-1 (defect 1); an 8-bit default reads it")
    func eightBit() {
        let under7 = Self.read(Self.ascii("A") + [0xE9] + Self.ascii("B"))
        #expect(under7.faults == [ISO2022Fault(kind: .eightBitByte, byteOffset: 1)])
        #expect(!under7.text.contains("é"))
        let latin = Self.read(Self.ascii("Caf") + [0xE9] + Self.ascii("|") + Self.toKanji + [0x30, 0x21] + Self.toASCII, .iso8859_1)
        #expect(latin.text == "Café|亜")
        #expect(latin.faults.isEmpty)
    }

    @Test("JIS-Roman's 0x5C and 0x7E are yen and overline, not delimiters (defect 2)")
    func jisRoman() {
        let reading = Self.read([Self.esc, 0x28, 0x4A, 0x5C, 0x7E] + Self.toASCII + Self.ascii("|\\~"))
        #expect(reading.text == "¥‾|\\~")
    }

    @Test("A value left in a switched set at a delimiter or terminator: the run ends there, the byte is read in ASCII, and a fault names it")
    func notReturned() {
        let pipe = Self.read(Self.toKanji + [0x30, 0x21, 0x7C] + Self.ascii("B"))
        #expect(pipe.text == "亜|B")
        #expect(pipe.faults == [ISO2022Fault(kind: .notReturned, byteOffset: 5)])
        let cr = Self.read([Self.esc, 0x28, 0x49, 0x31, 0x0D] + Self.ascii("PID"))
        #expect(cr.text == "ｱ\rPID")
        #expect(cr.faults == [ISO2022Fault(kind: .notReturned, byteOffset: 4)])
        // Katakana G0 holds 0x21 to 0x5F: a `|` there is not katakana.
        let kana = Self.read([Self.esc, 0x28, 0x49, 0x31, 0x7C])
        #expect(kana.text == "ｱ|")
        #expect(kana.faults == [ISO2022Fault(kind: .notReturned, byteOffset: 4)])
        // A G1 set other than the default's, still designated at a delimiter.
        let greek = Self.read([Self.esc, 0x2D, 0x46, 0xE1, 0x7C, 0xE9], .iso8859_1)
        #expect(greek.text == "α|é")
        #expect(greek.faults == [ISO2022Fault(kind: .notReturned, byteOffset: 4)])
    }

    @Test("A pair the set does not define is a fault; the bytes ending switched are a fault")
    func undefinedAndEnd() {
        // Row 9 is unassigned in JIS X 0208.
        let undefined = Self.read(Self.toKanji + [0x29, 0x21] + Self.toASCII)
        #expect(undefined.faults == [ISO2022Fault(kind: .undefinedPair, byteOffset: 3)])
        #expect(undefined.text == "\u{FFFD}")
        let open = Self.read(Self.toKanji + [0x30, 0x21])
        #expect(open.text == "亜")
        #expect(open.faults == [ISO2022Fault(kind: .endsSwitched, byteOffset: 5)])
    }

    @Test("A designation MSH-18 does not name is a fault; one HL7 does not list is refused as unknown")
    func undeclaredAndUnknown() {
        let undeclared = Self.read([Self.esc, 0x24, 0x28, 0x44, 0x30, 0x21] + Self.toASCII, declared: [.jisX0208])
        #expect(undeclared.faults == [ISO2022Fault(kind: .undeclaredSet, byteOffset: 0)])
        let korean = Self.read([Self.esc, 0x24, 0x29, 0x43] + Self.ascii("A"))
        #expect(korean.faults.map(\.kind) == [.unknownDesignation])
        #expect(Self.read(Self.toKanji + [0x30, 0x21] + Self.toASCII, declared: [.jisX0208]).faults.isEmpty)
    }

    @Test("Byte widths cover every byte: a switch counts on the character after it, a return on the character before it")
    func widths() {
        let bytes = Self.ascii("A|") + Self.toKanji + [0x30, 0x21, 0x30, 0x22] + Self.toASCII + Self.ascii("|")
        let reading = Self.read(bytes)
        #expect(reading.text == "A|亜唖|")
        #expect(reading.scalarWidths == [1, 1, 5, 5, 1])
        #expect(reading.scalarWidths.reduce(0, +) == bytes.count)
    }

    @Test("The MSH probe reads MSH-18 past kanji in MSH-3 whose bytes hold a field separator (defect 3)")
    func probe() {
        let kanji = Self.toKanji + [0x30, 0x7C] + Self.toASCII
        let wire = Self.ascii("MSH|^~\\&|") + kanji + Self.ascii("|B|C|D|20260101||ADT^A01|1|P|2.5.1|||||AU|8859/1~ISO IR87|ISO 2022-1994\r")
        #expect(CharacterEncoding.declaredName(in: ISO2022.probe(Data(wire), hl7: false)) == "8859/1")
        // The Latin-1 view it replaces reads the field after MSH-18.
        #expect(CharacterEncoding.declaredName(in: String(data: Data(wire), encoding: .isoLatin1)!) != "8859/1")
    }
}
