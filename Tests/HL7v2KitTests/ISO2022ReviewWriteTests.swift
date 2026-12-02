// ISO2022ReviewWriteTests.swift
// #73, the P12 review's findings on writing, edits and the other parse paths (P12-6b). Synthetic messages, no
// patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("ISO 2022 writing, edits and paths, review fixes (#73)")
struct ISO2022ReviewWriteTests {
    static let esc: UInt8 = 0x1B
    static func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }
    static func jp(_ text: String) -> [UInt8] { Array(text.data(using: .iso2022JP)!) }
    static func jis(_ text: String) -> [UInt8] { Array(text.data(using: .iso2022JP)!.dropFirst(3).dropLast(3)) }
    static func header(_ msh18: String, msh20: String = "", version: String = "2.5.1", id: String = "1") -> [UInt8] {
        ascii("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|\(id)|P|\(version)||||||\(msh18)||\(msh20)\r")
    }
    static func pid(_ name: [UInt8]) -> [UInt8] { ascii("PID|1||X^^^H^MR||") + name + ascii("\r") }
    static func faults(_ message: Message) -> [ValidationIssue] {
        Validator().validate(message).issues.filter { if case .characterSetFault = $0.code { true } else { false } }
    }

    @Test("Findings 2 and 6: BatchParser reads each message under its own header, a lenient fault's U+FFFD included")
    func batchPerMessage() throws {
        let latin = Self.header("8859/1", id: "1") + Self.pid(Self.ascii("Caf") + [0xE9])
        let kanji = Self.header("8859/1~ISO IR87", msh20: "ISO 2022-1994", id: "2") + Self.pid(Self.jp("太郎"))
        let faulty = Self.header("ISO IR87", id: "3") + Self.pid([Self.esc, 0x24, 0x42, 0x29, 0x21, 0x30, 0x21, Self.esc, 0x28, 0x42])
        let escapes = Self.header("ASCII~ISO IR87", msh20: "2.3", id: "4") + Self.pid(Self.ascii("\\M2442\\") + Self.jis("花子") + Self.ascii("\\C2842\\"))
        let file = Self.ascii("FHS|^~\\&\rBHS|^~\\&\r") + latin + kanji + faulty + escapes + Self.ascii("BTS|4\rFTS|1\r")
        let messages = try BatchParser().parse(Data(file)).batches.flatMap(\.messages)
        #expect(messages.map { $0["PID-5"] } == ["Café", "太郎", "\u{FFFD}亜", "花子"])
        #expect(messages.map { Self.faults($0).map(\.code) } == [[], [], [.characterSetFault(.undefinedCode)], []])
        #expect(messages.map(\.characterEncoding) == [.iso8859_1, .iso8859_1, .isoIR87, .ascii])
        // Strict refuses the faulty message, at its byte in the file.
        let at = Self.ascii("FHS|^~\\&\rBHS|^~\\&\r").count + latin.count + kanji.count + faulty.count - 1 - 7
        #expect(throws: ParseError.characterSetFault(.undefinedCode, atByte: at)) { try BatchParser(options: .strict).parse(Data(file)) }
    }

    @Test("Finding 5: a message read with HL7's escapes is written back with them, an ISO 2022 default and v2.3 included")
    func hl7SchemeKept() throws {
        let underIR87 = Self.header("ISO IR87", msh20: "2.3") + Self.pid(Self.ascii("\\M2442\\") + Self.jis("太郎") + Self.ascii("\\C2842\\"))
        #expect(try [UInt8](Parser().parse(Data(underIR87)).serialize()) == underIR87)
        let v23 = Self.header("ASCII~ISO IR87", version: "2.3") + Self.pid(Self.ascii("\\M2442\\") + Self.jis("太郎") + Self.ascii("\\C2842\\"))
        #expect(try [UInt8](Parser().parse(Data(v23)).serialize()) == v23)
        let v23Raw = Self.header("ASCII~ISO IR87", version: "2.3") + Self.pid(Self.jp("太郎"))
        #expect(try [UInt8](Parser().parse(Data(v23Raw)).serialize()) == v23Raw)
    }

    @Test("Finding 7: the String path reads HL7's escapes as the Data path does, and strict refuses an undeclared scheme")
    func stringPath() throws {
        let bytes = Self.header("ASCII~ISO IR87", msh20: "2.3") + Self.pid(Self.ascii("\\M2442\\0!\\C2842\\"))
        #expect(try Parser().parse(String(decoding: bytes, as: UTF8.self))["PID-5"] == "亜")
        let decoded = String(decoding: Self.header("8859/1~ISO IR87") + Self.ascii("PID|1||X^^^H^MR||"), as: UTF8.self) + "太郎\r"
        #expect(throws: ParseError.self) { try Parser(options: .strict).parse(decoded) }
        #expect(try Parser().parse(decoded)["PID-5"] == "太郎")
    }

    @Test("Finding 8: an edit that fixes what a fault reported drops the fault")
    func faultsCleared() throws {
        var message = try Parser().parse(Data(Self.header("8859/1~ISO IR87") + Self.pid(Self.jp("太郎"))))
        #expect(Self.faults(message).map(\.code) == [.characterSetFault(.undeclaredScheme)])
        try message.set("ISO 2022-1994", at: Path("MSH-20"))
        #expect(Self.faults(message).isEmpty)
        var notReturned = try Parser().parse(Data(Self.header("ISO IR87") + Self.ascii("PID|1||X^^^H^MR||")
            + [Self.esc, 0x24, 0x42, 0x30, 0x21] + Self.ascii("|Y\r")))
        #expect(Self.faults(notReturned).map(\.code) == [.characterSetFault(.notReturned)])
        try notReturned.set("亜", at: Path("PID-5"))
        #expect(Self.faults(notReturned).isEmpty)
    }

    @Test("Finding 13: an MSH-12 edit away from v2.3 that would strand a value is refused")
    func versionEdit() throws {
        var message = try Parser().parse(Data(Self.header("ASCII~ISO IR87", version: "2.3") + Self.pid(Self.jp("太郎"))))
        #expect(Self.faults(message).isEmpty)
        #expect(throws: MessageEditError.characterNotEncodable(.ascii)) { try message.set("2.5.1", at: Path("MSH-12")) }
        #expect(message.version == .v2_3)
    }

    @Test("Finding 14: after an edit, an unvalued first repetition reads as the parser would read the bytes written")
    func defaultFollowsContent() throws {
        var message = try Parser().parse(Data(Self.header("~ISO IR87", msh20: "ISO 2022-1994") + Self.pid(Self.jp("太郎"))))
        #expect(message.characterEncoding == .ascii)
        try message.set("Taro", at: Path("PID-5"))
        #expect(message.characterEncoding == (try Parser().parse(message.serialize())).characterEncoding)
        try message.set("花子", at: Path("PID-5"))
        #expect(message.characterEncoding == .ascii)
        #expect(try Parser().parse(message.serialize())["PID-5"] == "花子")
    }

    @Test("Finding 16: an acknowledgement copies MSH-20 with MSH-18")
    func acknowledgement() throws {
        let message = try Parser().parse(Data(Self.header("8859/1~ISO IR87", msh20: "ISO 2022-1994") + Self.pid(Self.ascii("Y"))))
        let ack = try MessageBuilder.acknowledgment(to: message, code: .applicationAccept, messageControlID: "A1", dateTime: "20260101")
        #expect(ack["MSH-20"] == "ISO 2022-1994")
    }

    @Test("Finding 10: under 2.3, katakana is written as the print lists it, \\C2949\\ and its 8-bit bytes")
    func katakanaUnder23() throws {
        var message = try Parser().parse(Data(Self.header("ASCII~ISO IR14", msh20: "2.3") + Self.pid(Self.ascii("Y"))))
        try message.set("ﾜｲ", at: Path("PID-5"))
        let bytes = [UInt8](message.serialize())
        #expect(bytes == Self.header("ASCII~ISO IR14", msh20: "2.3") + Self.pid(Self.ascii("\\C2949\\") + [0xDC, 0xB2] + Self.ascii("\\C2842\\")))
        #expect(try Parser().parse(Data(bytes))["PID-5"] == "ﾜｲ")
    }
}
