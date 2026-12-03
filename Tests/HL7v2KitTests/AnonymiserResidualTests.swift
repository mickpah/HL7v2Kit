// AnonymiserResidualTests.swift
// #83: identifying values the anonymiser passed through. Synthetic markers, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Anonymiser: the residuals (#83)")
struct AnonymiserResidualTests {
    static let versions: [Version] = [.v2_3, .v2_3_1, .v2_4, .v2_5_1, .v2_6, .v2_7_1, .v2_8_2, .v2_9, .v2_9_1]

    static func anonymised(_ version: Version, _ body: [String], keyed: Bool) throws -> Message {
        let wire = (["MSH|^~\\&|SND|FAC|RCV|FAC|20261203120000||ORU^R01|P14|P|\(version.rawValue)"] + body)
            .joined(separator: "\r") + "\r"
        let message = try Parser().parse(wire)
        return keyed ? Anonymiser(key: 7).anonymise(message) : Anonymiser(legacySalt: 7).anonymise(message)
    }

    @Test("XTN.17, the shared telecommunication identifier, is emptied under a key; XTN.18 is kept (v2.6 on)",
          arguments: [Version.v2_6, .v2_7_1, .v2_8_2, .v2_9, .v2_9_1])
    func sharedTelecommunicationIdentifier(version: Version) throws {
        let xtn = (["MKRPHONE"] + Array(repeating: "", count: 15) + ["MKRSHAREDID&MKRAUTH", "1"]).joined(separator: "^")
        let out = try Self.anonymised(version, ["PID|1||MKRID^^^H^MR||MKRFAM^MKRGIV||||||||\(xtn)"], keyed: true)
        #expect((out.wireText(at: try Path("PID-13.17")) ?? "").isEmpty, "\(version.rawValue)")
        #expect(out["PID-13.18"] == "1", "\(version.rawValue)")
        #expect(!out.serialize().contains(Data("MKRSHAREDID".utf8)), "\(version.rawValue)")
        let tool = try Self.anonymised(version, ["PID|1||MKRID^^^H^MR||MKRFAM^MKRGIV||||||||\(xtn)"], keyed: false)
        #expect(!tool.serialize().contains(Data("MKRSHAREDID".utf8)), "\(version.rawValue) tool")
    }

    @Test("OBX-5 under an OBX-2 the version does not define is redacted, as free text is",
          arguments: versions, [true, false])
    func undefinedValueType(version: Version, keyed: Bool) throws {
        for code in ["XYZ", "xyz", " Q9 "] {
            let out = try Self.anonymised(version, ["PID|1||MKRID^^^H^MR||MKRFAM", "OBX|1|\(code)|C^Code^L||MKRSECRET^MKRMORE"],
                                          keyed: keyed)
            #expect(out["OBX-5"] == "[REDACTED]", "\(version.rawValue) \(code) keyed \(keyed)")
            #expect(!out.serialize().contains(Data("MKRSECRET".utf8)), "\(version.rawValue) \(code) keyed \(keyed)")
        }
    }

    @Test("OBX-5 under a defined type that does not identify is kept", arguments: versions)
    func definedValueType(version: Version) throws {
        let out = try Self.anonymised(version, ["PID|1||MKRID^^^H^MR||MKRFAM", "OBX|1|NM|C^Code^L||42"], keyed: true)
        #expect(out["OBX-5"] == "42", "\(version.rawValue)")
    }
}
