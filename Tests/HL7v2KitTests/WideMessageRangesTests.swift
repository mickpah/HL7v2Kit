// WideMessageRangesTests.swift
// #75: message ranges in UTF-16 and UTF-32 input, rolled into 3.47.0 (owner, 2 Dec). Synthetic messages, no patient
// data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Message ranges in UTF-16 and UTF-32 input (#75)")
struct WideMessageRangesTests {
    static func text(_ n: Int, _ msh18: String) -> String {
        "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|\(n)|P|2.5.1|||||AUS|\(msh18)\rPID|1||X^^^H^MR\r"
    }

    @Test("The issue's rows: two ranges, each read in the set it was written in", arguments: [
        (String.Encoding.utf16BigEndian, [UInt8](), "UNICODE UTF-16", CharacterEncoding.utf16BigEndian),
        (.utf16LittleEndian, [0xFF, 0xFE], "UNICODE UTF-16", .utf16LittleEndian),
        (.utf32BigEndian, [], "UNICODE UTF-32", .utf32BigEndian),
    ])
    func wide(encoding: String.Encoding, mark: [UInt8], msh18: String, expected: CharacterEncoding) throws {
        let data = Data(mark) + (Self.text(1, msh18) + Self.text(2, msh18)).data(using: encoding)!
        for options in [CarriedTextOptions(), [.framingBytesInValues, .indentedMessageStarts]] {
            let ranges = Parser.messageRanges(inCarried: data, options: options)
            #expect(ranges.count == 2, "\(expected)")
            let messages = try ranges.map { try Parser().parse(Data(data[$0])) }
            #expect(messages.map { $0["MSH-10"] } == ["1", "2"], "\(expected)")
            #expect(messages.map(\.characterEncoding) == [expected, expected], "\(expected)")
            // Whole code units: each range starts at the `M` and is a multiple of the unit.
            let unit = expected == .utf32BigEndian ? 4 : 2
            #expect(ranges.allSatisfy { ($0.lowerBound - mark.count) % unit == 0 && $0.count % unit == 0 }, "\(expected)")
        }
        #expect(Parser.messageRanges(inCarried: data) == Parser.messageRanges(inCarried: data, options: []))
    }
}
