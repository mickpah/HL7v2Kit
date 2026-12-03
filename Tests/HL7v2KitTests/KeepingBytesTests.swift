// KeepingBytesTests.swift
// #82, #84: a message written over the bytes it was parsed from keeps every value an edit did not touch, as read.
// Synthetic messages and the fixtures, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Writing over the source keeps untouched bytes (#82, #84)")
struct KeepingBytesTests {
    static let esc: UInt8 = 0x1B
    static let msh = "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1"
    static func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }
    static func jis(_ text: String) -> [UInt8] { Array(text.data(using: .iso2022JP)!.dropFirst(3).dropLast(3)) }
    // A run in the package's form, and each character switched on its own.
    static func run(_ text: String) -> [UInt8] { [esc, 0x24, 0x42] + jis(text) + [esc, 0x28, 0x42] }
    static func each(_ text: String) -> [UInt8] { text.flatMap { run(String($0)) } }
    static func hl7(_ text: String) -> [UInt8] { ascii("\\M2442\\") + jis(text) + ascii("\\C2842\\") }
    static func switched(msh20: String = "ISO 2022-1994", pid5: [UInt8]) -> [UInt8] {
        ascii("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1||||||ASCII~ISO IR87||\(msh20)\rPID|1||X^^^H^MR||")
            + pid5 + ascii("||19800101|F\r")
    }

    static func location(_ id: String, _ field: Int, repetition: Int? = nil, component: Int? = nil) -> WireLocation {
        WireLocation(segmentID: id, segmentIndex: 1, fieldIndex: field, repetitionIndex: repetition, componentIndex: component)
    }

    // `input` with the bytes at `location` replaced: what a write that keeps every other byte gives.
    static func replacing(_ input: [UInt8], _ map: SourceMap, at location: WireLocation, with bytes: [UInt8]) throws -> [UInt8] {
        let range = try #require(map.range(of: location))
        return Array(input[..<range.lowerBound]) + bytes + Array(input[range.upperBound...])
    }

    @Test("#84: a blank line, a literal tab and U+0001 stay as read when PID-8 is set")
    func blankLineAndControlCharacters() throws {
        let input = Self.ascii(Self.msh + "\r\rEVN|A01|20260101\rPID|1||X^^^H^MR||DOE\tX^\u{01}||19800101|F\r")
        let (message, map) = try Parser().parseWithSourceMap(Data(input))
        var edited = message
        try edited.set("M", at: Path("PID-8"))
        let expected = try Self.replacing(input, map, at: Self.location("PID", 8), with: Self.ascii("M"))
        #expect([UInt8](edited.serialize(keepingBytesOf: map)) == expected)
        // The rebuild still writes them its own way, as the guarantee states.
        #expect([UInt8](edited.serialize(keepingSegmentTerminators: true)) != expected)
    }

    @Test("#82: a run switched character by character stays as read when PID-7 is set")
    func switchedRunKept() throws {
        let input = Self.switched(pid5: Self.each("山田") + Self.ascii("^") + Self.each("太郎"))
        let (message, map) = try Parser().parseWithSourceMap(Data(input))
        var edited = message
        try edited.set("19900101", at: Path("PID-7"))
        let expected = try Self.replacing(input, map, at: Self.location("PID", 7), with: Self.ascii("19900101"))
        #expect([UInt8](edited.serialize(keepingBytesOf: map)) == expected)
    }

    @Test("An edit of one component of a switched value keeps the other component's bytes", arguments: [
        ("ISO 2022-1994", false), ("2.3", true),
    ])
    func componentOfSwitchedValue(msh20: String, hl7Escapes: Bool) throws {
        func name(_ text: String) -> [UInt8] { hl7Escapes ? Self.hl7(text) : Self.each(text) }
        let input = Self.switched(msh20: msh20, pid5: name("山田") + Self.ascii("^") + name("太郎"))
        let (message, map) = try Parser().parseWithSourceMap(Data(input))
        var edited = message
        try edited.set("花子", at: Path("PID-5.2"))
        let written = hl7Escapes ? Self.hl7("花子") : Self.run("花子")
        let expected = try Self.replacing(input, map, at: Self.location("PID", 5, repetition: 1, component: 2), with: written)
        #expect([UInt8](edited.serialize(keepingBytesOf: map)) == expected)
        #expect(try Parser().parse(Data(expected))["PID-5.2"] == "花子")
    }

    @Test("insertRepetition and clear change only their field; a padded field is appended after the last")
    func otherEdits() throws {
        let input = Self.ascii(Self.msh + "\rPID|1||X^^^H^MR||DOE\tX||19800101|F\r")
        let (message, map) = try Parser().parseWithSourceMap(Data(input))

        var inserted = message
        try inserted.insertRepetition("Y^^^H^MR", at: Path("PID-3[1]"))
        let field = try #require(inserted.segments[1].wireText(field: 3, encoding: inserted.encodingCharacters))
        #expect([UInt8](inserted.serialize(keepingBytesOf: map))
                == (try Self.replacing(input, map, at: Self.location("PID", 3), with: Self.ascii(field))))

        var cleared = message
        try cleared.clear(at: Path("PID-7"))
        #expect([UInt8](cleared.serialize(keepingBytesOf: map))
                == (try Self.replacing(input, map, at: Self.location("PID", 7), with: [])))

        var padded = message
        try padded.set("Z", at: Path("PID-30"))
        let end = try #require(map.range(of: WireLocation(segmentID: "PID", segmentIndex: 1))).upperBound
        let tail = Self.ascii(String(repeating: "|", count: 22) + "Z")
        #expect([UInt8](padded.serialize(keepingBytesOf: map)) == Array(input[..<end]) + tail + Array(input[end...]))
    }

    @Test("A field set in a segment that has none follows a field separator")
    func fieldInBareSegment() throws {
        let input = Self.ascii(Self.msh + "\rEVN\rPID|1\r")
        let (message, map) = try Parser().parseWithSourceMap(Data(input))
        var edited = message
        try edited.set("A01", at: Path("EVN-1"))
        let end = try #require(map.range(of: WireLocation(segmentID: "EVN", segmentIndex: 1))).upperBound
        let written = [UInt8](edited.serialize(keepingBytesOf: map))
        #expect(written == Array(input[..<end]) + Self.ascii("|A01") + Array(input[end...]))
        #expect(try Parser().parse(Data(written))["EVN-1"] == "A01")
    }

    @Test("A repetition inserted before others leaves their bytes as read", arguments: [false, true])
    func repetitionInsertedFirst(switched: Bool) throws {
        let input = switched ? Self.switched(pid5: Self.each("山田") + Self.ascii("^") + Self.each("太郎"))
                             : Self.ascii(Self.msh + "\rPID|1||X^^^H^MR||DOE\tX||19800101|F\r")
        let (message, map) = try Parser().parseWithSourceMap(Data(input))
        var edited = message
        try edited.insertRepetition("ROE", at: Path("PID-5[1]"))
        let start = try #require(map.range(of: Self.location("PID", 5))).lowerBound
        #expect([UInt8](edited.serialize(keepingBytesOf: map)) == Array(input[..<start]) + Self.ascii("ROE~") + Array(input[start...]))
    }

    @Test("A value set to what it held keeps its bytes, escapes and all")
    func unchangedValue() throws {
        let input = Self.ascii(Self.msh + "\rPID|1||X^^^H^MR||\\X41\\B\tC||19800101|F\r")
        let (message, map) = try Parser().parseWithSourceMap(Data(input))
        var edited = message
        try edited.set("AB\tC", at: Path("PID-5"))
        #expect([UInt8](edited.serialize(keepingBytesOf: map)) == input)
    }

    @Test("Under UTF-16 an edited field is written in the message's byte order and the rest is kept")
    func utf16() throws {
        let text = Self.msh + "||||||UNICODE UTF-16\rPID|1||X^^^H^MR||Δοκιμή\t𠀋||19800101|F\r"
        let input: [UInt8] = [0xFF, 0xFE] + Array(try #require(text.data(using: .utf16LittleEndian)))
        let (message, map) = try Parser().parseWithSourceMap(Data(input))
        #expect(message.characterEncoding == .utf16LittleEndian)
        var edited = message
        try edited.set("Ωμέγα", at: Path("PID-8"))
        let written = Array(try #require("Ωμέγα".data(using: .utf16LittleEndian)))
        #expect([UInt8](edited.serialize(keepingBytesOf: map))
                == (try Self.replacing(input, map, at: Self.location("PID", 8), with: written)))
    }

    @Test("With no edit the source comes back byte for byte", arguments: [
        "blank lines", "trailing blank line", "byte-order mark", "line feeds", "no final CR", "controls",
    ])
    func noEdit(_ name: String) throws {
        let input: [UInt8] = switch name {
        case "blank lines": Self.ascii(Self.msh + "\r\r\rPID|1\r")
        case "trailing blank line": Self.ascii(Self.msh + "\rPID|1\r\r")
        case "byte-order mark": [0xEF, 0xBB, 0xBF] + Self.ascii(Self.msh + "\rPID|1\r")
        case "line feeds": Self.ascii(Self.msh + "\n\nPID|1\r\nPV1|1\n")
        case "no final CR": Self.ascii(Self.msh + "\rPID|1")
        default: Self.ascii(Self.msh + "\rPID|1||\t\u{01}\u{1F}|\\X0D\\\r")
        }
        let (message, map) = try Parser().parseWithSourceMap(Data(input))
        #expect([UInt8](message.serialize(keepingBytesOf: map)) == input)
    }

    @Test("Switched messages in every form come back byte for byte with no edit")
    func switchedNoEdit() throws {
        for input in [Self.switched(pid5: Self.each("山田") + Self.ascii("^") + Self.run("太郎")),
                      Self.switched(msh20: "2.3", pid5: Self.hl7("山田")),
                      // A run never returned before `^`: read with its fault, kept with it.
                      Self.switched(pid5: [Self.esc, 0x24, 0x42] + Self.jis("山田") + Self.ascii("^") + Self.run("太郎"))] {
            let (message, map) = try Parser().parseWithSourceMap(Data(input))
            #expect([UInt8](message.serialize(keepingBytesOf: map)) == input)
        }
    }

    @Test("Over the fixtures: the source with no edit, and the rebuild's bytes after an edit where it round-trips")
    func fixtures() throws {
        for url in try FixtureCorpus.validFixtureURLs() {
            let name = url.lastPathComponent
            let data = try Data(contentsOf: url)
            let (message, map) = try Parser().parseWithSourceMap(data)
            #expect(message.serialize(keepingBytesOf: map) == data, "\(name)")
            guard message.serialize(keepingSegmentTerminators: true) == data else { continue }
            var edited = message
            try edited.set("EDITED", at: Path("MSH-10"))
            #expect(edited.serialize(keepingBytesOf: map) == edited.serialize(keepingSegmentTerminators: true), "\(name)")
        }
    }

    @Test("An MSH-18 edit, or a message that is not the map's, is written as the rebuild writes it")
    func fallbacks() throws {
        let input = Self.ascii(Self.msh + "||||||8859/1\r\rPID|1||X^^^H^MR||DOE\tX\r")
        let (message, map) = try Parser().parseWithSourceMap(Data(input))
        var recoded = message
        try recoded.set("UNICODE UTF-8", at: Path("MSH-18"))
        #expect(recoded.serialize(keepingBytesOf: map) == recoded.serialize(keepingSegmentTerminators: true))

        let other = try Parser().parse(Self.msh + "\rPID|1||Y^^^H^MR||ROE\r")
        #expect(other.serialize(keepingBytesOf: map) == other.serialize(keepingSegmentTerminators: true))
        let longer = try Parser().parse(Self.msh + "||||||8859/1\rPID|1||X^^^H^MR||DOE\tX\rPV1|1\r")
        #expect(longer.serialize(keepingBytesOf: map) == longer.serialize(keepingSegmentTerminators: true))
    }

    @Test("The final terminator follows trailingSegmentTerminator: dropped with any blank line after it, or added")
    func finalTerminator() throws {
        let input = Self.ascii(Self.msh + "\rPID|1||\t\r\r")
        let (message, map) = try Parser().parseWithSourceMap(Data(input))
        var dropped = message
        dropped.trailingSegmentTerminator = false
        #expect([UInt8](dropped.serialize(keepingBytesOf: map)) == Array(input.dropLast(2)))

        let bare = Self.ascii(Self.msh + "\rPID|1||\t")
        let (open, openMap) = try Parser().parseWithSourceMap(Data(bare))
        var closed = open
        closed.trailingSegmentTerminator = true
        #expect([UInt8](closed.serialize(keepingBytesOf: openMap)) == bare + [0x0D])
    }
}
