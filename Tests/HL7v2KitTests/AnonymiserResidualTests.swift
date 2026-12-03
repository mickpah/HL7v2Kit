// AnonymiserResidualTests.swift
// #83: identifying values the anonymiser passed through. Synthetic markers, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit
@testable import HL7v2KitAnonymise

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

    // MARK: - Values without a stated type (P14-3, ruling D4)

    @Test("QPD-3 on, the query's own parameters, are redacted whole; QPD-1 and QPD-2 are kept",
          arguments: [Version.v2_4, .v2_5_1, .v2_9], [true, false])
    func queryParameters(version: Version, keyed: Bool) throws {
        let out = try Self.anonymised(version, ["QPD|Q22^Find Candidates^HL70471|TAG1|@PID.3.1^MKRID~@PID.5.1^MKRFAM|MKRMORE"],
                                      keyed: keyed)
        #expect(out["QPD-1.1"] == "Q22" && out["QPD-2"] == "TAG1", "\(version.rawValue)")
        #expect(out.wireText(at: try Path("QPD-3")) == "[REDACTED]~[REDACTED]" || out["QPD-3"] == "[REDACTED]", "\(version.rawValue)")
        #expect(!out.serialize().contains(Data("MKR".utf8)), "\(version.rawValue) keyed \(keyed)")
    }

    @Test("QIP (ERQ-3, SPR-4) and QSC (VTQ-5) values are redacted whole", arguments: [Version.v2_3, .v2_4, .v2_5_1], [true, false])
    func queryInputParameters(version: Version, keyed: Bool) throws {
        let out = try Self.anonymised(version, ["ERQ|Q1|QE^Event^L|@PID.3.1^MKRID", "SPR|Q2|I|SP^Proc^L|@PID.5.1^MKRFAM",
                                                "VTQ|Q3|I|VT^Query^L|SEL^Select^L|@PID.3.1&EQ&MKRID"], keyed: keyed)
        #expect(!out.serialize().contains(Data("MKR".utf8)), "\(version.rawValue) keyed \(keyed)")
        #expect(out["ERQ-1"] == "Q1" && out["SPR-1"] == "Q2" && out["VTQ-1"] == "Q3", "\(version.rawValue)")
    }

    @Test("An RDT column takes the rule of the item its RCD names, else of its type, and is kept otherwise",
          arguments: [Version.v2_4, .v2_5_1, .v2_9], [true, false])
    func tabularColumns(version: Version, keyed: Bool) throws {
        let rdf = "RDF|5|@PID.3^CX^20~@PID.5.1^ST^20~@PID.7^TS^8~@OBX.3^CE^20~^XPN^40"
        let out = try Self.anonymised(version, [rdf, "RDT|MKRID^^^H^MR|MKRFAM|19800101|C^Code^L|MKRF^MKRG"], keyed: keyed)
        let place = "\(version.rawValue) keyed \(keyed)"
        #expect(!(out.wireText(at: try Path("RDT-1")) ?? "MKR").contains("MKR"), "\(place) identifier")
        #expect(out["RDT-2"] == "[REDACTED]", "\(place) a component of a covered field")
        #expect(out["RDT-3"] != "19800101", "\(place) date of birth moved")
        #expect(out["RDT-4.1"] == "C", "\(place) an uncovered field kept")
        #expect(!(out.wireText(at: try Path("RDT-5")) ?? "MKR").contains("MKR"), "\(place) by type")
        #expect(out.wireText(at: try Path("RDF-2")) == "@PID.3^CX^20~@PID.5.1^ST^20~@PID.7^TS^8~@OBX.3^CE^20~^XPN^40", "\(place)")
    }

    @Test("MFE-4 and MFA-5 take the rule of the type MFE-5 and MFA-6 name; a coded key in a staff file is a staff key",
          arguments: [Version.v2_5_1, .v2_9], [true, false])
    func masterFileKeys(version: Version, keyed: Bool) throws {
        let place = "\(version.rawValue) keyed \(keyed)"
        let typed = try Self.anonymised(version, ["MFI|LOC^Location^HL70175||UPD", "MFE|MAD|1||MKRID^^^H^MR~LOCKEY^Ward^L|CX~CWE",
                                                  "MFA|MAD|1||S|MKRID^^^H^MR|CX"], keyed: keyed)
        #expect(!(typed.wireText(at: try Path("MFE-4[1]")) ?? "MKR").contains("MKR"), "\(place)")
        #expect(typed.wireText(at: try Path("MFE-4[2]")) == "LOCKEY^Ward^L", "\(place) a location key kept")
        #expect(!(typed.wireText(at: try Path("MFA-5")) ?? "MKR").contains("MKR"), "\(place)")
        let staff = try Self.anonymised(version, ["MFI|STF^Staff^HL70175||UPD", "MFE|MAD|1||MKRKEY^MKRNAME^L|CWE"], keyed: keyed)
        #expect(!staff.serialize().contains(Data("MKR".utf8)), "\(place) a staff key")
    }

    @Test("STF-1 and PRA-1, staff keys held as codes, are replaced as identifiers, their text emptied",
          arguments: [Version.v2_4, .v2_5_1, .v2_9])
    func staffKeys(version: Version) throws {
        let out = try Self.anonymised(version, ["STF|4455667^MKRFAM, MKRGIV^L|4455667^^^H^EI|MKRFAM^MKRGIV",
                                                "PRA|4455667^MKRFAM^L"], keyed: true)
        #expect(!out.serialize().contains(Data("MKR".utf8)), "\(version.rawValue)")
        #expect(out["STF-1.1"] != "4455667" && out["STF-1.3"] == "L", "\(version.rawValue)")
        #expect(out["STF-1.1"] == out["STF-2.1"] && out["PRA-1.1"] == out["STF-2.1"], "\(version.rawValue) linkage")
    }

    // MARK: - Segments the message's version does not define (P14-4, ruling D6)

    @Test("A segment the version withdrew is read by the nearest version that defines it: QRD-8 replaced as an XCN",
          arguments: [Version.v2_7_1, .v2_9_1], [true, false])
    func withdrawnSegment(version: Version, keyed: Bool) throws {
        let out = try Self.anonymised(version, ["QRD|20260101|R|I|Q1|||10^RD|MKRID^MKRFAM^MKRGIV|DEM"], keyed: keyed)
        #expect(!out.serialize().contains(Data("MKR".utf8)), "\(version.rawValue) keyed \(keyed)")
        #expect(out["QRD-4"] == "Q1" && out["QRD-9.1"] == "DEM", "\(version.rawValue) keyed \(keyed)")
    }

    @Test("A later segment in an earlier version's message is read by the earliest version that defines it", arguments: [true, false])
    func laterSegment(keyed: Bool) throws {
        // ABS (abstract) is not on v2.3; ABS-1, the discharge care provider, is an XCN where it is defined.
        let out = try Self.anonymised(.v2_3, ["ABS|MKRID^MKRFAM^MKRGIV|TRANSFER^Transfer^L"], keyed: keyed)
        #expect(!out.serialize().contains(Data("MKR".utf8)), "keyed \(keyed)")
        #expect(out["ABS-2.1"] == "TRANSFER", "keyed \(keyed)")
    }

    @Test("A segment no version defines (other than Z) has every field but the first redacted", arguments: [true, false])
    func undefinedSegment(keyed: Bool) throws {
        let out = try Self.anonymised(.v2_5_1, ["XYQ|1|MKRSECRET|MKRMORE~MKRAGAIN"], keyed: keyed)
        #expect(out["XYQ-1"] == "1", "keyed \(keyed)")
        #expect(!out.serialize().contains(Data("MKR".utf8)), "keyed \(keyed)")
    }

    // MARK: - Z-segments (P14-5, ruling D5)

    static let zpd = ZSegmentGrammar(SegmentGrammar(segmentID: "ZPD", version: "2.5.1", fields: [
        FieldGrammar(index: 1, name: "Set ID", dataType: "SI", optionality: .optional, repeatability: .single),
        FieldGrammar(index: 2, name: "Patient Name", dataType: "XPN", optionality: .optional, repeatability: .multiple),
        FieldGrammar(index: 3, name: "Status Code", dataType: "ST", optionality: .optional, repeatability: .single),
        FieldGrammar(index: 4, name: "Home Address", dataType: "XAD", optionality: .optional, repeatability: .multiple),
    ]))

    static let zpdWire = "ZPD|1|MKRFAM^MKRGIV|ACTIVE|MKRSTREET^^MKRCITY^NSW^2000"

    @Test("A Z-segment with no grammar has every field but the first redacted, keyed and under the tool", arguments: [true, false])
    func zSegmentWithoutGrammar(keyed: Bool) throws {
        let out = try Self.anonymised(.v2_4, ["PID|1||MKRID^^^H^MR||MKRFAM", Self.zpdWire], keyed: keyed)
        #expect(out["ZPD-1"] == "1" && out["ZPD-3"] == "[REDACTED]", "keyed \(keyed)")
        #expect(!out.serialize().contains(Data("MKR".utf8)), "keyed \(keyed)")
    }

    @Test("With the caller's grammar a Z-segment's fields take their types' rules, and the others are kept")
    func zSegmentWithGrammar() throws {
        let message = try Parser().parse("MSH|^~\\&|SND|FAC|RCV|FAC|20261203120000||ADT^A01|P14|P|2.4\r" + Self.zpdWire + "\r")
        let out = Anonymiser(key: 7, zSegmentGrammars: [Self.zpd]).anonymise(message)
        #expect(!out.serialize().contains(Data("MKR".utf8)))
        #expect(out["ZPD-1"] == "1" && out["ZPD-3"] == "ACTIVE")
        // Scoped to another sender, the grammar does not apply, and the segment is redacted.
        let scoped = ZSegmentGrammar(Self.zpd.grammar, sendingApplications: ["OTHER"])
        let other = Anonymiser(key: 7, zSegmentGrammars: [scoped]).anonymise(message)
        #expect(other["ZPD-3"] == "[REDACTED]" && other["ZPD-1"] == "1")
    }

    // MARK: - The tool's rule (P14-6, ruling D7)

    @Test("Under the tool an identifier maps alike at every repetition, and two identifiers of one form do not collide",
          arguments: [Version.v2_4, .v2_5_1, .v2_9])
    func toolIdentifiers(version: Version) throws {
        let out = try Self.anonymised(version, ["PID|1||1111111^^^H^MR~2222222^^^H^MR||MKRFAM", "MRG|2222222^^^H^MR~1111111^^^H^MR"],
                                      keyed: false)
        let pid = (out.wireText(at: try Path("PID-3")) ?? "").split(separator: "~").map { $0.split(separator: "^").first ?? "" }
        let mrg = (out.wireText(at: try Path("MRG-1")) ?? "").split(separator: "~").map { $0.split(separator: "^").first ?? "" }
        #expect(pid.count == 2 && mrg.count == 2, "\(version.rawValue)")
        #expect(mrg[0] == pid[1] && mrg[1] == pid[0], "\(version.rawValue): linkage across repetitions")
        #expect(pid[0] != pid[1], "\(version.rawValue): two identifiers stay two")
        #expect(!pid.contains("1111111") && !pid.contains("2222222"), "\(version.rawValue)")
    }

    @Test("Under the tool a name and an address map alike wherever they stand")
    func toolNamesAndAddresses() throws {
        let out = try Self.anonymised(.v2_5_1, ["PID|1||1^^^H^MR||MKRFAM^MKRGIV||||||MKRSTREET^^MKRCITY^NSW^2000",
                                                "NK1|1|MKROTHER^MKRX~MKRFAM^MKRGIV|SPO^Spouse^HL70063|MKRSTREET^^MKRCITY^NSW^2000"],
                                      keyed: false)
        #expect(try out["PID-5.1"] == out.wireText(at: Path("NK1-2[2].1")) && out["PID-5.2"] == out.wireText(at: Path("NK1-2[2].2")))
        #expect(out["PID-11.1"] == out["NK1-4.1"])
        #expect(!out.serialize().contains(Data("MKR".utf8)))
    }

    @Test("Under the tool every date of a file still moves by one shift")
    func toolDateShift() throws {
        let out = try Self.anonymised(.v2_5_1, [Self.fields("PID", [1: "1", 3: "1^^^H^MR", 5: "MKRFAM", 7: "19800115", 29: "20200115"])],
                                      keyed: false)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        func shift(_ path: String, _ original: String) throws -> Double {
            let moved = try #require(out[path].flatMap { formatter.date(from: String($0.prefix(8))) })
            return moved.timeIntervalSince(try #require(formatter.date(from: original)))
        }
        let birth = try shift("PID-7", "19800115"), death = try shift("PID-29", "20200115")
        #expect(birth != 0 && birth == death)
    }

    // MARK: - Review fixes (P14-8)

    @Test("The tool's salt is a hash of the whole input, not of MSH-10 the output keeps")
    func toolSaltFromInput() throws {
        let a = Data("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|CTRL1|P|2.5.1\rEVN|A01|20260101\rPID|1||4000042^^^H^MR\r".utf8)
        let b = Data("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|CTRL1|P|2.5.1\rEVN|A01|20260102\rPID|1||4000042^^^H^MR\r".utf8)
        #expect(deriveSalt(from: a) != deriveSalt(from: b))
        #expect(deriveSalt(from: a) == deriveSalt(from: a) && deriveSalt(from: a) >= 0)
        let out = { (data: Data) throws -> String? in scrub(try Parser().parse(data), salt: deriveSalt(from: data))["PID-3.1"] }
        #expect(try out(a) != out(b))
    }

    @Test("A staff key's second alternate identifier and text are emptied (CWE.10, CWE.11)", arguments: [Version.v2_7_1, .v2_9])
    func staffKeySecondAlternate(version: Version) throws {
        let out = try Self.anonymised(version, ["STF|SID1^MKRNAME^L^^^^^^^MKRALT2^MKRNAME2"], keyed: true)
        #expect(!out.serialize().contains(Data("MKR".utf8)), "\(version.rawValue)")
        #expect(out["STF-1.3"] == "L", "\(version.rawValue)")
    }

    @Test("Field 1 is kept only when it reads as a set ID; fields past a grammar's last are redacted", arguments: [true, false])
    func fieldOneAndOverflow(keyed: Bool) throws {
        let out = try Self.anonymised(.v2_5_1, ["ZPN|MKRFAM^MKRGIV|X", "XYQ|MKRFAM|X", "ZPD|1|MKRX"], keyed: keyed)
        #expect(!out.serialize().contains(Data("MKR".utf8)), "keyed \(keyed)")
        #expect(out["ZPD-1"] == "1", "keyed \(keyed)")
        let message = try Parser().parse("MSH|^~\\&|SND|FAC|RCV|FAC|20261203120000||ADT^A01|P14|P|2.4\r"
                                         + Self.zpdWire + "|MKREXTRA|MKRMORE\r")
        let typed = Anonymiser(key: 7, zSegmentGrammars: [Self.zpd]).anonymise(message)
        #expect(!typed.serialize().contains(Data("MKR".utf8)))
        #expect(typed["ZPD-3"] == "ACTIVE")
    }

    @Test("An RDT column is read in any spelling of RCD.1; a text, untyped or unknown column is redacted",
          arguments: [Version.v2_5_1, .v2_9], [true, false])
    func tabularColumnsFailClosed(version: Version, keyed: Bool) throws {
        let rdf = "RDF|6|@pid.19^ST^20~PID-5^ST^30~PATIENT_NAME^ST^30~^NM^5~^^10~^XYZ^10"
        let out = try Self.anonymised(version, [rdf, "RDT|MKRSSN|MKRFAM^MKRGIV|MKRNAME|42|MKRUNTYPED|MKRUNKNOWN"], keyed: keyed)
        #expect(!out.serialize().contains(Data("MKR".utf8)), "\(version.rawValue) keyed \(keyed)")
        #expect(out["RDT-4"] == "42", "\(version.rawValue) a typed non-identifying column kept")
    }

    @Test("OBX-5 under OBX-2 CM, which has no structure, is redacted", arguments: [Version.v2_3, .v2_5_1, .v2_9])
    func observationValueCM(version: Version) throws {
        let out = try Self.anonymised(version, ["OBX|1|CM|C^Code^L||MKRFAM^MKRGIV"], keyed: true)
        #expect(out["OBX-5"] == "[REDACTED]", "\(version.rawValue)")
    }

    @Test("A deliver-to address written spelt out where one AD is expected is replaced whole", arguments: [true, false])
    func deliveryAddressOtherLayout(keyed: Bool) throws {
        let out = try Self.anonymised(.v2_5_1, [Self.fields("RXE", [1: "1", 8: "^^^^^^^^MKRSTREET^^MKRCITY^NSW^2999"])], keyed: keyed)
        #expect(!out.serialize().contains(Data("MKR".utf8)), "keyed \(keyed)")
    }

    @Test("A staff file is named in any case, and its key is replaced whatever type MFE-5 names", arguments: [true, false])
    func staffFileAnyCase(keyed: Bool) throws {
        let out = try Self.anonymised(.v2_5_1, ["MFI|stf^Staff^HL70175||UPD", "MFE|MAD|1||MKRKEY|ST"], keyed: keyed)
        #expect(!out.serialize().contains(Data("MKR".utf8)), "keyed \(keyed)")
    }

    @Test("An empty address in a location is left empty, under the tool too", arguments: [true, false])
    func emptyLocationAddress(keyed: Bool) throws {
        let out = try Self.anonymised(.v2_5_1, [Self.fields("RXE", [1: "1", 8: "WARD1^^^^^^^^"]),
                                                Self.fields("RXA", [1: "1", 11: "CLINIC^^^^^^^^^^^^^^^"])], keyed: keyed)
        #expect(out.wireText(at: try Path("RXE-8"))?.hasPrefix("WARD1") == true, "keyed \(keyed)")
        #expect((out.wireText(at: try Path("RXE-8")) ?? "").filter { $0 != "^" } == "WARD1", "keyed \(keyed)")
        #expect((out.wireText(at: try Path("RXA-11")) ?? "").filter { $0 != "^" } == "CLINIC", "keyed \(keyed)")
    }

    @Test("QRF-1 and QRF-5, the free-text query filters, are redacted", arguments: [Version.v2_3, .v2_5_1, .v2_9], [true, false])
    func queryFilters(version: Version, keyed: Bool) throws {
        let out = try Self.anonymised(version, ["QRF|MKRWHERE|20260101|20260102||MKROTHER"], keyed: keyed)
        #expect(!out.serialize().contains(Data("MKR".utf8)), "\(version.rawValue) keyed \(keyed)")
        #expect(out["QRF-2"] == "20260101", "\(version.rawValue)")
    }

    @Test("Field 1 is a set ID only as up to four ASCII digits: an all-digit identifier, date or phone there is redacted",
          arguments: [true, false])
    func setIDShape(keyed: Bool) throws {
        let out = try Self.anonymised(.v2_5_1, ["ZPN|8003608166690503|X", "ZDB|19800101|X", "QQQ|0412345678|X",
                                                "ZNU|\u{00BD}\u{216B}|X", "ZPD|12|Y"], keyed: keyed)
        for (path, original) in [("ZPN-1", "8003608166690503"), ("ZDB-1", "19800101"), ("QQQ-1", "0412345678"),
                                 ("ZNU-1", "\u{00BD}\u{216B}")] {
            #expect(out[path] == "[REDACTED]", "\(path) \(original) keyed \(keyed)")
        }
        #expect(out["ZPD-1"] == "12", "keyed \(keyed)")
    }

    @Test("A field the caller's Z grammar does not list is redacted, in a gap or an empty grammar")
    func zGrammarGaps() throws {
        let sparse = ZSegmentGrammar(SegmentGrammar(segmentID: "ZPS", version: "2.5.1", fields: [
            FieldGrammar(index: 1, name: "Set ID", dataType: "SI", optionality: .optional, repeatability: .single),
            FieldGrammar(index: 4, name: "Status", dataType: "ST", optionality: .optional, repeatability: .single),
        ]))
        let empty = ZSegmentGrammar(SegmentGrammar(segmentID: "ZPE", version: "2.5.1", fields: []))
        let message = try Parser().parse("MSH|^~\\&|SND|FAC|RCV|FAC|20261203120000||ADT^A01|P14|P|2.4\r"
                                         + "ZPS|1|MKRA|MKRB|ACTIVE\rZPE|MKRC|MKRD\r")
        let out = Anonymiser(key: 7, zSegmentGrammars: [sparse, empty]).anonymise(message)
        #expect(!out.serialize().contains(Data("MKR".utf8)))
        #expect(out["ZPS-1"] == "1" && out["ZPS-4"] == "ACTIVE")
    }
}
