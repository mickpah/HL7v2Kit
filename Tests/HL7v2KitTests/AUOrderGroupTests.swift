// AUOrderGroupTests.swift
// P08: the ordering provider in both places (ADRM 2021.1 p 223), and an order group's own ORC.
// Synthetic messages, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Order groups: the ordering provider in both places, and an OBR's own ORC")
struct AUOrderGroupTests {
    static let au = Validator(locale: .auLocalisation)

    static func message(_ type: String, _ lines: [String], version: String = "2.4") throws -> Message {
        try Parser().parse((["MSH|^~\\&|SND|FAC|RCV|FAC|20261130120000||\(type)|P08|P|\(version)"] + lines)
            .joined(separator: "\r") + "\r")
    }

    // ORC with ORC-12 = `orc`, OBR with OBR-16 = `obr`.
    static func order(_ orc: String, _ obr: String) -> [String] {
        ["ORC|NW|P1" + String(repeating: "|", count: 10) + orc, "OBR|1|P1" + String(repeating: "|", count: 14) + obr]
    }

    static func mismatches(_ message: Message, _ validator: Validator = au) -> [ValidationIssue] {
        validator.validate(message).issues.filter { $0.code == .correlatedValueMismatch && $0.message.contains("ADRM-prose:P-23") }
    }

    // MARK: - OBR-16 = ORC-12 (P08-1)

    @Test("OBR-16 and ORC-12 that both carry a provider must hold the same one (p 223)")
    func sameOrderingProvider() throws {
        let same = try Self.message("ORM^O01", ["PID|1"] + Self.order("D1^SMITH^JANE", "D1^SMITH^JANE"))
        #expect(Self.mismatches(same).isEmpty)
        let fewer = try Self.message("ORM^O01", ["PID|1"] + Self.order("D1^SMITH^JANE", "D1^SMITH"))
        #expect(Self.mismatches(fewer).isEmpty)
        let different = try Self.message("ORU^R01", ["PID|1"] + Self.order("D1^SMITH^JANE", "D1^JONES^JANE"))
        let found = Self.mismatches(different)
        #expect(found.count == 1)
        #expect(found.first?.location.segmentID == "OBR" && found.first?.location.fieldIndex == 16)
        #expect(found.first?.severity == ValidationOptions.default.correlationSeverity)
    }

    @Test("Silent where ORC-12 is empty, in a referral, with the severity off, or where one repetition matches")
    func silentCases() throws {
        let empty = try Self.message("ORM^O01", ["PID|1"] + Self.order("", "D1^SMITH^JANE"))
        #expect(Self.mismatches(empty).isEmpty)
        let referral = try Self.message("REF^I12", ["RF1|P|R|||||20261130", "PID|1"] + Self.order("D1^SMITH^JANE", "D1^JONES^JANE"))
        #expect(Self.mismatches(referral).isEmpty)
        var off = ValidationOptions.default
        off.correlationSeverity = nil
        let different = try Self.message("ORM^O01", ["PID|1"] + Self.order("D1^SMITH^JANE", "D1^JONES^JANE"))
        #expect(Self.mismatches(different, Validator(options: off, locale: .auLocalisation)).isEmpty)
        let repeating = try Self.message("ORM^O01", ["PID|1"] + Self.order("D2^BROWN^ALEX~D1^SMITH^JANE", "D1^SMITH^JANE"))
        #expect(Self.mismatches(repeating).isEmpty)
        #expect(Self.mismatches(different, Validator(locale: .international)).isEmpty)
    }

    // MARK: - An OBR's own ORC (P08-2)

    // 0 MSH, 1 PID, 2 PV1, 3 ORC, 4 OBR, 5 OBX, 6 OBR, 7 OBX: the second order group has no ORC.
    static func twoGroups(_ type: String = "ORU^R01", version: String = "2.4", head: String = "PID|1\rPV1|1|O") throws -> Message {
        try message(type, [head, "ORC|RE|P1||||||||||D1^SMITH^JANE", "OBR|1|P1", "OBX|1|ST|C^Code^L||x",
                           "OBR|2|P2", "OBX|1|ST|C^Code^L||y"], version: version)
    }

    @Test("Without spans, the second OBR and its OBX have no ORC; the first group keeps its own")
    func walkOwnGroup() throws {
        let message = try Self.twoGroups()
        guard case .walk = Self.au.groupScoping(for: message) else {
            Issue.record("expected the walk: ORU_R01's optional PATIENT makes the parses disagree")
            return
        }
        #expect(message.associatedIndex("ORC", fromIndex: 6) == nil)
        #expect(message.associatedIndex("ORC", fromIndex: 7) == nil)
        #expect(!message.segmentExists("ORC", inGroupOf: 6))
        #expect(message.associatedIndex("ORC", fromIndex: 4) == 3 && message.associatedIndex("ORC", fromIndex: 5) == 3)
        #expect(message.associatedIndex("OBR", fromIndex: 3) == 4)
    }

    @Test("The second OBR without an ORC carries its own ordering provider (AU, p 223) and filler number (base)")
    func ownGroupFindings() throws {
        let message = try Self.twoGroups()
        let provider = Self.au.validate(message).issues.filter { $0.message.contains("ADRM-prose:P-21") }
        #expect(provider.map(\.location.segmentID) == ["OBR"] && provider.map(\.location.segmentIndex) == [2])
        let filler = Validator(locale: .international).validate(message).issues
            .filter { $0.location.segmentID == "OBR" && $0.location.fieldIndex == 3 }
        #expect(filler.map(\.location.segmentIndex) == [2], "\(filler.map(\.message))")
    }

    @Test("An ORC before each OBR, and an order with one OBR, read as before")
    func ownGroupUnchanged() throws {
        let each = try Self.message("ORU^R01", ["PID|1", "ORC|RE|P1", "OBR|1|P1", "OBX|1|ST|C^Code^L||x",
                                                "ORC|RE|P2", "OBR|2|P2", "OBX|1|ST|C^Code^L||y"])
        #expect(each.associatedIndex("ORC", fromIndex: 6) == 5 && each.associatedIndex("ORC", fromIndex: 7) == 5)
        #expect(each.associatedIndex("ORC", fromIndex: 3) == 2 && each.associatedIndex("ORC", fromIndex: 4) == 2)
        let order = try Self.message("ORM^O01", ["PID|1"] + Self.order("D1^SMITH^JANE", "D1^SMITH^JANE") + ["NTE|1||n"])
        #expect(order.associatedIndex("ORC", fromIndex: 3) == 2 && order.associatedIndex("ORC", fromIndex: 4) == 2)
    }

    @Test("Without spans, an OBX's OBR is its own order group's, with or without an ORC")
    func walkOwnOBR() throws {
        let message = try Self.twoGroups()
        guard case .walk = Self.au.groupScoping(for: message) else { Issue.record("expected the walk"); return }
        #expect(message.associatedIndex("OBR", fromIndex: 7) == 6)
        #expect(message.associatedIndex("OBR", fromIndex: 5) == 4)
        // 0 MSH, 1 PID, 2 PV1, 3 OBR, 4 OBX, 5 OBR, 6 OBX: no ORC at all.
        let bare = try Self.message("ORU^R01", ["PID|1", "PV1|1|O", "OBR|1|P1", "OBX|1|ST|C^Code^L||x",
                                                "OBR|2|P2", "OBX|1|ST|C^Code^L||y"])
        guard case .walk = Self.au.groupScoping(for: bare) else { Issue.record("expected the walk"); return }
        #expect(bare.associatedIndex("OBR", fromIndex: 6) == 5 && bare.associatedIndex("OBR", fromIndex: 4) == 3)
        #expect(bare.associatedIndex("OBR", fromIndex: 1) == 3)
        #expect(bare.associatedIndex("ORC", fromIndex: 5) == nil)
    }

    @Test("With spans, the second OBR's order group has no ORC either")
    func spansOwnGroup() throws {
        let message = try Self.twoGroups("OUL^R21^OUL_R21", version: "2.5.1", head: "PID|1\rPV1|1|O")
        let scoping = Validator().groupScoping(for: message)
        guard case .spans = scoping else {
            Issue.record("expected a clean OUL_R21 match: \(Validator().groupSpanOutcome(for: message).cause ?? "")")
            return
        }
        let scoped = message.scoped(scoping)
        #expect(scoped.associatedIndex("ORC", fromIndex: 6) == nil && scoped.associatedIndex("ORC", fromIndex: 7) == nil)
        #expect(scoped.associatedIndex("ORC", fromIndex: 4) == 3)
    }
}
