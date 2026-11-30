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

    // Every OBR-16 finding that compares it with ORC-12.
    static func mismatches(_ message: Message, _ validator: Validator = au) -> [ValidationIssue] {
        validator.validate(message).issues.filter {
            $0.location.segmentID == "OBR" && $0.location.fieldIndex == 16
                && ($0.code == .pairedFieldMismatch(item: "00226") || $0.code == .correlatedValueMismatch)
        }
    }

    // MARK: - OBR-16 = ORC-12: the base pair (P08-4)

    @Test("OBR-16 and ORC-12 that both carry a provider must hold the same one: one finding, the base pair's")
    func sameOrderingProvider() throws {
        let same = try Self.message("ORM^O01", ["PID|1"] + Self.order("D1^SMITH^JANE", "D1^SMITH^JANE"))
        #expect(Self.mismatches(same).isEmpty)
        let empty = try Self.message("ORM^O01", ["PID|1"] + Self.order("", "D1^SMITH^JANE"))
        #expect(Self.mismatches(empty).isEmpty)
        for obr in ["D1^JONES^JANE", "D1^SMITH"] {
            let different = try Self.message("ORU^R01", ["PID|1"] + Self.order("D1^SMITH^JANE", obr))
            for validator in [Self.au, Validator(locale: .international)] {
                let found = Self.mismatches(different, validator)
                #expect(found.map(\.code) == [.pairedFieldMismatch(item: "00226")], "\(obr): \(found.map(\.message))")
                #expect(found.first?.severity == .error)
            }
        }
    }

    // MARK: - An OBR's own ORC (P08-2)

    // 0 MSH, 1 PID, 2 PV1, 3 ORC, 4 OBR, 5 OBX, 6 OBR, 7 OBX: the second order group has no ORC.
    static func twoGroups(_ type: String = "ORU^R01", version: String = "2.4", head: String = "PID|1\rPV1|1|O") throws -> Message {
        try message(type, [head, "ORC|RE|P1||||||||||D1^SMITH^JANE", "OBR|1|P1", "OBX|1|ST|C^Code^L||x",
                           "OBR|2|P2", "OBX|1|ST|C^Code^L||y"], version: version)
    }

    @Test("Without spans, the second OBR and its OBX have no ORC; the first group keeps its own")
    func walkOwnGroup() throws {
        let message = Self.au.scoped(try Self.twoGroups())
        guard case .walk = message.groupScoping else {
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
        let each = Self.au.scoped(try Self.message("ORU^R01", ["PID|1", "ORC|RE|P1", "OBR|1|P1", "OBX|1|ST|C^Code^L||x",
                                                "ORC|RE|P2", "OBR|2|P2", "OBX|1|ST|C^Code^L||y"]))
        #expect(each.associatedIndex("ORC", fromIndex: 6) == 5 && each.associatedIndex("ORC", fromIndex: 7) == 5)
        #expect(each.associatedIndex("ORC", fromIndex: 3) == 2 && each.associatedIndex("ORC", fromIndex: 4) == 2)
        let order = Self.au.scoped(try Self.message("ORM^O01", ["PID|1"] + Self.order("D1^SMITH^JANE", "D1^SMITH^JANE") + ["NTE|1||n"]))
        #expect(order.associatedIndex("ORC", fromIndex: 3) == 2 && order.associatedIndex("ORC", fromIndex: 4) == 2)
    }

    @Test("Without spans, an OBX's OBR is its own order group's, with or without an ORC")
    func walkOwnOBR() throws {
        let message = Self.au.scoped(try Self.twoGroups())
        guard case .walk = message.groupScoping else { Issue.record("expected the walk"); return }
        #expect(message.associatedIndex("OBR", fromIndex: 7) == 6)
        #expect(message.associatedIndex("OBR", fromIndex: 5) == 4)
        // 0 MSH, 1 PID, 2 PV1, 3 OBR, 4 OBX, 5 OBR, 6 OBX: no ORC at all.
        let bare = Self.au.scoped(try Self.message("ORU^R01", ["PID|1", "PV1|1|O", "OBR|1|P1", "OBX|1|ST|C^Code^L||x",
                                                               "OBR|2|P2", "OBX|1|ST|C^Code^L||y"]))
        guard case .walk = bare.groupScoping else { Issue.record("expected the walk"); return }
        #expect(bare.associatedIndex("OBR", fromIndex: 6) == 5 && bare.associatedIndex("OBR", fromIndex: 4) == 3)
        #expect(bare.associatedIndex("OBR", fromIndex: 1) == 3)
        #expect(bare.associatedIndex("ORC", fromIndex: 5) == nil)
    }

    @Test("An ORC governs several OBRs where a repeat below it holds OBR without an ORC of its own")
    func governingStructures() throws {
        func governs(_ id: String, _ version: Version) throws -> Bool {
            try #require(MessageStructureTable.structure(id, version: version)).orcGovernsSeveralOBRs
        }
        for version in [Version.v2_7_1, .v2_8_2, .v2_9, .v2_9_1] {
            for id in ["CCR_I16", "CCI_I22", "CCM_I21", "CCU_I20", "CQU_I19"] {
                #expect(try governs(id, version), "\(id) v\(version.rawValue)")
            }
        }
        for version in [Version.v2_3, .v2_3_1, .v2_4, .v2_5_1, .v2_6, .v2_7_1, .v2_8_2, .v2_9, .v2_9_1] {
            #expect(try !governs("ORU_R01", version), "ORU_R01 v\(version.rawValue)")
        }
        // The open order-detail slot ("OBR, etc.") of v2.3 and v2.3.1, and patient care.
        for version in [Version.v2_3, .v2_3_1] {
            for id in ["ORM_O01", "ORR_O02", "OSR_Q06"] {
                #expect(try governs(id, version), "\(id) v\(version.rawValue)")
            }
        }
        for version in [Version.v2_3, .v2_4, .v2_9_1] {
            #expect(try governs("PPR_PC1", version), "PPR_PC1 v\(version.rawValue)")
        }
        #expect(try !governs("ORM_O01", .v2_4) && !governs("ORM_O01", .v2_5_1) && !governs("OML_O21", .v2_5_1))
    }

    @Test("Without spans, a CCR's ORC governs each OBR of its order, as the structure prints and the spans read")
    func walkGoverningORC() throws {
        // 0 MSH, 1 RF1, 2 PRD, 3 ORC, 4 OBR, 5 OBR, 6 PID, 7 PV1, 8 EVN: the EVN deviates, so the walk applies.
        let lines = ["RF1|A", "PRD|RP", "ORC|NW", "OBR|1|PON1", "OBR|2", "PID|1", "PV1|1|O"]
        let deviating = Validator().scoped(try Self.message("CCR^I16^CCR_I16", lines + ["EVN|A01"], version: "2.7.1"))
        guard case .walk = deviating.groupScoping else { Issue.record("expected the walk"); return }
        #expect(deviating.associatedIndex("ORC", fromIndex: 5) == 3 && deviating.associatedIndex("ORC", fromIndex: 4) == 3)
        let clean = try Self.message("CCR^I16^CCR_I16", lines, version: "2.7.1")
        func numbers(_ message: Message) -> [String] {
            Validator().validate(message).issues
                .filter { $0.code == .conditionalFieldMissing && $0.location.segmentID == "OBR" && [2, 3].contains($0.location.fieldIndex ?? 0) }
                .map(\.location.pathDescription)
        }
        #expect(numbers(clean) == ["OBR[2]-2", "OBR[2]-3"])
        #expect(numbers(try Self.message("CCR^I16^CCR_I16", lines + ["EVN|A01"], version: "2.7.1")) == numbers(clean))
    }

    @Test("Without a structure to read, the walk keeps an ORC over every OBR up to the next ORC")
    func walkWithoutStructure() throws {
        let unknown = Self.au.scoped(try Self.message("ZZZ^Z99", ["PID|1", "ORC|RE|P1", "OBR|1|P1", "OBX|1|ST|C^Code^L||x",
                                                                  "OBR|2|P2", "OBX|1|ST|C^Code^L||y"]))
        guard case .walk = unknown.groupScoping else { Issue.record("expected the walk"); return }
        #expect(unknown.associatedIndex("ORC", fromIndex: 5) == 2 && unknown.associatedIndex("OBR", fromIndex: 6) == 3)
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
