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
}
