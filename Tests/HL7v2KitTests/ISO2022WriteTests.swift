// ISO2022WriteTests.swift
// #73 (P12-3): writing switched messages back, encoding, and edits that would strand a value. Synthetic messages,
// no patient data. Expected bytes come from the platform's ISO-2022-JP encoder where it can write them.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("ISO 2022 switching written back (#73)")
struct ISO2022WriteTests {
    static let esc: UInt8 = 0x1B
    static let toASCII: [UInt8] = [esc, 0x28, 0x42]
    static func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }
    static func jp(_ text: String) -> [UInt8] { Array(text.data(using: .iso2022JP)!) }
    static func header(_ msh18: String, msh20: String = "") -> String {
        "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1||||||\(msh18)||\(msh20)\r"
    }
    static func message(_ msh18: String, msh20: String = "", name: [UInt8]) -> [UInt8] {
        ascii(header(msh18, msh20: msh20) + "PID|1||X^^^H^MR||") + name + ascii("||19800101|F\r")
    }

    static let roundTripCases: [(msh18: String, msh20: String, name: [UInt8])] = {
        let katakana: [UInt8] = [esc, 0x28, 0x49, 0x31] + toASCII
        let yen: [UInt8] = [esc, 0x28, 0x4A, 0x5C] + toASCII
        let supplementary: [UInt8] = [esc, 0x24, 0x28, 0x44, 0x30, 0x21] + toASCII
        let caret: [UInt8] = ascii("^")
        let latin: [UInt8] = ascii("Caf") + [0xE9]
        let greek: [UInt8] = ascii("A") + [esc, 0x2D, 0x46, 0xE1, 0xE2, esc, 0x2D, 0x41, 0xE9]
        var cases: [(msh18: String, msh20: String, name: [UInt8])] = []
        cases.append(("ISO IR87", "", jp("山田") + caret + jp("太郎")))
        cases.append(("8859/1~ISO IR87", "ISO 2022-1994", latin + caret + jp("太郎")))
        cases.append(("~ISO IR87", "ISO 2022-1994", jp("山田") + ascii(" ") + jp("花子")))
        cases.append(("JIS X 0202", "", katakana + caret + yen + caret + supplementary))
        cases.append(("8859/1~8859/7", "ISO 2022-1994", greek))
        return cases
    }()

    @Test("A message written the canonical way round-trips byte for byte", arguments: roundTripCases)
    func roundTrip(msh18: String, msh20: String, name: [UInt8]) throws {
        let bytes = Self.message(msh18, msh20: msh20, name: name)
        let message = try Parser().parse(Data(bytes))
        #expect(Validator().validate(message).issues.allSatisfy {
            if case .characterSetFault = $0.code { false } else if case .characterNotEncodable = $0.code { false } else { true }
        }, "\(msh18)")
        #expect([UInt8](message.serialize()) == bytes, "\(msh18)")
    }

    @Test("The Character Encoding guide's ISO-2022-JP example runs as printed")
    func guideExample() throws {
        var bytes = Data("MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|||ADT^A01|MSG00001|P|2.5.1||||||~ISO IR87||ISO 2022-1994\r".utf8)
        bytes.append(Data("PID|1||X1^^^H^MR||".utf8))
        bytes.append("山田".data(using: .iso2022JP)!)
        bytes.append(Data("^".utf8))
        bytes.append("太郎".data(using: .iso2022JP)!)
        bytes.append(Data("\r".utf8))
        let message = try Parser().parse(bytes)
        #expect(message.characterEncoding == .ascii)
        #expect(message.alternateCharacterSets == [.isoIR87])
        #expect(message["PID-5.1"] == "山田")
        #expect(message.serialize() == bytes)
    }

    @Test("A redundant escape is not kept: the documented exception")
    func redundantEscape() throws {
        // JIS-Roman used for plain letters, which ASCII writes.
        let bytes = Self.message("ISO IR87~ISO IR14", name: [Self.esc, 0x28, 0x4A] + Self.ascii("AB") + Self.toASCII)
        let message = try Parser().parse(Data(bytes))
        #expect(message["PID-5"] == "AB")
        #expect([UInt8](message.serialize()) == Self.message("ISO IR87~ISO IR14", name: Self.ascii("AB")))
    }

    @Test("encode and encodes for the ISO 2022 sets, JIS X 0212 included, which the platform cannot write")
    func encode() {
        #expect(CharacterEncoding.isoIR87.encode("A山田") == Data(Self.ascii("A") + Self.jp("山田")))
        #expect(CharacterEncoding.isoIR87.encode("Café") == nil)
        #expect(!CharacterEncoding.isoIR87.encodes("Café"))
        #expect(CharacterEncoding.isoIR159.encode("丂") == Data([Self.esc, 0x24, 0x28, 0x44, 0x30, 0x21] + Self.toASCII))
        #expect(CharacterEncoding.jisX0202.encode("ｱ¥") == Data([Self.esc, 0x28, 0x49, 0x31, Self.esc, 0x28, 0x4A, 0x5C] + Self.toASCII))
        for set in [CharacterEncoding.isoIR87, .isoIR159, .jisX0202] {
            let text = "A亜ｱ¥丂"
            if let data = set.encode(text) { #expect(set.decode(data) == text, "\(set)") }
        }
    }

    @Test("set takes a value an alternate writes only when switching is declared; serialising writes it switched")
    func setValue() throws {
        var latin = try Parser().parse(Self.header("8859/1") + "PID|1||X^^^H^MR||Y\r")
        #expect(throws: MessageEditError.characterNotEncodable(.iso8859_1)) { try latin.set("太郎", at: Path("PID-5")) }
        var undeclared = try Parser().parse(Self.header("8859/1~ISO IR87") + "PID|1||X^^^H^MR||Y\r")
        #expect(throws: MessageEditError.characterNotEncodable(.iso8859_1)) { try undeclared.set("太郎", at: Path("PID-5")) }
        var declared = try Parser().parse(Self.header("8859/1~ISO IR87", msh20: "ISO 2022-1994") + "PID|1||X^^^H^MR||Y\r")
        try declared.set("太郎", at: Path("PID-5"))
        #expect([UInt8](declared.serialize()) == Self.ascii(Self.header("8859/1~ISO IR87", msh20: "ISO 2022-1994") + "PID|1||X^^^H^MR||")
            + Self.jp("太郎") + Self.ascii("\r"))
    }

    @Test("An MSH-18 or MSH-20 edit that would strand a value is refused, and the message is unchanged (P10 defect 4)")
    func strandingEdits() throws {
        let bytes = Self.message("8859/1~ISO IR87", msh20: "ISO 2022-1994", name: Self.jp("太郎"))
        var message = try Parser().parse(Data(bytes))
        #expect(throws: MessageEditError.characterNotEncodable(.iso8859_1)) { try message.set("8859/1", at: Path("MSH-18")) }
        #expect(throws: MessageEditError.characterNotEncodable(.iso8859_1)) { try message.clear(at: Path("MSH-20")) }
        #expect([UInt8](message.serialize()) == bytes)
        // An edit that keeps the alternate is taken.
        try message.insertRepetition("ISO IR159", at: Path("MSH-18~3"))
        #expect(message.alternateCharacterSets == [.isoIR87, .isoIR159])
    }

    @Test("A message built in code that needs an alternate without MSH-20's scheme draws the fault once, at MSH-20")
    func builtWithoutScheme() throws {
        var message = try Parser().parse(Self.header("ISO IR87") + "PID|1||X^^^H^MR||Y\r")
        try message.set("太郎", at: Path("PID-5"))
        #expect(Validator().validate(message).issues.allSatisfy { if case .characterSetFault = $0.code { false } else { true } })
        // The same text under an 8859/1 default with the alternate, MSH-20 left empty, built segment by segment.
        let built = Message(version: .v2_5_1, encodingCharacters: message.encodingCharacters,
                            segments: try Parser().parse(Self.header("8859/1~ISO IR87") + "PID|1||X^^^H^MR||Y\r").segments.map {
                                $0.segmentID == "PID" ? message.segments[1] : $0 },
                            characterEncoding: .iso8859_1)
        let faults = Validator().validate(built).issues.filter { if case .characterSetFault = $0.code { true } else { false } }
        #expect(faults.map(\.code) == [.characterSetFault(.undeclaredScheme)])
        #expect(faults.first?.location == IssueLocation(segmentID: "MSH", segmentIndex: 1, fieldIndex: 20))
    }
}
