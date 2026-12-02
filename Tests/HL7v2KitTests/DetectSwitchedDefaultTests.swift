// DetectSwitchedDefaultTests.swift
// #77: `CharacterEncoding.detect(in:)` gives the default set the parse reads. An unvalued MSH-18 first repetition with
// alternates after it is ASCII when the message switches to them (v2.5.1 section 2.15.9.18 b), UTF-8 otherwise.
// Synthetic messages; the kanji spell "test".

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("detect(in:) reads the default the parse reads (#77)")
struct DetectSwitchedDefaultTests {
    static func header(msh18: String, msh20: String) -> String {
        "MSH|^~\\&|SYNTH_PAS|SYNTH_HOSP|SYNTH_EMR|SYNTH_HOSP|20261203090000||ADT^A01|SYN-JIS-0001|P|2.3.1|||AL|NE|JPN|"
            + "\(msh18)||\(msh20)\r"
    }

    static func message(msh18: String = "~ISO IR87", msh20: String = "ISO 2022-1994", pid5: Data) -> Data {
        Data(header(msh18: msh18, msh20: msh20).utf8) + Data("PID|1||1^^^H^MR||".utf8) + pid5 + Data("\r".utf8)
    }

    static let kanji = "試験".data(using: .iso2022JP)!

    /// The parse's default, and `detect(in:)` over the bytes read as ISO 8859-1 and as UTF-8, and over the source map's text.
    static func readings(_ data: Data) throws -> (parse: CharacterEncoding, detected: [CharacterEncoding]) {
        let parse = try Parser().parse(data).characterEncoding
        let texts = [String(data: data, encoding: .isoLatin1)!, String(decoding: data, as: UTF8.self),
                     try Parser().sourceMap(of: data).text]
        return (parse, try texts.map { text throws(ParseError) in try CharacterEncoding.detect(in: text) })
    }

    @Test("ISO 2022 escapes under `~ISO IR87`: ASCII, from the bytes and from the source map's decoded text")
    func iso2022() throws {
        #expect(Self.kanji.starts(with: [0x1B, 0x24, 0x42]))
        let (parse, detected) = try Self.readings(Self.message(pid5: Self.kanji))
        #expect(parse == .ascii)
        #expect(detected == [.ascii, .ascii, .ascii])
    }

    @Test("HL7's escapes under MSH-20 `2.3`: ASCII")
    func hl7Escapes() throws {
        let spelt = Data("\\M2442\\".utf8) + Self.kanji.dropFirst(3).dropLast(3) + Data("\\C2842\\".utf8)
        let (parse, detected) = try Self.readings(Self.message(msh20: "2.3", pid5: spelt))
        #expect(parse == .ascii)
        #expect(detected == [.ascii, .ascii, .ascii])
    }

    @Test("Without switching, unchanged: UTF-8", arguments: [
        ("~ISO IR87", "ISO 2022-1994", Data("TEST".utf8)),     // alternates named, no switch
        ("", "", Data("試験".utf8)),                             // no alternates, UTF-8 text
        ("~8859/1", "ISO 2022-1994", Data("é".utf8)),           // UTF-8 bytes an alternate could also write, no switch
    ])
    func unswitched(msh18: String, msh20: String, pid5: Data) throws {
        let (parse, detected) = try Self.readings(Self.message(msh18: msh18, msh20: msh20, pid5: pid5))
        #expect(parse == .utf8, "\(msh18)")
        #expect(detected == [.utf8, .utf8, .utf8], "\(msh18)")
    }

    @Test("A declared first repetition is read as before")
    func declared() throws {
        let (parse, detected) = try Self.readings(Self.message(msh18: "ISO IR6~ISO IR87", pid5: Self.kanji))
        #expect(parse == .ascii)
        #expect(detected == [.ascii, .ascii, .ascii])
    }
}
