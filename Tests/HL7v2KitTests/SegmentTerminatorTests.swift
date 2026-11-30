// SegmentTerminatorTests.swift
// #63: the terminator each segment had as read.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Segment terminators (#63)")
struct SegmentTerminatorTests {
    // Synthetic: a header, an event and a visit, no patient.
    static let lines = [
        "MSH|^~\\&|SND|FAC|RCV|FAC|20261130120000||ADT^A01|P04|P|2.5.1",
        "EVN|A01|20261130120000",
        "PV1|1|I",
    ]

    // The lines, the first `ends.count` of them ended by `ends`, the rest by nothing.
    static func wire(_ ends: [String]) -> String {
        zip(lines, ends).map { $0 + $1 }.joined() + (ends.count < lines.count ? lines[ends.count...].joined() : "")
    }

    @Test("Each segment keeps the terminator that ended it, mixed ones too")
    func mixed() throws {
        let message = try Parser().parse(Self.wire(["\r", "\n", "\r\n"]))
        #expect(message.segmentTerminators == [.carriageReturn, .lineFeed, .carriageReturnLineFeed])
        #expect(message.trailingSegmentTerminator)
    }

    @Test("With no final terminator, the last entry repeats the one before it")
    func noFinalTerminator() throws {
        let message = try Parser().parse(Self.wire(["\r\n", "\r\n"]))
        #expect(message.segmentTerminators == [.carriageReturnLineFeed, .carriageReturnLineFeed, .carriageReturnLineFeed])
        #expect(message.trailingSegmentTerminator == false)
        let one = try Parser().parse(Self.lines[0])
        #expect(one.segmentTerminators == [.carriageReturn])
    }

    @Test("A blank line is skipped, and the segment before it keeps its own terminator")
    func blankLine() throws {
        let message = try Parser().parse(Self.lines[0] + "\r\n\r\n" + Self.lines[1] + "\n\n" + Self.lines[2] + "\r")
        #expect(message.segments.count == 3)
        #expect(message.segmentTerminators == [.carriageReturnLineFeed, .lineFeed, .carriageReturn])
    }

    @Test("Under .strict every terminator is a carriage return")
    func strict() throws {
        let message = try Parser(options: ParserOptions(lineTerminator: .strict)).parse(Self.wire(["\r", "\r", "\r"]))
        #expect(message.segmentTerminators == [.carriageReturn, .carriageReturn, .carriageReturn])
    }

    @Test("The byte, text and source-map parses agree")
    func everyParse() throws {
        let text = Self.wire(["\n", "\r\n", "\n"])
        let expected: [SegmentTerminator] = [.lineFeed, .carriageReturnLineFeed, .lineFeed]
        #expect(try Parser().parse(text).segmentTerminators == expected)
        #expect(try Parser().parse(Data(text.utf8)).segmentTerminators == expected)
        #expect(try Parser().parseWithSourceMap(Data(text.utf8)).message.segmentTerminators == expected)
    }

    @Test("A message built in code has none; equality and hashing ignore them")
    func builtAndEquality() throws {
        let crlf = try Parser().parse(Self.wire(["\r\n", "\r\n", "\r\n"]))
        let cr = try Parser().parse(Self.wire(["\r", "\r", "\r"]))
        #expect(crlf == cr)
        #expect(crlf.hashValue == cr.hashValue)
        let built = Message(version: cr.version, encodingCharacters: cr.encodingCharacters, segments: cr.segments)
        #expect(built.segmentTerminators.isEmpty)
    }

    @Test("The anonymiser keeps them")
    func anonymiser() throws {
        let message = try Parser().parse(Self.wire(["\r\n", "\n", "\r\n"]))
        #expect(Anonymiser(key: 7).anonymise(message).segmentTerminators == message.segmentTerminators)
    }

    @Test("Every valid fixture has one per segment, each a carriage return")
    func corpus() throws {
        for url in try FixtureCorpus.validFixtureURLs() {
            let message = try Parser().parse(Data(contentsOf: url))
            #expect(message.segmentTerminators.count == message.segments.count, "\(url.lastPathComponent)")
            #expect(message.segmentTerminators.allSatisfy { $0 == .carriageReturn }, "\(url.lastPathComponent)")
        }
    }

    // MARK: - Written back

    // The fixture's bytes with segment terminator n replaced by `ends[n % ends.count]`. The
    // fixtures end their segments with `\r` alone, so every 0x0D is one.
    static func rewritten(_ data: Data, _ ends: [String]) -> Data {
        var out = Data()
        var n = 0
        for byte in data {
            if byte == 0x0D {
                out.append(contentsOf: Array(ends[n % ends.count].utf8))
                n += 1
            } else {
                out.append(byte)
            }
        }
        return out
    }

    @Test("Every valid fixture comes back as its bytes, with \\r, \\n, \\r\\n or mixed ends, with and without a final one")
    func corpusRoundTrip() throws {
        for url in try FixtureCorpus.validFixtureURLs() {
            let read = try Data(contentsOf: url)
            let bare = Data(read.last == 0x0D ? read.dropLast() : read[...])
            for base in [bare, bare + [0x0D]] {
                for ends in [["\r"], ["\n"], ["\r\n"], ["\r", "\n", "\r\n"]] {
                    let input = Self.rewritten(base, ends)
                    let message = try Parser().parse(input)
                    #expect(message.serialize(keepingSegmentTerminators: true) == input,
                            "\(url.lastPathComponent) \(ends.map { $0.unicodeScalars.map { $0.value } }) final \(base.last == 0x0D)")
                }
            }
        }
    }

    @Test("After set, clear or insertRepetition on one value, only that value's bytes differ",
          arguments: ["set", "clear", "insertRepetition"])
    func everyEdit(_ edit: String) throws {
        func apply(_ message: inout Message) throws {
            switch edit {
            case "set": try message.set("EDITED", at: try Path("EVN-2"))
            case "clear": try message.clear(at: try Path("EVN-2"))
            default: try message.insertRepetition("X", at: try Path("PV1-2~1"))
            }
        }
        let ends = ["\r\n", "\n", "\r\n"]
        var plain = try Parser().parse(Self.wire(["\r", "\r", "\r"]))
        try apply(&plain)
        var kept = try Parser().parse(Self.wire(ends))
        try apply(&kept)
        // The edit as serialize() writes it (only the value changes there), each \r put back as read.
        #expect(kept.serialize(keepingSegmentTerminators: true) == Self.rewritten(plain.serialize(), ends))
        #expect(kept.serialize(keepingSegmentTerminators: true) != Data(Self.wire(ends).utf8))
    }

    @Test("Under .strict, from MessageBuilder, and with no segments, the kept form is serialize()'s")
    func strictBuiltAndEmpty() throws {
        let strict = Parser(options: ParserOptions(lineTerminator: .strict))
        for url in try FixtureCorpus.validFixtureURLs() {
            let message = try strict.parse(Data(contentsOf: url))
            #expect(message.serialize(keepingSegmentTerminators: true) == message.serialize(), "\(url.lastPathComponent)")
        }
        var builder = MessageBuilder(version: .v2_5_1)
        _ = builder.msh(messageType: (code: "ADT", triggerEvent: "A01"), messageControlID: "P04")
        builder.appendSegment(id: "EVN", fields: [.scalar("A01")])
        let built = try builder.build()
        #expect(built.segmentTerminators.isEmpty)
        #expect(built.serialize(keepingSegmentTerminators: true) == built.serialize())
        let empty = Message(version: .v2_5_1, encodingCharacters: .default, segments: [])
        #expect(empty.serialize(keepingSegmentTerminators: true) == empty.serialize())
    }

    @Test("BatchParser and StreamingBatchParser messages report a carriage return for every segment")
    func batchParsers() throws {
        let batch = "BHS\r\n" + Self.wire(["\r\n", "\r\n", "\r\n"]) + "BTS|1\r\n"
        let file = try BatchParser().parse(batch)
        let fromFile = try #require(file.batches.first?.messages.first)
        var streaming = StreamingBatchParser()
        var streamed = try streaming.feed(Data(batch.utf8))
        streamed += try streaming.finish()
        #expect(streamed.count == 1)
        for message in [fromFile] + streamed {
            #expect(message.segmentTerminators == [.carriageReturn, .carriageReturn, .carriageReturn])
        }
    }

    @Test("After set(_:at:) only the edited value differs")
    func editKeepsTheRest() throws {
        let input = Self.wire(["\r\n", "\n", "\r\n"])
        var message = try Parser().parse(input)
        try message.set("EDITED", at: try Path("EVN-2"))
        let expected = input.replacingOccurrences(of: "EVN|A01|20261130120000", with: "EVN|A01|EDITED")
        #expect(message.serialize(keepingSegmentTerminators: true) == Data(expected.utf8))
    }

    @Test("Over the corpus, an MSH-10 edit changes the MSH line alone")
    func corpusEdit() throws {
        for url in try FixtureCorpus.validFixtureURLs() {
            let input = Self.rewritten(try Data(contentsOf: url), ["\r\n"])
            var message = try Parser().parse(input)
            try message.set("P04EDIT", at: try Path("MSH-10"))
            // Latin-1 maps each byte to one scalar and back, so a fixture in any character set survives.
            let text = String(data: input, encoding: .isoLatin1) ?? ""
            var lines = text.components(separatedBy: "\r\n")
            let separator = String(message.encodingCharacters.fieldSeparator)
            var fields = lines[0].components(separatedBy: separator)
            while fields.count <= 9 { fields.append("") }
            fields[9] = "P04EDIT"
            lines[0] = fields.joined(separator: separator)
            let expected = lines.joined(separator: "\r\n").data(using: .isoLatin1)
            #expect(message.serialize(keepingSegmentTerminators: true) == expected, "\(url.lastPathComponent)")
        }
    }

    @Test("A message built in code writes \\r")
    func builtWritesCarriageReturn() throws {
        let parsed = try Parser().parse(Self.wire(["\r\n", "\r\n", "\r\n"]))
        let built = Message(version: parsed.version, encodingCharacters: parsed.encodingCharacters, segments: parsed.segments)
        #expect(built.serialize(keepingSegmentTerminators: true) == built.serialize())
        #expect(built.serialize().last == 0x0D)
    }

    @Test("The final terminator follows trailingSegmentTerminator; a blank line is not written back")
    func finalAndBlank() throws {
        var message = try Parser().parse(Self.wire(["\r\n", "\r\n"]))
        #expect(message.serialize(keepingSegmentTerminators: true) == Data(Self.wire(["\r\n", "\r\n"]).utf8))
        message.trailingSegmentTerminator = true
        #expect(message.serialize(keepingSegmentTerminators: true) == Data(Self.wire(["\r\n", "\r\n", "\r\n"]).utf8))
        let blank = try Parser().parse(Self.lines[0] + "\r\n\r\n" + Self.lines[1] + "\r\n" + Self.lines[2] + "\r\n")
        #expect(blank.serialize(keepingSegmentTerminators: true) == Data(Self.wire(["\r\n", "\r\n", "\r\n"]).utf8))
    }
}
