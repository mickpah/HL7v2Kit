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

    // MARK: - Delivery and administration addresses (P14-2, ruling D2)

    static func fields(_ id: String, _ values: [Int: String]) -> String {
        id + "|" + (1...(values.keys.max() ?? 1)).map { values[$0] ?? "" }.joined(separator: "|")
    }

    static let location = "PC^RM^BD^FAC^^^BLD^FL"

    /// The fields holding a location with an address, and the layout each takes on `version`: the address as an AD in
    /// component 9 (LA1, the v2.3 RXO-8 CM), or spelt out in components 9 to 16 (LA2, the v2.3 RXE-8 CM).
    static func deliveryFields(_ version: Version) -> [(segment: String, field: Int, inline: Bool)] {
        [("RXO", 8, false), ("RXE", 8, version == .v2_3), ("RXD", 13, true), ("RXA", 11, true)]
    }

    @Test("A delivery or administration address is replaced; the rest of its location is kept", arguments: versions, [true, false])
    func deliveryAddress(version: Version, keyed: Bool) throws {
        for (segment, field, inline) in Self.deliveryFields(version) {
            let address = inline ? "MKRSTREET^^MKRCITY^NSW^2000^AU^H" : "MKRSTREET&&MKRCITY&NSW&2000&AU&H"
            let out = try Self.anonymised(version, [Self.fields(segment, [1: "1", field: Self.location + "^" + address])], keyed: keyed)
            let place = "\(version.rawValue) \(segment)-\(field) keyed \(keyed)"
            let text = out.wireText(at: try Path("\(segment)-\(field)")) ?? ""
            #expect(!text.contains("MKR"), "\(place): \(text)")
            #expect(text.hasPrefix(Self.location + "^"), "\(place): \(text)")
            if keyed {
                #expect(out.wireText(at: try Path(inline ? "\(segment)-\(field).14" : "\(segment)-\(field).9.6")) == "AU", "\(place): \(text)")
            }
        }
    }

    @Test("Under a key a delivery address maps as the same address in PID-11 does", arguments: [Version.v2_4, .v2_5_1, .v2_9])
    func deliveryAddressLinkage(version: Version) throws {
        let out = try Self.anonymised(version, ["PID|1||MKRID^^^H^MR||MKRFAM||||||MKRSTREET^^MKRCITY^NSW^2000^AU",
                                                Self.fields("RXD", [1: "1", 13: Self.location + "^MKRSTREET^^MKRCITY^NSW^2000^AU"]),
                                                Self.fields("RXO", [1: "C^Code^L", 8: Self.location + "^MKRSTREET&&MKRCITY&NSW&2000&AU"])],
                                      keyed: true)
        #expect(out["PID-11.1"] == out["RXD-13.9"], "\(version.rawValue)")
        #expect(out["PID-11.1"] == out.wireText(at: try Path("RXO-8.9.1")), "\(version.rawValue)")
    }

    @Test("RXG-28, the dispense-to address withdrawn on v2.9 and v2.9.1, is replaced there as on v2.6 to v2.8.2",
          arguments: [Version.v2_6, .v2_8_2, .v2_9, .v2_9_1], [true, false])
    func dispenseToAddress(version: Version, keyed: Bool) throws {
        let out = try Self.anonymised(version, [Self.fields("RXG", [1: "1", 28: "MKRSTREET^^MKRCITY^NSW^2000"])], keyed: keyed)
        #expect(!(out.wireText(at: try Path("RXG-28")) ?? "MKR").contains("MKR"), "\(version.rawValue) keyed \(keyed)")
    }

    @Test("PL.10 and PIP.5, a location's and a facility's identifier, are kept with them (ruling D2)", arguments: [true, false])
    func locationIdentifiersKept(keyed: Bool) throws {
        let out = try Self.anonymised(.v2_5_1, ["PID|1||MKRID^^^H^MR||MKRFAM", "PV1|1|I|WARD^1^A^FAC^^^^^^LOCID&FAC",
                                                Self.fields("PRA", [1: "K^Key^L", 7: "PRIV^^^^FACID&FAC"])], keyed: keyed)
        #expect(out.wireText(at: try Path("PV1-3.10")) == "LOCID&FAC")
        #expect(out.wireText(at: try Path("PRA-7.5")) == "FACID&FAC")
    }
}
