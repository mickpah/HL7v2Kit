// TrailingDelimiterTests.swift
// #71: trailing component and subcomponent separators are no value (v2.3 CH02 2.10 b) 5) iv) and 6); v2.5.1 2.6.1
// and 2.6.2 c)). Synthetic messages, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Trailing delimiters are no value (#71)")
struct TrailingDelimiterTests {
    static func message(pid8: String) throws -> Message {
        try Parser().parse("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1\rPID|1||X^^^H^MR||Y^Z||19800101|\(pid8)\r")
    }

    /// The issue's rows: PID-8 as written, the subscript, `values(at: "PID[*]-8[*]")` and its `.1`.
    static let rows: [(written: String, read: String?, values: [String], firsts: [String])] = [
        ("F", "F", ["F"], ["F"]),
        ("F^", "F", ["F"], ["F"]),
        ("F^^", "F", ["F"], ["F"]),
        ("F~M^", "F", ["F", "M"], ["F", "M"]),
        ("F&", "F", ["F"], ["F"]),
        ("F&^", "F", ["F"], ["F"]),
    ]

    @Test("A field read the same with or without trailing separators; its wire text and bytes are as written", arguments: rows)
    func trailing(written: String, read: String?, values: [String], firsts: [String]) throws {
        let message = try Self.message(pid8: written)
        #expect(message["PID-8"] == read, "\(written)")
        #expect(message.values(at: try Path("PID[*]-8[*]")) == values, "\(written)")
        #expect(message.values(at: try Path("PID[*]-8[*].1")) == firsts, "\(written)")
        #expect(message.wireText(at: try Path("PID-8")) == written)
        let wire = "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1\rPID|1||X^^^H^MR||Y^Z||19800101|\(written)\r"
        #expect(message.serialize() == Data(wire.utf8))
    }

    @Test("A leading empty part keeps the value structured; the HL7 null is a value")
    func leadingAndNull() throws {
        let leading = try Self.message(pid8: "^F")
        #expect(leading["PID-8"] == nil)
        #expect(leading.values(at: try Path("PID[*]-8[*]")).isEmpty)
        #expect(leading["PID-8.2"] == "F")
        let null = try Self.message(pid8: "\"\"^")
        #expect(null["PID-8"] == "\"\"")
        #expect(null.values(at: try Path("PID[*]-8[*]")) == ["\"\""])
    }

    @Test("The HL7 null in a later part is a value; separators alone read as an empty field does")
    func laterNullAndSeparatorsAlone() throws {
        for written in ["F^\"\"", "F&\"\"", "&F"] {
            #expect(try Self.message(pid8: written)["PID-8"] == nil, "\(written)")
        }
        for written in ["^^", "&", ""] {
            let message = try Self.message(pid8: written)
            #expect(message["PID-8"] == "", "\(written)")
            #expect(message.firstSegment(PID.self)?.administrativeSex == "", "\(written)")
            #expect(message.values(at: try Path("PID[*]-8[*]")).isEmpty, "\(written)")
        }
    }

    @Test("OBX-2 written with a trailing separator names its type: the effective type and the format check follow it")
    func observationType() throws {
        let message = try Parser().parse("MSH|^~\\&|A|B|C|D|20260101||ORU^R01|1|P|2.5.1\rOBX|1|NM^|X||abc\r")
        let obx = message.segments[1]
        #expect(DataTypeGrammarTable.effectiveDataType(in: obx, field: 5, repetition: 1, version: .v2_5_1) == "NM")
        let formats = Validator().validate(message).issues.filter { $0.location.segmentID == "OBX" && $0.location.fieldIndex == 5 }
        #expect(formats.map(\.code).contains(.valueFormatInvalid(dataType: "NM")))
    }

    @Test("Typed accessors read through the same rule")
    func typedAccessor() throws {
        let message = try Self.message(pid8: "F^")
        #expect(message.firstSegment(PID.self)?.administrativeSex == "F")
        #expect(Repetition(components: [Component(subcomponents: [Subcomponent("F")]), Component(subcomponents: [Subcomponent("")])]).stringValue == "F")
    }
}
