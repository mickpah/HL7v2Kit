// PathWildcardPartsTests.swift
// #72: a path with wildcards made from its parts, through the public API alone (no @testable import).
// Synthetic messages, no patient data.

import Foundation
import Testing
import HL7v2Kit

@Suite("A path with wildcards made from its parts (#72)")
struct PathWildcardPartsTests {
    @Test("PID[2]-3[1].1 with both wildcards is PID[*]-3[*].1, and reads what the parsed path reads")
    func bothWildcards() throws {
        let held = Path(segmentID: "PID", segmentIndex: 2, field: 3, repetition: 1, component: 1)
        let made = try held.withWildcards(segment: true, repetition: true)
        let parsed = try Path("PID[*]-3[*].1")
        #expect(made == parsed)
        let message = try Parser().parse("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1\rPID|1||A1^^^H^MR~A2^^^H^MR\rPID|2||B1^^^H^MR\r")
        #expect(message.values(at: made) == message.values(at: parsed))
        #expect(message.values(at: made) == ["A1", "A2", "B1"])
    }

    @Test("Each wildcard alone, a wildcard already held, and a segment alone")
    func eachWildcard() throws {
        let held = Path(segmentID: "OBX", segmentIndex: 2, field: 5, repetition: 3)
        #expect(try held.withWildcards(segment: true) == Path("OBX[*]-5~3"))
        #expect(try held.withWildcards(repetition: true) == Path("OBX[2]-5[*]"))
        #expect(try Path("OBX[*]-5").withWildcards(repetition: true) == Path("OBX[*]-5[*]"))
        #expect(try held.withWildcards() == held)
        #expect(try Path(segmentID: "OBX", segmentIndex: 3).withWildcards(segment: true) == Path("OBX[*]"))
    }

    @Test("A combination the string parser refuses throws, as init(_:) would")
    func invalid() {
        // A segment alone names no field, so it has no repetition to name.
        #expect(throws: PathError.self) { try Path(segmentID: "OBX", segmentIndex: 3).withWildcards(repetition: true) }
        // A subcomponent without a component, which only the memberwise initialiser builds.
        #expect(throws: PathError.self) { try Path(segmentID: "PID", field: 3, subcomponent: 2).withWildcards(segment: true) }
        // An index below 1, which the string parser refuses.
        #expect(throws: PathError.self) { try Path(segmentID: "PID", segmentIndex: 0, field: 3, component: 1).withWildcards(repetition: true) }
        #expect(throws: PathError.self) { try Path(segmentID: "PID", field: 3, component: 0).withWildcards(segment: true) }
        #expect(throws: PathError.self) { try Path(segmentID: "PID", field: -1).withWildcards(segment: true) }
        // A segment alone (field 0) carrying a component: its text would drop the component.
        #expect(throws: PathError.self) { try Path(segmentID: "PID", field: 0, component: 1).withWildcards(segment: true) }
    }

    @Test("A held occurrence of 0 is no fault when the segment wildcard replaces it")
    func replacedIndex() throws {
        #expect(try Path(segmentID: "PID", segmentIndex: 0, field: 3).withWildcards(segment: true) == Path("PID[*]-3"))
    }
}
