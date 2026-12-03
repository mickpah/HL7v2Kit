// SegmentTrailingEmptyPartsTests.swift
// #79: a segment in hand gives a field's or repetition's text without its trailing empty parts, as the message-level
// `wireText(at:trailingEmptyParts:)` does (#74), with no scan of a message. Synthetic messages and the fixtures.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("A segment's text without its trailing empty parts (#79)")
struct SegmentTrailingEmptyPartsTests {
    @Test("The issue's rows: PID-8 `F`, `F^`, `^F` and `^F^` read as two values", arguments: [
        ("F", "F"), ("F^", "F"), ("^F", "^F"), ("^F^", "^F"), ("A&B&^C^", "A&B^C"), ("F^~^G^", "F~^G"),
    ])
    func rows(written: String, expected: String) throws {
        let message = try Parser().parse("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1\rPID|1||1^^^H^MR||X^Y||19800101|\(written)\r")
        let pid = try #require(message.segments.last)
        let encoding = message.encodingCharacters
        #expect(pid.wireText(field: 8, encoding: encoding, trailingEmptyParts: .omitted) == expected)
        #expect(pid.wireText(field: 8, encoding: encoding, trailingEmptyParts: .kept) == written)
        #expect(pid.wireText(field: 8, repetition: 1, encoding: encoding, trailingEmptyParts: .omitted)
                == message.wireText(at: try Path("PID-8[1]"), trailingEmptyParts: .omitted))
    }

    @Test("Agreement over the fixtures: `.omitted` is the message-level form, `.kept` the plain segment-level one")
    func agreesWithTheMessage() throws {
        for url in try FixtureCorpus.validFixtureURLs() {
            let name = url.lastPathComponent
            let message = try Parser().parse(Data(contentsOf: url))
            let encoding = message.encodingCharacters
            var occurrence: [String: Int] = [:]
            for segment in message.segments {
                let id = segment.segmentID
                occurrence[id, default: 0] += 1
                let n = occurrence[id] ?? 1
                for (f, field) in segment.fields.enumerated() where f >= 1 {
                    for r in [nil] + (1...(field.repetitions.count + 1)).map(Optional.some) {
                        let path = Path(segmentID: id, segmentIndex: n, field: f, repetition: r)
                        #expect(segment.wireText(field: f, repetition: r, encoding: encoding, trailingEmptyParts: .omitted)
                                == message.wireText(at: path, trailingEmptyParts: .omitted), "\(name) \(path)")
                        #expect(segment.wireText(field: f, repetition: r, encoding: encoding, trailingEmptyParts: .kept)
                                == segment.wireText(field: f, repetition: r, encoding: encoding), "\(name) \(path)")
                    }
                }
            }
        }
    }

    @Test("Each repetition of a long field reads alone as the whole field reads it (#81)")
    func eachRepetitionOfALongField() throws {
        let forms = ["F", "F^", "^F^", "A&B&^C^", "", "\"\"", "^", "X^^&^"]
        let written = (0..<203).map { forms[$0 % forms.count] }.joined(separator: "~")
        let message = try Parser().parse("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1\rPID|1||\(written)\r")
        let pid = try #require(message.segments.last)
        let encoding = message.encodingCharacters
        let whole = try #require(pid.wireText(field: 3, encoding: encoding, trailingEmptyParts: .omitted))
        let parts = whole.split(separator: "~", omittingEmptySubsequences: false).map(String.init)
        #expect(parts.count == 203)
        for (index, part) in parts.enumerated() {
            #expect(pid.wireText(field: 3, repetition: index + 1, encoding: encoding, trailingEmptyParts: .omitted) == part,
                    "repetition \(index + 1)")
        }
        #expect(pid.wireText(field: 3, repetition: 204, encoding: encoding, trailingEmptyParts: .omitted) == nil)
        #expect(pid.wireText(field: 3, repetition: 0, encoding: encoding, trailingEmptyParts: .omitted) == nil)
    }
}
