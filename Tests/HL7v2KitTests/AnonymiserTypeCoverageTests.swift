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

    // The identifying types and the kept fields, written here apart from the code under test, so a type
    // missing from its map or a field wrongly kept fails the test.
    // QIP and QSC, a query's parameters, are redacted whole (#83), so their marker goes too.
    static let identifyingTypes: Set<String> = ["CX", "DLN", "CK", "XPN", "XAD", "XTN", "XCN", "PPN", "CNN",
                                                "EI", "EIP", "PLN", "AUI", "NDL", "QIP", "QSC"]
    static let keptFields: Set<String> = [
        "MSH-21", "EQU-1", "TCC-2", "IPC-7", "SCP-4", "SDD-1", "SDD-2", "SLT-1", "SLT-3", "SLT-4",
        "ITM-1", "ITM-7", "ITM-25", "ITM-32", "IVT-2", "IVT-4", "IVT-7", "IVT-10", "IVT-19", "IVT-20",
        "PKG-11", "VND-2", "VND-4", "VND-6", "VND-9", "FAC-1", "LCH-3", "LRL-3", "OMC-3",
        "CM0-2", "CM0-3", "CSR-1", "CSR-2", "CTI-1", "CTR-1", "CTR-21", "BPX-10", "BTX-7", "SAC-10", "SAC-13",
    ]

    @Test("Every field a version types as identifying is replaced, in every segment, but the kept ones; every other field is kept",
          arguments: [true, false])
    func everyIdentifyingField(keyed: Bool) throws {
        var checked = 0
        for version in Self.versions {
            for (id, grammar) in SegmentGrammarTable.table(for: version).sorted(by: { $0.key < $1.key })
            where !Parser.isSeparatorSegment(id) {
                // A marker in component 1 of every identifying field, a plain value in every field no rule
                // reaches (the hand-listed fields, NTE-3 and OBX-5 aside, which have rules of their own: OBX-5's
                // follows OBX-2, and a plain value there is a type the version does not define, #83).
                guard let last = grammar.fields.map(\.index).max() else { continue }
                let listed = Set((Anonymiser.coverage[id] ?? []).map(\.field)).union(id == "NTE" ? [3] : id == "OBX" ? [5] : [])
                var fields = Array(repeating: "", count: last + 1)
                for field in grammar.fields {
                    fields[field.index] = Self.identifyingTypes.contains(field.dataType) ? "MKR\(field.index)"
                        : listed.contains(field.index) ? "" : "KEEP\(field.index)"
                }
                fields[0] = id
                let out = try Self.anonymised(Self.header(version) + "\r" + fields.joined(separator: "|"), keyed: keyed)
                for field in grammar.fields where !fields[field.index].isEmpty {
                    let text = (out.segments[1].field(field.index)?.repetitions ?? [])
                        .map { (repetition: Repetition) in Anonymiser.text(repetition) }.joined(separator: "~")
                    let place = "\(version.rawValue) \(id)-\(field.index) \(field.dataType) keyed \(keyed): \(text)"
                    if fields[field.index].hasPrefix("KEEP") {
                        #expect(text == fields[field.index], "\(place)")
                    } else {
                        #expect(text.contains("MKR") == Self.keptFields.contains("\(id)-\(field.index)"), "\(place)")
                        checked += 1
                    }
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
        // A number is kept; a type the version does not define is redacted, as free text is (#83).
        for (type, value, expected) in [("NM", "140", "140"), ("ZZ", "MKRGONE", "[REDACTED]")] {
            let wire = Self.header(.v2_5_1) + "\rPID|1\rOBR|1|P1\rOBX|1|\(type)|C^Code^L||\(value)\r"
            #expect(try Self.anonymised(wire, keyed: keyed)["OBX-5"] == expected, "\(type) keyed \(keyed)")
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

    @Test("OBR-32 written as an XCN, or withdrawn on v2.9.1, is still replaced whole where it holds names", arguments: [true, false])
    func intervalProviderByShape(keyed: Bool) throws {
        let pad = String(repeating: "|", count: 30)
        for version in [Version.v2_5_1, .v2_9_1] {
            let asXCN = try Self.anonymised(Self.header(version) + "\rPID|1\rOBR|1|P1" + pad + "12345^SMITH^JOHN\r", keyed: keyed)
            let text = asXCN.wireText(at: try Path("OBR-32")) ?? ""
            #expect(!text.contains("SMITH") && !text.contains("JOHN") && !text.contains("12345"),
                    "\(version.rawValue) keyed \(keyed): \(text)")
        }
        let withdrawn = try Self.anonymised(Self.header(.v2_9_1) + "\rPID|1\rOBR|1|P1" + pad + "ID1&SMITH&JOHN^20240101^20240102\r",
                                            keyed: keyed)
        let name = withdrawn.wireText(at: try Path("OBR-32.1")) ?? ""
        #expect(!name.contains("SMITH") && !name.contains("JOHN") && !name.contains("ID1") && name.contains("&"), "keyed \(keyed): \(name)")
        #expect(withdrawn["OBR-32.2"] == "20240101" && withdrawn["OBR-32.3"] == "20240102")
    }

    @Test("OBX-5 typed PN, CN, AD, TN, FN or SAD, or OBX-2 written in lower case, is replaced", arguments: [true, false])
    func observationValueOlderTypes(keyed: Bool) throws {
        for (type, value) in [("PN", "MKRFAMILY^MKRGIVEN"), ("CN", "MKRID^MKRFAMILY^MKRGIVEN"), ("AD", "MKRSTREET^^SYDNEY"),
                              ("TN", "MKRPHONE"), ("FN", "MKRFAMILY"), ("SAD", "MKRSTREET"), ("xpn", "MKRFAMILY^MKRGIVEN")] {
            let wire = Self.header(.v2_5_1) + "\rPID|1\rOBR|1|P1\rOBX|1|\(type)|C^Code^L||\(value)\r"
            let text = try Self.anonymised(wire, keyed: keyed).wireText(at: try Path("OBX-5")) ?? ""
            #expect(!text.contains("MKR") && !text.isEmpty, "\(type) keyed \(keyed): \(text)")
        }
    }

    @Test("Free-text OBX-5 is redacted whatever the case or padding of its OBX-2", arguments: [true, false])
    func observationTextPadded(keyed: Bool) throws {
        for type in ["TX ", "tx", " ST", "ft"] {
            let wire = Self.header(.v2_5_1) + "\rPID|1\rOBR|1|P1\rOBX|1|\(type)|C^Code^L||MKRTEXT\r"
            let text = try Self.anonymised(wire, keyed: keyed).wireText(at: try Path("OBX-5")) ?? ""
            #expect(text == "[REDACTED]", "'\(type)' keyed \(keyed): \(text)")
        }
    }

    @Test("OBX-5 is redacted when OBX-2 reads as no type (absent, empty, the HL7 null or structured), or as text with a trailing separator", arguments: [true, false])
    func observationTypeUnreadable(keyed: Bool) throws {
        for type in ["", "\"\"", "TX^X", "^TX", "TX^", "ST&"] {
            let wire = Self.header(.v2_5_1) + "\rPID|1\rOBR|1|P1\rOBX|1|\(type)|C^Code^L||MKRTEXT\r"
            let text = try Self.anonymised(wire, keyed: keyed).wireText(at: try Path("OBX-5")) ?? ""
            #expect(text == "[REDACTED]", "'\(type)' keyed \(keyed): \(text)")
        }
        // A number is kept; an OBX-5 left empty stays empty (fail closed adds no value).
        let number = Self.header(.v2_5_1) + "\rPID|1\rOBR|1|P1\rOBX|1|NM|C^Code^L||42\r"
        #expect(try Self.anonymised(number, keyed: keyed).wireText(at: try Path("OBX-5")) == "42")
        let empty = Self.header(.v2_5_1) + "\rPID|1\rOBR|1|P1\rOBX|1|TX^X|C^Code^L||\r"
        #expect(try Self.anonymised(empty, keyed: keyed).wireText(at: try Path("OBX-5")) ?? "" == "")
    }

    @Test("Fields identifying on some versions and not others are replaced on every version", arguments: [true, false])
    func acrossVersions(keyed: Bool) throws {
        for (version, segment, field) in [(Version.v2_4, "CTD", 7), (.v2_4, "PRA", 6), (.v2_9_1, "RXA", 10), (.v2_9_1, "RXO", 14),
                                          (.v2_5_1, "FT1", 2), (.v2_6, "CER", 12)] {
            var fields = Array(repeating: "", count: field + 1)
            fields[0] = segment
            fields[field] = "MKR1^MKR2^MKR3"
            let out = try Self.anonymised(Self.header(version) + "\r" + fields.joined(separator: "|"), keyed: keyed)
            let text = out.wireText(at: try Path("\(segment)-\(field)")) ?? ""
            #expect(!text.contains("MKR1"), "\(version.rawValue) \(segment)-\(field) keyed \(keyed): \(text)")
        }
    }

    @Test("The HL7 null stays the null; a licence keeps its issuing state", arguments: [true, false])
    func nullAndLicence(keyed: Bool) throws {
        let out = try Self.anonymised(Self.header(.v2_5_1) + "\rPID|1||\"\"\rSTF|1" + String(repeating: "|", count: 21)
                                      + "MKRLICENCE^NSW^20301231\r", keyed: keyed)
        #expect(out.wireText(at: try Path("PID-3")) == "\"\"", "keyed \(keyed)")
        #expect(out["STF-22.2"] == "NSW" && out["STF-22.3"] == "20301231", "keyed \(keyed)")
        #expect(out["STF-22.1"]?.contains("MKR") == false, "keyed \(keyed)")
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
