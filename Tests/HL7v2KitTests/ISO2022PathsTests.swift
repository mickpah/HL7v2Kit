// ISO2022PathsTests.swift
// #73 (P12-2b): switched messages through the String path, the batch parsers and the source map (owner, 2 Dec: the
// String path and the streaming parser both read). Synthetic messages, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("ISO 2022 switching on every parse path (#73)")
struct ISO2022PathsTests {
    static let esc: UInt8 = 0x1B
    static func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }
    static func jp(_ text: String) -> [UInt8] { Array(text.data(using: .iso2022JP)!) }
    static func header(_ msh18: String, msh20: String = "", id: String = "1") -> String {
        "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|\(id)|P|2.5.1||||||\(msh18)||\(msh20)\r"
    }
    static let pidHead = "PID|1||X^^^H^MR||"
    static func message(_ msh18: String, msh20: String = "", name: [UInt8], id: String = "1") -> [UInt8] {
        ascii(header(msh18, msh20: msh20, id: id) + pidHead) + name + ascii("||19800101|F\r")
    }
    static func faults(_ message: Message) -> [ValidationIssue] {
        Validator().validate(message).issues.filter { if case .characterSetFault = $0.code { true } else { false } }
    }

    @Test("A String spelling ISO 2022 escapes reads as the bytes it spells, the same message as the Data path")
    func stringSpellingBytes() throws {
        let bytes = Self.message("ISO IR87", name: Self.jp("山田") + Self.ascii("^") + Self.jp("太郎"))
        let text = String(decoding: bytes, as: UTF8.self)
        let fromText = try Parser().parse(text)
        #expect(fromText == (try Parser().parse(Data(bytes))))
        #expect(fromText["PID-5.2"] == "太郎")
        // Escapes beside characters above U+00FF spell no bytes: refused.
        let mixed = text.replacingOccurrences(of: "19800101", with: "検査")
        #expect(throws: ParseError.unsupportedCharacterEncoding(declared: "ISO 2022-1994")) { try Parser().parse(mixed) }
    }

    @Test("Decoded Japanese text is read as is, against the default set and its alternates")
    func decodedText() throws {
        let own = try Parser().parse(Self.header("ISO IR87") + Self.pidHead + "山田^太郎\r")
        #expect(own.characterEncoding == .isoIR87)
        #expect(own["PID-5.1"] == "山田")
        let alternate = try Parser().parse(Self.header("8859/1~ISO IR87", msh20: "ISO 2022-1994") + Self.pidHead + "Café^太郎\r")
        #expect(alternate.characterEncoding == .iso8859_1)
        #expect(alternate["PID-5.2"] == "太郎")
        // An unvalued first repetition with text only an alternate writes: a switched message, ASCII (2.15.9.18 b).
        let unvalued = try Parser().parse(Self.header("~ISO IR87", msh20: "ISO 2022-1994") + Self.pidHead + "太郎\r")
        #expect(unvalued.characterEncoding == .ascii)
        // ASCII text under the same MSH-18 keeps the UTF-8 ruling (#17).
        #expect(try Parser().parse(Self.header("~ISO IR87") + Self.pidHead + "Taro\r").characterEncoding == .utf8)
        // A character no declared set writes is still refused.
        #expect(throws: ParseError.unsupportedCharacterEncoding(declared: "ISO IR87")) {
            try Parser().parse(Self.header("ISO IR87") + Self.pidHead + "Café\r")
        }
    }

    @Test("BatchParser reads switched messages; a lenient fault lands on its own message, and strict refuses")
    func batch() throws {
        let good = Self.message("ISO IR87", name: Self.jp("山田"), id: "1")
        let faulty = Self.message("ISO IR87", name: [Self.esc, 0x24, 0x42, 0x30, 0x21] + Self.ascii("|Y"), id: "2")
        let file = Self.ascii("FHS|^~\\&\rBHS|^~\\&\r") + good + faulty + Self.ascii("BTS|2\rFTS|1\r")
        let parsed = try BatchParser().parse(Data(file))
        let messages = parsed.batches.flatMap(\.messages)
        #expect(messages.map { $0["PID-5"] } == ["山田", "亜"])
        #expect(Self.faults(messages[0]).isEmpty)
        let reported = Self.faults(messages[1])
        #expect(reported.map(\.code) == [.characterSetFault(.notReturned)])
        #expect(reported.first?.location == IssueLocation(segmentID: "PID", segmentIndex: 1, fieldIndex: 5))
        let at = Self.ascii("FHS|^~\\&\rBHS|^~\\&\r").count + good.count + Self.ascii(Self.header("ISO IR87", id: "2") + Self.pidHead).count + 5
        #expect(throws: ParseError.characterSetFault(.notReturned, atByte: at)) { try BatchParser(options: .strict).parse(Data(file)) }
    }

    @Test("StreamingBatchParser reads a switched message fed in chunks split inside an escape and inside a kanji pair (it holds whole lines)")
    func streaming() throws {
        let bytes = Self.message("ISO IR87", name: Self.jp("山田") + Self.ascii("^") + Self.jp("太郎"))
        let whole = try Parser().parse(Data(bytes))
        let escape = bytes.firstIndex(of: Self.esc)!
        for cut in [escape + 1, escape + 4] {
            var parser = StreamingBatchParser()
            var messages = try parser.feed(Data(bytes[..<cut]))
            messages += try parser.feed(Data(bytes[cut...]))
            messages += try parser.finish()
            #expect(messages == [whole], "cut at \(cut)")
        }
    }

    @Test("The source map gives a switched value's bytes, its escapes included")
    func sourceMap() throws {
        let name = Self.jp("山田")
        let bytes = Self.message("ISO IR87", name: name)
        let start = Self.ascii(Self.header("ISO IR87") + Self.pidHead).count
        let map = try Parser().sourceMap(of: Data(bytes))
        #expect(map.range(of: WireLocation(segmentID: "PID", segmentIndex: 1, fieldIndex: 5)) == start..<(start + name.count))
        #expect(map.range(of: WireLocation(segmentID: "PID", segmentIndex: 1, fieldIndex: 7)) == (start + name.count + 2)..<(start + name.count + 10))
    }
}
