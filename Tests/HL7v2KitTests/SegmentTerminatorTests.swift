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
}
