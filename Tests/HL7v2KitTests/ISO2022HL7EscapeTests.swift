// ISO2022HL7EscapeTests.swift
// #73 (P12-4): HL7's own switching escapes, `\Cxxyy\` and `\Mxxyyzz\` (MSH-20 `2.3`; owner, 2 Dec: decoded), and
// switches outside FT, ST and TX. Synthetic messages, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("HL7's switching escapes and where switching may stand (#73)")
struct ISO2022HL7EscapeTests {
    static let esc: UInt8 = 0x1B
    static func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }
    static func jis(_ text: String) -> [UInt8] { Array(text.data(using: .iso2022JP)!.dropFirst(3).dropLast(3)) }
    static func hl7(_ text: String) -> [UInt8] { ascii("\\M2442\\") + jis(text) + ascii("\\C2842\\") }
    static func header(_ msh18: String, msh20: String, version: String = "2.5.1") -> String {
        "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|\(version)||||||\(msh18)||\(msh20)\r"
    }
    static func message(_ msh18: String = "ASCII~ISO IR87", msh20: String = "2.3", pid5: [UInt8], pid8: [UInt8] = Array("F".utf8),
                        version: String = "2.5.1") -> [UInt8] {
        ascii(header(msh18, msh20: msh20, version: version) + "PID|1||X^^^H^MR||") + pid5 + ascii("||19800101|") + pid8 + ascii("\r")
    }
    static func faults(_ message: Message) -> [ValidationIssue] {
        Validator().validate(message).issues.filter { if case .characterSetFault = $0.code { true } else { false } }
    }
    // JIS X 0208 codes 0x305C (second byte `\`) and the first assigned code led by 0x5C.
    static let backslashKanji = String(data: Data([esc, 0x24, 0x42, 0x30, 0x5C, esc, 0x28, 0x42]), encoding: .iso2022JP)!
    static let ledKanji = String(data: Data([esc, 0x24, 0x42, 0x5C, 0x21, esc, 0x28, 0x42]), encoding: .iso2022JP)!

    @Test("Under MSH-20 2.3, \\M2442\\ switches to JIS X 0208 and \\C2842\\ back; kanji holding the escape byte stay whole")
    func decoded() throws {
        let bytes = Self.message(pid5: Self.hl7("山田" + Self.backslashKanji + Self.ledKanji) + Self.ascii("^") + Self.hl7("太郎"))
        let message = try Parser().parse(Data(bytes))
        #expect(message.characterSetSwitching == .hl7Escapes)
        #expect(message["PID-5.1"] == "山田" + Self.backslashKanji + Self.ledKanji)
        #expect(message["PID-5.2"] == "太郎")
        #expect(message["PID-7"] == "19800101")
        #expect(Self.faults(message).isEmpty)
        #expect([UInt8](message.serialize()) == bytes)
        // An unvalued first repetition is ASCII when the message switches this way too.
        #expect(try Parser().parse(Data(Self.message("~ISO IR87", pid5: Self.hl7("太郎")))).characterEncoding == .ascii)
    }

    @Test("Other escapes are read whole: \\E\\M2442\\E\\ is text, not a switch, beside a real switch")
    func pairing() throws {
        let message = try Parser().parse(Data(Self.message(pid5: Self.ascii("\\E\\M2442\\E\\^") + Self.hl7("太郎"))))
        #expect(message["PID-5.1"] == "\\M2442\\")
        #expect(message["PID-5.2"] == "太郎")
        #expect(Self.faults(message).isEmpty)
        // Alone, with no real switch, it is text too.
        let alone = try Parser().parse(Data(Self.message(pid5: Self.ascii("\\E\\M2442\\E\\"))))
        #expect(alone["PID-5"] == "\\M2442\\")
    }

    @Test("Writing under 2.3: a value an alternate writes is switched with HL7's escapes")
    func written() throws {
        var message = try Parser().parse(Self.header("ASCII~ISO IR87", msh20: "2.3") + "PID|1||X^^^H^MR||Y\r")
        try message.set("太郎", at: Path("PID-5"))
        #expect([UInt8](message.serialize()) == Self.ascii(Self.header("ASCII~ISO IR87", msh20: "2.3") + "PID|1||X^^^H^MR||")
            + Self.hl7("太郎") + Self.ascii("\r"))
    }

    @Test("Faults under 2.3: a value left switched at a delimiter; a raw ISO 2022 escape, which 2.3 does not use")
    func faultsUnder23() throws {
        let head = Self.ascii(Self.header("ASCII~ISO IR87", msh20: "2.3") + "PID|1||X^^^H^MR||")
        let unreturned = head + Self.ascii("\\M2442\\") + [0x30, 0x21] + Self.ascii("|Y\r")
        #expect(throws: ParseError.characterSetFault(.notReturned, atByte: head.count + 9)) { try Parser(options: .strict).parse(Data(unreturned)) }
        #expect(try Self.faults(Parser().parse(Data(unreturned))).map(\.code) == [.characterSetFault(.notReturned)])
        let raw = Self.message(pid5: Array("太郎".data(using: .iso2022JP)!))
        #expect(try Self.faults(Parser().parse(Data(raw))).map(\.code) == [.characterSetFault(.undeclaredScheme)])
    }

    @Test("HL7's switching escapes without MSH-20 2.3 are kept as text and reported")
    func undeclaredHL7() throws {
        let message = try Parser().parse(Data(Self.message(msh20: "", pid5: Self.ascii("\\M2442\\0!\\C2842\\"))))
        #expect(message["PID-5"] == "\\M2442\\0!\\C2842\\")
        let reported = Self.faults(message)
        #expect(reported.map(\.code) == [.characterSetFault(.undeclaredScheme)])
        #expect(reported.first?.location.fieldIndex == 5)
    }

    @Test("A character only an alternate writes stands in FT, ST or TX from v2.4, in PN or XPN on v2.3; elsewhere it is reported")
    func textTypesOnly() throws {
        let kanji = Array("太郎".data(using: .iso2022JP)!)
        let inName = try Parser().parse(Data(Self.message(msh20: "ISO 2022-1994", pid5: kanji)))
        #expect(Self.faults(inName).isEmpty)
        let inSex = try Parser().parse(Data(Self.message(msh20: "ISO 2022-1994", pid5: Self.ascii("Y"), pid8: kanji)))
        let reported = Self.faults(inSex)
        #expect(reported.map(\.code) == [.characterSetFault(.outsideTextType)])
        #expect(reported.first?.location.fieldIndex == 8)
        // The default's own set may stand anywhere: kanji in PID-8 under ISO IR87.
        #expect(try Self.faults(Parser().parse(Data(Self.message("ISO IR87", msh20: "", pid5: Self.ascii("Y"), pid8: kanji)))).isEmpty)
        // v2.3: a PN or XPN field, but not FT.
        let v23 = Self.ascii(Self.header("ASCII~ISO IR87", msh20: "ISO 2022-1994", version: "2.3") + "PID|1||X^^^H^MR||") + kanji
            + Self.ascii("||19800101|F\rNTE|1||") + kanji + Self.ascii("\r")
        let old = try Parser().parse(Data(v23))
        #expect(Self.faults(old).map(\.location.segmentID) == ["NTE"])
    }
}
