// ISO2022ReviewReadTests.swift
// #73, the P12 review's reading findings (P12-6a). Synthetic messages, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("ISO 2022 reading, review fixes (#73)")
struct ISO2022ReviewReadTests {
    static let esc: UInt8 = 0x1B
    static func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }
    static func header(_ msh18: String, msh20: String = "", version: String = "2.5.1", msh3: String = "A") -> [UInt8] {
        ascii("MSH|^~\\&|\(msh3)|B|C|D|20260101||ADT^A01|1|P|\(version)||||||\(msh18)||\(msh20)\r")
    }
    static func faults(_ message: Message) -> [ValidationIssue] {
        Validator().validate(message).issues.filter { if case .characterSetFault = $0.code { true } else { false } }
    }

    @Test("Finding 1: a mislabelled feed full of faults reads in linear time, each fault reported once per field")
    func manyFaults() throws {
        // UTF-8 Japanese text under MSH-18 ISO IR87: every byte above 0x7F is a fault.
        func feed(_ count: Int) -> Data {
            let text = Array(String(repeating: "山田太郎の検査結果", count: count).utf8)
            return Data(Self.header("ISO IR87") + Self.ascii("NTE|1||") + text + Self.ascii("\rNTE|2||") + text + Self.ascii("\r"))
        }
        // Linear, by the ratio of two sizes (four times the faults): a wall-clock bound fails under the thread
        // sanitiser's instrumented build. The quadratic walk gave about 16; linear gives about 4. Median of three.
        func time(_ data: Data) throws -> Double {
            let clock = ContinuousClock()
            let runs = try (0..<3).map { _ in try clock.measure { _ = try Parser().parse(data) } }.sorted()
            let median = runs[1].components
            return Double(median.seconds) + Double(median.attoseconds) / 1e18
        }
        let small = try time(feed(250)), large = try time(feed(1_000))
        #expect(large / small < 9, "\(small) s, \(large) s")
        let reported = Self.faults(try Parser().parse(feed(250)))
        #expect(reported.map(\.code) == [.characterSetFault(.eightBitByte), .characterSetFault(.eightBitByte)])
        #expect(reported.map(\.location.segmentIndex) == [1, 2])
    }

    @Test("Finding 4: a two-byte code the table maps to an ASCII character reads as its full-width form, never a delimiter")
    func asciiFromTwoByteSet() throws {
        let value: [UInt8] = [Self.esc, 0x24, 0x28, 0x44, 0x30, 0x21, 0x22, 0x37, 0x30, 0x21, Self.esc, 0x28, 0x42]
        let bytes = Self.header("ISO IR159") + Self.ascii("PID|1||X^^^H^MR||") + value + Self.ascii("\r")
        let message = try Parser().parse(Data(bytes))
        #expect(message["PID-5"] == "丂\u{FF5E}丂")
        #expect(message.segments[1].field(5)?.repetitions.count == 1)
        #expect([UInt8](message.serialize()) == bytes)
    }

    @Test("Finding 9: a value returning from G1 and G0 together keeps both escapes in its bytes")
    func doubleReturnWidths() {
        let bytes: [UInt8] = Self.ascii("A|") + [Self.esc, 0x2D, 0x46, 0xE1] + [Self.esc, 0x24, 0x42, 0x30, 0x21]
            + [Self.esc, 0x2D, 0x41] + [Self.esc, 0x28, 0x42] + Self.ascii("|B")
        let reading = ISO2022.read(Data(bytes), defaultSet: .iso8859_1, delimiters: Set("|^~&".utf8))
        #expect(reading.text == "A|α亜|B")
        #expect(reading.scalarWidths == [1, 1, 4, 11, 1, 1])
        #expect(reading.scalarWidths.reduce(0, +) == bytes.count)
    }

    @Test("Finding 12: HL7's switching escapes under a default that does not switch stay text, as before 3.47")
    func hl7UnderUTF8() throws {
        let message = try Parser().parse(Data(Self.header("", version: "2.3") + Self.ascii("NTE|1||A\\C2842\\B\r")))
        #expect(message.characterEncoding == .utf8)
        #expect(message["NTE-3"] == "A\\C2842\\B")
    }

    @Test("Finding 15: a switching escape spelt as text in MSH-3 does not move MSH-18 when the message does not use 2.3")
    func probeWithoutScheme() throws {
        let message = try Parser().parse(Data(Self.header("8859/1", msh3: "\\M2442\\A") + Self.ascii("NTE|1||x\r")))
        #expect(message.characterEncoding == .iso8859_1)
    }

    @Test("Vendor rows (owner, 2 Dec): read as the platform's characters with an undefinedCode fault, and written back")
    func vendorRows() throws {
        // NEC row 13 (0x2D21) then JIS X 0208 0x3021.
        let value: [UInt8] = [Self.esc, 0x24, 0x42, 0x2D, 0x21, 0x30, 0x21, Self.esc, 0x28, 0x42]
        let head = Self.header("ISO IR87") + Self.ascii("PID|1||X^^^H^MR||")
        let bytes = head + value + Self.ascii("\r")
        // NEC row 13's 0x2D21 is CIRCLED DIGIT ONE, as ISO-2022-JP-1 reads it (plain ISO-2022-JP reads U+3230).
        let platform = "\u{2460}"
        let message = try Parser().parse(Data(bytes))
        #expect(message["PID-5"] == platform + "亜")
        #expect(Self.faults(message).map(\.code) == [.characterSetFault(.undefinedCode)])
        #expect([UInt8](message.serialize()) == bytes)
        #expect(throws: ParseError.characterSetFault(.undefinedCode, atByte: head.count + 3)) { try Parser(options: .strict).parse(Data(bytes)) }
        // An edit adding one is refused: ISO IR87 does not define it.
        var edited = message
        #expect(throws: MessageEditError.characterNotEncodable(.isoIR87)) { try edited.set(platform, at: Path("PID-6")) }
    }
}
