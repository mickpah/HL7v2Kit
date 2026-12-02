// TrailingEmptyPartsTests.swift
// #74: a place's text without its trailing empty parts, rolled into 3.47.0 (owner, 2 Dec). Synthetic messages, no
// patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("A place's text without trailing empty parts (#74)")
struct TrailingEmptyPartsTests {
    static func message(pid8: String) throws -> Message {
        try Parser().parse("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1\rPID|1||X^^^H^MR||Y^Z||19800101|\(pid8)\r")
    }

    @Test("The issue's rows: the place's text with trailing empty components and subcomponents left out", arguments: [
        ("^F", "^F"), ("^F^", "^F"), ("^F^^", "^F"), ("A&B^C", "A&B^C"), ("A&B&^C", "A&B^C"),
        ("X^^^H^MR", "X^^^H^MR"), ("X^^^H^MR^", "X^^^H^MR"), ("F\\S\\", "F\\S\\"), ("\"\"^", "\"\""), ("^^", ""),
        ("^F^~A&^", "^F~A"), ("A^~", "A~"),
    ])
    func omitted(written: String, expected: String) throws {
        let message = try Self.message(pid8: written)
        #expect(message.wireText(at: try Path("PID-8"), trailingEmptyParts: .omitted) == expected, "\(written)")
        #expect(message.wireText(at: try Path("PID-8"), trailingEmptyParts: .kept) == written)
        #expect(message.wireText(at: try Path("PID-8")) == written)
    }

    @Test("At a repetition and a component; a subcomponent and MSH-2 read as written")
    func levels() throws {
        let message = try Self.message(pid8: "A&B&^C~D^")
        #expect(message.wireText(at: try Path("PID-8.1"), trailingEmptyParts: .omitted) == "A&B")
        #expect(message.wireText(at: try Path("PID-8~2"), trailingEmptyParts: .omitted) == "D")
        #expect(message.wireText(at: try Path("PID-8.1.2"), trailingEmptyParts: .omitted) == "B")
        #expect(message.wireText(at: try Path("MSH-2"), trailingEmptyParts: .omitted) == "^~\\&")
        #expect(message.wireText(at: try Path("PID-9"), trailingEmptyParts: .omitted) == nil)
        // Serialising is unchanged.
        #expect(message.serialize() == Data("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1\rPID|1||X^^^H^MR||Y^Z||19800101|A&B&^C~D^\r".utf8))
    }
}
