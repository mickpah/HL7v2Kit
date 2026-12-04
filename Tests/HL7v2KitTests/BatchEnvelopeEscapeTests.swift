// BatchEnvelopeEscapeTests.swift
// #86: BatchValidator checks each FHS, BHS, BTS and FTS value for an undefined or unclosed escape, as a message value
// is checked, with the delimiters its line was read with. Synthetic batches, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Batch envelope values are checked for undefined escapes (#86)")
struct BatchEnvelopeEscapeTests {
    static func message(_ version: String = "2.5.1") -> String {
        "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|\(version)\rPID|1\r"
    }
    static func escapes(_ wire: String, options: ValidationOptions = .init()) throws -> [ValidationIssue] {
        BatchValidator(options: options).validate(try BatchParser().parse(wire)).batchIssues
            .filter { $0.code == .escapeSequenceUndefined }
    }
    static func place(_ issue: ValidationIssue) -> String {
        "\(issue.location.segmentID)[\(issue.location.segmentIndex)]-\(issue.location.fieldIndex ?? 0)"
    }

    @Test("An undefined or unclosed escape in FHS, BHS, BTS and FTS is reported at its line and occurrence")
    func eachEnvelopeLine() throws {
        let wire = "FHS|^~\\&|A|B|C|D|20260101||NAME|f\\Q\\|CTRL\r"
            + "BHS|^~\\&|A|B|C|D|20260101||NAME|fine|C1\r" + Self.message() + "BTS|1|t\\Q\\\r"
            + "BHS|^~\\&|A|B|C|D|20260101||NAME|open\\Qb|C2\r" + Self.message() + "BTS|1\r"
            + "FTS|2|z\\Q\\\r"
        let issues = try Self.escapes(wire)
        #expect(issues.map(Self.place) == ["FHS[1]-10", "BTS[1]-2", "BHS[2]-10", "FTS[1]-2"])
        try #require(issues.count == 4)
        #expect(issues.allSatisfy { $0.severity == .warning })
        #expect(issues[2].message.contains("\\Qb"))
        var quiet = ValidationOptions()
        quiet.escapeSequenceSeverity = nil
        #expect(try Self.escapes(wire, options: quiet).isEmpty)
    }

    @Test("An escape finding follows its line's field findings")
    func afterFieldFindings() throws {
        let wire = "BHS|^~\\&|A|B|C|D|20260101||NAME|\\Q\\" + String(repeating: "C", count: 81) + "|C1\r"
            + Self.message() + "BTS|1\r"
        let issues = BatchValidator().validate(try BatchParser().parse(wire)).batchIssues
        let length = try #require(issues.firstIndex { $0.code == .fieldLengthOutOfRange(length: "80", actual: 82) })
        let escape = try #require(issues.firstIndex { $0.code == .escapeSequenceUndefined })
        #expect(length < escape)
    }

    @Test("A BHS with its own delimiters is read with its escape character, and so is its BTS; an FTS by its FHS")
    func ownDelimiters() throws {
        let batch = "BHS#^~$&#A#B#C#D#20260101##NAME#x$Q$y\\Q\\z#C1\r" + Self.message() + "BTS#1#t$Q$u\\Q\\\r"
        let issues = try Self.escapes(batch)
        #expect(issues.map(Self.place) == ["BHS[1]-10", "BTS[1]-2"])
        #expect(issues.allSatisfy { $0.message.contains("$Q$") && !$0.message.contains("\\Q\\") })
        let file = "FHS#^~$&#A#B#C#D#20260101##NAME#\\Q\\#C1\r" + Self.message() + "FTS#1#$Q$\r"
        #expect(try Self.escapes(file).map(Self.place) == ["FTS[1]-2"])
    }

    @Test("\\P\\ in an envelope value follows the first message's version, and is not reported with no message")
    func truncationEscape() throws {
        func wire(_ body: String) -> String { "BHS|^~\\&|A|B|C|D|20260101||NAME|a\\P\\b|C1\r" + body + "BTS|1\r" }
        #expect(try Self.escapes(wire(Self.message("2.5.1"))).map(Self.place) == ["BHS[1]-10"])
        #expect(try Self.escapes(wire(Self.message("2.7.1"))).isEmpty)
        #expect(try Self.escapes(wire("")).isEmpty)
    }

    @Test("Read with its own delimiters, an envelope value's length is measured as before")
    func lengthsUnchanged() throws {
        func lengths(_ comment: String) throws -> [ValidationIssue] {
            let wire = "BHS#^~$&#A#B#C#D#20260101##NAME#\(comment)#C1\r" + Self.message() + "BTS#1\r"
            return BatchValidator().validate(try BatchParser().parse(wire)).batchIssues.filter {
                if case .fieldLengthOutOfRange = $0.code { return true } else { return false }
            }
        }
        #expect(try lengths(String(repeating: "C", count: 78) + "$F$").isEmpty)
        #expect(try lengths(String(repeating: "C", count: 81)).count == 1)
    }
}
