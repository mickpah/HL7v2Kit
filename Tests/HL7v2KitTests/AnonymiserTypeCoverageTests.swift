// AnonymiserTypeCoverageTests.swift
// #67: anonymiser coverage that follows the field's data type. Built from the grammars, so a field a
// grammar adds is covered without a test edit. Synthetic markers, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Anonymiser: coverage by data type (#67)")
struct AnonymiserTypeCoverageTests {
    static let versions: [Version] = [.v2_3, .v2_3_1, .v2_4, .v2_5_1, .v2_6, .v2_7_1, .v2_8_2, .v2_9, .v2_9_1]

    static func header(_ version: Version) -> String {
        "MSH|^~\\&|SND|FAC|RCV|FAC|20261130120000||ADT^A01|P07|P|\(version.rawValue)"
    }

    static func anonymised(_ wire: String, keyed: Bool) throws -> Message {
        let message = try Parser().parse(wire)
        return keyed ? Anonymiser(key: 7).anonymise(message) : Anonymiser(legacySalt: 7).anonymise(message)
    }

    @Test("Every field a version types as identifying is replaced, in every segment, but the kept ones",
          arguments: [true, false])
    func everyIdentifyingField(keyed: Bool) throws {
        var checked = 0
        for version in Self.versions {
            for (id, grammar) in SegmentGrammarTable.table(for: version).sorted(by: { $0.key < $1.key })
            where !Parser.isSeparatorSegment(id) {
                // A marker in component 1 of every identifying field: each type's rule replaces it.
                let identifying = grammar.fields.filter { Anonymiser.typeRules[$0.dataType] != nil }
                guard let last = identifying.map(\.index).max() else { continue }
                var fields = Array(repeating: "", count: last + 1)
                for field in identifying { fields[field.index] = "MKR\(id)\(field.index)" }
                fields[0] = id
                let out = try Self.anonymised(Self.header(version) + "\r" + fields.joined(separator: "|"), keyed: keyed)
                for field in identifying {
                    let text = (out.segments[1].field(field.index)?.repetitions ?? [])
                        .map { (repetition: Repetition) in Anonymiser.text(repetition) }.joined(separator: "~")
                    let kept = Anonymiser.kept[id]?[field.index] != nil
                    #expect(text.contains("MKR") == kept,
                            "\(version.rawValue) \(id)-\(field.index) \(field.dataType) keyed \(keyed): \(text)")
                    checked += 1
                }
            }
        }
        #expect(checked > 2000)
    }

    @Test("MSH-21, the message profile, is kept")
    func messageProfileKept() throws {
        let wire = "MSH|^~\\&|SND|FAC|RCV|FAC|20261130120000||ADT^A01|P07|P|2.9.1|||||||||SYN-PROFILE^TESTFAC^2.999.2^ISO\r"
        for keyed in [true, false] {
            #expect(try Self.anonymised(wire, keyed: keyed)["MSH-21.1"] == "SYN-PROFILE", "keyed \(keyed)")
        }
    }

    @Test("Under a key a value maps alike in a newly covered field, so linkage survives")
    func newlyCoveredLinkage() throws {
        // STF-2, the staff identifier list (CX), was not covered; PID-3 was.
        let wire = Self.header(.v2_5_1) + "\rPID|1||4455667^^^TESTFAC^MR\rSTF|1|4455667^^^TESTFAC^MR\r"
        let out = try Self.anonymised(wire, keyed: true)
        #expect(out["PID-3.1"] != "4455667")
        #expect(out["STF-2.1"] == out["PID-3.1"])
    }

    // MARK: - OBX-5 and OBR-32 to OBR-35 (P07-2)

    @Test("OBX-5 is replaced by the rule its OBX-2 type takes", arguments: [true, false])
    func observationValueByType(keyed: Bool) throws {
        for (type, value) in [("XPN", "MKRFAMILY^MKRGIVEN"), ("CX", "MKRID^^^TESTFAC^MR"), ("XAD", "MKRSTREET^^SYDNEY^NSW^2000"),
                              ("XTN", "MKRPHONE"), ("XCN", "MKRID^MKRFAMILY^MKRGIVEN")] {
            let wire = Self.header(.v2_5_1) + "\rPID|1\rOBR|1|P1\rOBX|1|\(type)|C^Code^L||\(value)\r"
            let out = try Self.anonymised(wire, keyed: keyed)
            let text = out.wireText(at: try Path("OBX-5")) ?? ""
            #expect(!text.contains("MKR") && !text.isEmpty, "\(type) keyed \(keyed): \(text)")
        }
        // A number, and a type the version does not define, are kept as before.
        for (type, value) in [("NM", "140"), ("ZZ", "MKRKEPT")] {
            let wire = Self.header(.v2_5_1) + "\rPID|1\rOBR|1|P1\rOBX|1|\(type)|C^Code^L||\(value)\r"
            #expect(try Self.anonymised(wire, keyed: keyed)["OBX-5"] == value, "\(type) keyed \(keyed)")
        }
    }

    @Test("OBR-32 to OBR-35 replace the name in component 1 and keep the dates (NDL; the v2.4 CM)", arguments: [true, false])
    func intervalProvider(keyed: Bool) throws {
        for version in [Version.v2_4, .v2_5_1] {
            let wire = Self.header(version) + "\rPID|1\rOBR|1|P1" + String(repeating: "|", count: 30)
                + "MKRID&MKRFAMILY&MKRGIVEN^20240101^20240102\r"
            let out = try Self.anonymised(wire, keyed: keyed)
            let name = out.wireText(at: try Path("OBR-32.1")) ?? ""
            #expect(!name.contains("MKR") && name.contains("&"), "\(version.rawValue) keyed \(keyed): \(name)")
            #expect(out["OBR-32.2"] == "20240101" && out["OBR-32.3"] == "20240102", "\(version.rawValue) keyed \(keyed)")
        }
    }

    @Test("Under a key, OBR-32's provider maps as the same provider in OBR-16 does")
    func intervalProviderLinkage() throws {
        let wire = Self.header(.v2_5_1) + "\rPID|1\rOBR|1|P1" + String(repeating: "|", count: 14) + "ID1^Smith^Jane"
            + String(repeating: "|", count: 16) + "ID1&Smith&Jane^20240101^20240102\r"
        let out = try Self.anonymised(wire, keyed: true)
        #expect(out["OBR-16.1"] == out["OBR-32.1.1"] && out["OBR-16.2"] == out["OBR-32.1.2"])
        #expect(out["OBR-16.1"] != "ID1")
    }
}
