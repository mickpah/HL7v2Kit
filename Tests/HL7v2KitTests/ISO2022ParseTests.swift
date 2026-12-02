// ISO2022ParseTests.swift
// #73 (P12-2a): parsing messages that switch character sets with ISO 2022 escapes. Synthetic messages, no patient
// data. Kanji bytes come from the platform's own ISO-2022-JP encoder, apart from the code under test.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("ISO 2022 switching in parsed messages (#73)")
struct ISO2022ParseTests {
    static let esc: UInt8 = 0x1B
    static func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }
    static func jp(_ text: String) -> [UInt8] { Array(text.data(using: .iso2022JP)!) }
    // The kanji JIS X 0208 codes 0x307C (its second byte is `|`).
    static let pipeKanji = String(data: Data([esc, 0x24, 0x42, 0x30, 0x7C, esc, 0x28, 0x42]), encoding: .iso2022JP)!

    static func header(_ msh18: String, msh20: String = "", version: String = "2.5.1", msh3: [UInt8] = Array("A".utf8)) -> [UInt8] {
        ascii("MSH|^~\\&|") + msh3 + ascii("|B|C|D|20260101||ADT^A01|1|P|\(version)||||||\(msh18)||\(msh20)\r")
    }
    static func pid(_ name: [UInt8]) -> [UInt8] { ascii("PID|1||X^^^H^MR||") + name + ascii("||19800101|F\r") }
    static func parse(_ bytes: [UInt8], _ options: ParserOptions = .default) throws -> Message {
        try Parser(options: options).parse(Data(bytes))
    }
    static func faults(_ message: Message) -> [ValidationIssue] {
        Validator().validate(message).issues.filter { if case .characterSetFault = $0.code { true } else { false } }
    }

    @Test("MSH-18 ISO IR87: kanji read, a kanji whose bytes hold `|` stays in its component, and nothing is reported")
    func isoIR87Default() throws {
        let message = try Self.parse(Self.header("ISO IR87") + Self.pid(Self.jp("山田" + Self.pipeKanji) + Self.ascii("^") + Self.jp("太郎")))
        #expect(message.characterEncoding == .isoIR87)
        #expect(message["PID-5.1"] == "山田" + Self.pipeKanji)
        #expect(message["PID-5.2"] == "太郎")
        #expect(message["PID-7"] == "19800101")
        let issues = Validator().validate(message).issues
        #expect(!issues.contains { if case .characterSetFault = $0.code { true } else if case .characterNotEncodable = $0.code { true } else { false } })
    }

    @Test("An 8859/1 default with an ISO IR87 alternate under ISO 2022-1994 reads both; the alternates and the scheme are read from MSH-18 and MSH-20")
    func alternate() throws {
        let name = Self.ascii("Caf") + [0xE9] + Self.ascii("^") + Self.jp("太郎")
        let message = try Self.parse(Self.header("8859/1~ISO IR87", msh20: "ISO 2022-1994") + Self.pid(name))
        #expect(message.characterEncoding == .iso8859_1)
        #expect(message.alternateCharacterSets == [.isoIR87])
        #expect(message.characterSetSwitching == .iso2022)
        #expect(message["PID-5.1"] == "Café")
        #expect(message["PID-5.2"] == "太郎")
        #expect(Validator().validate(message).issues.allSatisfy {
            if case .characterNotEncodable = $0.code { false } else if case .characterSetFault = $0.code { false } else { true }
        })
    }

    @Test("`~ISO IR87` with `ISO 2022-1994`: an unvalued first repetition is ASCII when the message switches (2.15.9.18 b; owner, 2 Dec)")
    func unvaluedFirst() throws {
        let message = try Self.parse(Self.header("~ISO IR87", msh20: "ISO 2022-1994") + Self.pid(Self.jp("山田") + Self.ascii("^") + Self.jp("太郎")))
        #expect(message.characterEncoding == .ascii)
        #expect(message.alternateCharacterSets == [.isoIR87])
        #expect(message["PID-5.2"] == "太郎")
        #expect(Self.faults(message).isEmpty)
    }

    @Test("MSH-18 is found past kanji in MSH-3 whose bytes hold a field separator (P10 defect 3)")
    func kanjiInMSH3() throws {
        let message = try Self.parse(Self.header("ISO IR87", msh3: Self.jp(Self.pipeKanji)) + Self.pid(Self.ascii("Y^Z")))
        #expect(message.characterEncoding == .isoIR87)
        #expect(message["MSH-3"] == Self.pipeKanji)
        #expect(message["MSH-4"] == "B")
    }

    @Test("An ISO 8859 G1 switch, JIS X 0212 under ISO IR159, and v2.3's JIS X 0202 with katakana and supplementary kanji")
    func otherSets() throws {
        let g = try Self.parse(Self.header("8859/1~8859/7", msh20: "ISO 2022-1994") + Self.pid([Self.esc, 0x2D, 0x46, 0xE1, 0xE2, Self.esc, 0x28, 0x42]))
        #expect(g["PID-5"] == "αβ")
        let supplementary: [UInt8] = [Self.esc, 0x24, 0x28, 0x44, 0x30, 0x21, Self.esc, 0x28, 0x42]
        let s = try Self.parse(Self.header("ISO IR159") + Self.pid(supplementary))
        #expect(s.characterEncoding == .isoIR159)
        #expect(s["PID-5"] == "丂")
        let katakana: [UInt8] = [Self.esc, 0x28, 0x49, 0x31, Self.esc, 0x28, 0x42]
        let j = try Self.parse(Self.header("JIS X 0202", version: "2.3") + Self.pid(katakana + Self.ascii("^") + supplementary))
        #expect(j.characterEncoding == .jisX0202)
        #expect(j["PID-5.1"] == "ｱ")
        #expect(j["PID-5.2"] == "丂")
        #expect(Self.faults(j).isEmpty)
    }

    @Test("Table 0211's codes and v2.3's names map to the new sets, and back to their codes")
    func names() {
        for (name, set) in [("ISO IR87", CharacterEncoding.isoIR87), ("ISO-IR-87", .isoIR87), ("JIS X 0208-1990", .isoIR87),
                            ("ISO IR159", .isoIR159), ("JIS X 0212-1990", .isoIR159), ("JIS X 0202", .jisX0202)] {
            #expect(CharacterEncoding.from(mshField18: name) == set, "\(name)")
        }
        #expect([CharacterEncoding.isoIR87, .isoIR159, .jisX0202].map(\.wireValue) == ["ISO IR87", "ISO IR159", "JIS X 0202"])
    }

    @Test("A value left switched at a delimiter: strict refuses at its byte; lenient reads it and the validator reports it there")
    func notReturned() throws {
        let head = Self.header("ISO IR87") + Self.ascii("PID|1||X^^^H^MR||")
        let wire = head + [Self.esc, 0x24, 0x42, 0x30, 0x21] + Self.ascii("|Y||19800101|F\r")
        #expect(throws: ParseError.characterSetFault(.notReturned, atByte: head.count + 5)) { try Self.parse(wire, .strict) }
        let message = try Self.parse(wire)
        #expect(message["PID-5"] == "亜")
        #expect(message["PID-6"] == "Y")
        let reported = Self.faults(message)
        #expect(reported.map(\.code) == [.characterSetFault(.notReturned)])
        #expect(reported.first?.location.segmentID == "PID")
        #expect(reported.first?.location.fieldIndex == 5)
        #expect(reported.first?.severity == .error)
    }

    @Test("A set MSH-18 does not name, and an alternate switched to without MSH-20's scheme: strict refuses, lenient reports")
    func undeclared() throws {
        let supplementary: [UInt8] = [Self.esc, 0x24, 0x28, 0x44, 0x30, 0x21, Self.esc, 0x28, 0x42]
        let head = Self.header("ISO IR87") + Self.ascii("PID|1||X^^^H^MR||")
        let set = head + supplementary + Self.ascii("\r")
        #expect(throws: ParseError.characterSetFault(.undeclaredSet, atByte: head.count)) { try Self.parse(set, .strict) }
        #expect(try Self.faults(Self.parse(set)).map(\.code) == [.characterSetFault(.undeclaredSet)])

        let schemeHead = Self.header("8859/1~ISO IR87") + Self.ascii("PID|1||X^^^H^MR||")
        let scheme = schemeHead + Self.jp("太郎") + Self.ascii("\r")
        #expect(throws: ParseError.characterSetFault(.undeclaredScheme, atByte: schemeHead.count)) { try Self.parse(scheme, .strict) }
        let lenient = try Self.parse(scheme)
        #expect(lenient["PID-5"] == "太郎")
        #expect(Self.faults(lenient).map(\.code) == [.characterSetFault(.undeclaredScheme)])
    }

    @Test("A byte above 0x7F under ISO IR87 is a fault, not Latin-1 (P10 defect 1)")
    func eightBit() throws {
        let head = Self.header("ISO IR87") + Self.ascii("PID|1||X^^^H^MR||Caf")
        let wire = head + [0xE9] + Self.ascii("\r")
        #expect(throws: ParseError.characterSetFault(.eightBitByte, atByte: head.count)) { try Self.parse(wire, .strict) }
        let message = try Self.parse(wire)
        #expect(message["PID-5"] != "Café")
        #expect(Self.faults(message).map(\.code) == [.characterSetFault(.eightBitByte)])
    }

    @Test("Escapes HL7 does not list, and escapes under a multi-byte or Unicode default, stay refused under every policy")
    func refused() {
        let korean = Self.header("ISO IR87") + Self.pid([Self.esc, 0x24, 0x29, 0x43] + Self.ascii("A"))
        let utf8 = Self.header("UNICODE UTF-8") + Self.pid(Self.jp("太郎"))
        for wire in [korean, utf8] {
            for options in [ParserOptions.default, .strict] {
                #expect(throws: ParseError.unsupportedCharacterEncoding(declared: "ISO 2022-1994")) { try Self.parse(wire, options) }
            }
        }
    }
}
