// ISO2022ReReviewTests.swift
// #73, #74, #75: the scoped re-review's findings (P12-9). Synthetic messages, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("ISO 2022 switching, re-review fixes (#73, #74, #75)")
struct ISO2022ReReviewTests {
    static let esc: UInt8 = 0x1B
    static func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }
    static func jis(_ text: String) -> [UInt8] { Array(text.data(using: .iso2022JP)!.dropFirst(3).dropLast(3)) }
    static func hl7(_ text: String) -> [UInt8] { ascii("\\M2442\\") + jis(text) + ascii("\\C2842\\") }
    static func header(_ msh18: String, msh20: String = "", version: String = "2.5.1", msh3: [UInt8] = Array("A".utf8),
                       msh17: String = "", msh19: String = "") -> [UInt8] {
        ascii("MSH|^~\\&|") + msh3 + ascii("|B|C|D|20260101||ADT^A01|1|P|\(version)|||||\(msh17)|\(msh18)|\(msh19)|\(msh20)\r")
    }
    static func faults(_ message: Message) -> [ValidationIssue] {
        Validator().validate(message).issues.filter { if case .characterSetFault = $0.code { true } else { false } }
    }

    @Test("1: a String holding HL7's switching escapes as text, under a default that does not switch, reads as in 3.46")
    func stringEscapesAsText() throws {
        let message = try Parser().parse("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1\rPID|1||X^^^H^MR||Café\\C2842\\\r")
        #expect(message.characterEncoding == .utf8)
        #expect(message["PID-5"] == "Café\\C2842\\")
    }

    @Test("2: the anonymiser and an acknowledgement keep the scheme a v2.3 message was read in")
    func schemeKept() throws {
        let bytes = Self.header("ASCII~ISO IR87", version: "2.3", msh3: Self.hl7("検査"))
            + Self.ascii("PID|1||X^^^H^MR||Y\rOBR|1||F1|GLU^") + Self.hl7("検査") + Self.ascii("^L\r")
        let message = try Parser().parse(Data(bytes))
        for written in [Anonymiser(legacySalt: 7).anonymise(message).serialize(),
                        try MessageBuilder.acknowledgment(to: message, code: .applicationAccept, messageControlID: "A1",
                                                          dateTime: "20260101").serialize()] {
            #expect(!written.contains(Self.esc))
            #expect(written.firstRange(of: Data("\\M2442\\".utf8)) != nil)
        }
        // An unvalued first repetition follows what the anonymiser leaves, as the parser reads it.
        let unvalued = try Parser().parse(Data(Self.header("~ISO IR87", msh20: "ISO 2022-1994")
            + Self.ascii("PID|1||X^^^H^MR||") + Array("太郎".data(using: .iso2022JP)!) + Self.ascii("\r")))
        let anonymised = Anonymiser(legacySalt: 7).anonymise(unvalued)
        #expect(anonymised.characterEncoding == (try Parser().parse(anonymised.serialize())).characterEncoding)
    }

    @Test("3: the validator reports a lenient fault on a message declaring 2.7 or 2.8")
    func faultsOnSubstitutedVersions() throws {
        for version in ["2.7", "2.8"] {
            let bytes = Self.header("ASCII~ISO IR87", msh20: "ISO 2022-1994", version: version)
                + Self.ascii("PID|1||X^^^H^MR||") + [Self.esc, 0x24, 0x42, 0x30, 0x21] + Self.ascii("|Y\r")
            #expect(try Self.faults(Parser().parse(Data(bytes))).map(\.code) == [.characterSetFault(.notReturned)], "\(version)")
        }
    }

    @Test("4: on v2.3 under a default that does not switch, a switching escape spelt in MSH-3 cannot move MSH-18")
    func v23Probe() throws {
        // Read with HL7's escapes, `A|` would be one kanji pair, and MSH-18 would read MSH-19's `JA`.
        let message = try Parser().parse(Data(Self.header("UNICODE UTF-8", version: "2.3", msh3: Self.ascii("\\M2442\\A"), msh17: "AU", msh19: "JA")
            + Self.ascii("PID|1||X^^^H^MR||Y\r")))
        #expect(message.characterEncoding == .utf8)
        #expect(message["MSH-4"] == "B")
    }

    @Test("5: under strict, a character no declared set writes is not encodable, not an undeclared scheme")
    func strictString() {
        let text = String(decoding: Self.header("ASCII~ISO IR87"), as: UTF8.self) + "PID|1||X^^^H^MR||\u{1F600}\r"
        #expect(throws: ParseError.unsupportedCharacterEncoding(declared: "ASCII")) { try Parser(options: .strict).parse(text) }
    }

    @Test("6: wide ranges are indices of the Data given, as the one-byte path's are, for a slice too")
    func wideSlice() {
        let message = "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1|||||AUS|UNICODE UTF-16\rPID|1||X^^^H^MR\r"
        let data = Data(repeating: 0x20, count: 100) + message.data(using: .utf16BigEndian)!
        let ranges = Parser.messageRanges(inCarried: data[100...])
        #expect(ranges.count == 1)
        #expect(ranges.first?.lowerBound == 100)
        #expect(ranges.first.map { (try? Parser().parse(Data(data[$0])))?["MSH-10"] } == "1")
    }

    @Test("7: with trailing empty parts omitted, a component or subcomponent they held reads nil, as without them")
    func omittedPastTheEnd() throws {
        let trailing = try Parser().parse("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1\rPID|1||X^^^H^MR||Y^Z||19800101|F^&\r")
        let bare = try Parser().parse("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1\rPID|1||X^^^H^MR||Y^Z||19800101|F\r")
        for path in ["PID-8.2", "PID-8.2.2", "PID-8.1.2"] {
            let at = try Path(path)
            #expect(trailing.wireText(at: at, trailingEmptyParts: .omitted) == bare.wireText(at: at, trailingEmptyParts: .omitted), "\(path)")
        }
        #expect(trailing.wireText(at: try Path("PID-8.1"), trailingEmptyParts: .omitted) == "F")
    }
}
