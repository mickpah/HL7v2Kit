// Anonymiser+Coverage.swift
// Which fields the anonymiser covers (#67): the rule each identifying data type takes wherever the
// message's version types a field with it, and the hand-kept rows for what a type cannot tell.

extension Anonymiser {
    /// How a covered field is replaced.
    enum Rule: Sendable {
        /// CX, or an identifier held as text (PID-19, IN2-2): the ID (component 1) replaced.
        case identifier
        /// XPN: family and given names replaced, the middle name emptied.
        case name
        /// TS or DTM: moved by one to four whole weeks, or whole months when given to the month; a
        /// year is kept. A repetition moves only in the shape its type defines: component 1 a DTM,
        /// and on a TS a TS.2 that is empty or one of its codes, which is kept. Any other repetition,
        /// a value that is no DTM included, becomes `[REDACTED]` whole.
        case date
        /// DR: both ends moved as by `date`, by one shift at the coarser end's precision, so the range
        /// keeps its order; beside a year end, a finer end is cut to its year. A repetition whose ends
        /// are not both a DTM, `""` or empty, or that holds more than two components, becomes `[REDACTED]`.
        case dateRange
        /// EI: the entity identifier (component 1) replaced; components 2 to 4, its assigning
        /// authority (CH02A 2A.2.25), kept. No CX, so the caller's identifier closure is not asked.
        /// PRT-24 and PRD-7, a PLN, take it too: the ID number replaced, its type, qualifier and expiry date
        /// kept; and IN1-14, an AUI: the authorisation number replaced, its date and source kept. On a version
        /// that types the field EIP (ORC-4 on v2.8.2), `entityIdentifierPair`.
        case entityIdentifier
        /// EIP: the placer's and the filler's EI (components 1 and 2), each held as subcomponents, each with its
        /// entity identifier (subcomponent 1) replaced as `entityIdentifier` replaces it, so a parent or
        /// specimen reference still names what the same order number or specimen ID becomes.
        case entityIdentifierPair
        /// HD: as MSH-3 to MSH-6 are, but only when populated. Chosen by the value, so a facility
        /// equal to the sending facility is written as it is.
        case facility
        /// XAD.
        case address
        /// A location's address held as an AD in component 9, its parts as subcomponents (LA1, the CM RXO-8 and
        /// RXE-8 take on v2.3 to v2.4): replaced as an XAD's parts are; the point of care, room, bed, facility and
        /// building kept (#83).
        case addressInComponent
        /// A staff or practitioner key held as a code (STF-1, PRA-1, and a coded MFE-4 or MFA-5 in a staff or
        /// practitioner file): its identifier replaced as an identifier's is, so it maps as the same ID in STF-2 does
        /// unless the caller's `replacingIdentifier` replaces STF-2; its text, alternate and second alternate identifier
        /// and text, and original text emptied; its coding system kept (#83).
        case codedKey
        /// A location's address spelt out in components 9 to 16 (LA2, the CM RXA-11, RXD-13 and v2.3's RXE-8 take):
        /// street, other designation, city, state and postcode replaced, country and address type kept (#83).
        case addressInComponents
        /// XTN.
        case phone
        /// XCN: ID, family and given names. Where the provider is held in component 1's subcomponents and
        /// components 2 and 3 are dates (an NDL, or the v2.3 and v2.4 CM whose component 1 is a CN:
        /// OBR-32 to OBR-35), it is replaced there and the dates and point of care are kept (#67).
        case provider
        /// Free text that identifies (a birth place, a device's lot or serial number, its brand, model,
        /// catalogue or software version, a certification code, a county, a military unit), a coded value
        /// about the person (GSP-5), a participating organisation (XON) or location (PL), or an employer or
        /// place of worship (XON), which no other rule covers: replaced by `[REDACTED]`.
        case redact
    }

    /// The covered fields of each segment, besides MSH-3 to MSH-6, OBX-5 and NTE-3. Each field takes the
    /// rule its type takes elsewhere. XON and PL are kept outside PRT, ROL and DEV, but for an employer or
    /// place of worship (NK1-13, PD1-14, IN1-11, GT1-51, IN2-70), which ties the organisation to a person.
    static let coverage: [String: [(field: Int, rule: Rule)]] = [
        // Network addresses (2.9.1 CH02 2.13.9.24 and 25, pp 75 to 76), as the facilities.
        "MSH": [(24, .facility), (25, .facility)],
        // PID-12, the county of PID-11's address (CH03 3.4.2.12 p 122); PID-34, a facility (p 128).
        "PID": [(2, .identifier), (3, .identifier), (4, .identifier), (5, .name), (6, .name),
                (7, .date), (9, .name), (11, .address), (12, .redact), (13, .phone), (14, .phone),
                (18, .identifier), (19, .identifier), (20, .identifier), (21, .identifier),
                (23, .redact), (29, .date), (34, .facility), (40, .phone)],
        "PD1": [(4, .provider), (10, .identifier), (14, .redact)],
        "NK1": [(2, .name), (4, .address), (5, .phone), (6, .phone), (12, .identifier), (13, .redact), (16, .date),
                (26, .name), (30, .name), (31, .phone), (32, .address), (33, .identifier),
                (37, .identifier), (38, .redact), (40, .phone), (41, .phone)],
        "PV1": [(5, .identifier), (7, .provider), (8, .provider), (9, .provider), (17, .provider),
                (19, .identifier), (50, .identifier), (52, .provider), (54, .identifier)],
        "PV2": [(13, .provider)],
        // 2.9.1 CH03 3.4.10, pp 193 to 196: the prior identifiers and name, as PID-3, PV1-19 and PID-5.
        "MRG": [(1, .identifier), (2, .identifier), (3, .identifier), (4, .identifier), (5, .identifier),
                (6, .identifier), (7, .name)],
        // IN1-28, an admission's certification code held as text (CH06 6.5.6.28 p 91).
        "IN1": [(3, .identifier), (5, .address), (6, .name), (7, .phone), (10, .identifier), (11, .redact),
                (14, .entityIdentifier), (16, .name), (18, .date), (19, .address), (28, .redact), (30, .provider),
                (36, .identifier), (44, .address), (49, .identifier), (52, .redact), (54, .identifier),
                (56, .identifier)],
        // 2.9.1 CH06 6.5.7, pp 100 to 120: the identifiers, held as CX or text (the social security, Medicare,
        // Medicaid and military numbers), names, phones, the employer, and the military unit and station.
        "IN2": [(1, .identifier), (2, .identifier), (3, .provider), (6, .identifier), (7, .name), (8, .identifier),
                (9, .name), (10, .identifier), (12, .redact), (13, .redact), (22, .name), (25, .identifier),
                (26, .identifier), (40, .name), (49, .name), (50, .phone), (52, .name), (53, .phone), (58, .phone),
                (61, .identifier), (63, .phone), (64, .phone), (70, .redact)],
        "GT1": [(2, .identifier), (3, .name), (4, .name), (5, .address), (6, .phone), (7, .phone),
                (8, .date), (12, .identifier), (16, .name), (17, .address), (18, .phone),
                (19, .identifier), (24, .date), (29, .identifier), (42, .name), (45, .name),
                (46, .phone), (51, .redact), (56, .redact)],
        // The providers of EVN, DG1, PR1, PV2, TXA and RF1, and PRD's provider. RF1-21 and RF1-23 name and reach
        // the person contacted (2.9.1 CH11 11.8.1.21 p 59); TXA-14 and TXA-15 are ORC-2 and ORC-3 (CH09 9.7.3.14
        // p 38). Their other fields pass through.
        "EVN": [(5, .provider)],
        "DG1": [(16, .provider)],
        "PR1": [(8, .provider), (11, .provider), (12, .provider)],
        "TXA": [(5, .provider), (9, .provider), (10, .provider), (11, .provider), (14, .entityIdentifier),
                (15, .entityIdentifier), (22, .provider), (23, .provider)],
        "RF1": [(20, .provider), (21, .redact), (23, .phone)],
        "PRD": [(2, .name), (3, .address), (5, .phone), (7, .entityIdentifier), (11, .address), (13, .phone)],
        // The order numbers (2.9.1 CH04 4.5.1, pp 59 to 69) and their parents, as PRT-10 is.
        "ORC": [(2, .entityIdentifier), (3, .entityIdentifier), (4, .entityIdentifier), (8, .entityIdentifierPair),
                (10, .provider), (11, .provider), (12, .provider), (14, .phone), (19, .provider), (22, .address),
                (23, .phone), (24, .address), (33, .identifier), (38, .entityIdentifier)],
        "OBR": [(2, .entityIdentifier), (3, .entityIdentifier), (10, .provider), (16, .provider), (17, .phone),
                (28, .provider), (29, .entityIdentifierPair), (32, .provider), (33, .provider), (34, .provider),
                (35, .provider), (51, .entityIdentifier), (52, .entityIdentifier), (53, .identifier),
                (54, .entityIdentifierPair)],
        // OBX-33 names the specimen as SPM-2 does (2.9.1 CH07 7.4.2.33 p 78).
        "OBX": [(16, .provider), (18, .entityIdentifier), (21, .entityIdentifier), (24, .address), (25, .provider),
                (33, .entityIdentifierPair)],
        "SPM": [(2, .entityIdentifierPair), (3, .entityIdentifierPair), (30, .identifier), (31, .identifier),
                (32, .entityIdentifier)],
        "NTE": [(5, .provider)],
        // An event date is kept, as MSH-7, ORC-9 and OBR-7 are: the tool moves every date of a file by one
        // shift, so a moved event date beside the same instant in clear would give away every date of birth.
        // 2.9.1 CH03 3.4.19 to 3.4.21: all but the set ID, action code, GSR-8 (acquisition date) and GSC-6
        // and GSC-7 (ERL pointers). A validity range moves: it may start at the date of birth.
        "GSP": [(3, .entityIdentifier), (4, .redact), (5, .redact), (6, .dateRange), (7, .redact)],
        "GSR": [(3, .entityIdentifier), (4, .redact), (5, .redact), (6, .redact), (7, .redact),
                (9, .dateRange), (10, .redact)],
        "GSC": [(3, .entityIdentifier), (4, .redact), (5, .dateRange), (8, .redact)],
        // 2.9.1 CH07 7.4.4, pp 89 to 99: all but the action code, the coded fields (PRT-3, 4, 6, 7, 13, 22
        // and 23) and the event dates (PRT-11, 12, 17 and 18; the device dates must match the UDI, p 95).
        // PRT-22 is a device type: a UDI with a serial number goes in PRT-10 (7.4.4.10, p 95). Kept, its UDI
        // can still hold the lot number PRT-19 must match (p 95).
        "PRT": [(1, .entityIdentifier), (5, .provider), (8, .redact), (9, .redact), (10, .entityIdentifier),
                (14, .address), (15, .phone), (16, .entityIdentifier), (19, .redact), (20, .redact),
                (21, .entityIdentifier), (24, .entityIdentifier)],
        // 2.8.2 CH15 15.4.7, pp 31 to 36 (2.9.1 p 38 prints the same fields): all but the action code, the
        // coded fields (ROL-3 and ROL-7 to ROL-10) and the event dates (ROL-5 and ROL-6).
        "ROL": [(1, .entityIdentifier), (4, .provider), (11, .address), (12, .phone), (13, .redact), (14, .redact)],
        // 2.9.1 CH17 17.7.1, pp 66 to 70: all but the action code, the coded fields (DEV-3, 4, 14 and 17) and
        // the device dates (DEV-12 and 13), as in PRT. DEV-2 must equal PRT-10 (p 67), and the same value
        // maps alike, so the two still match. DEV-3, kept as PRT-22 is, can hold a UDI's lot number.
        "DEV": [(2, .entityIdentifier), (5, .redact), (6, .redact), (7, .redact), (8, .redact),
                (9, .entityIdentifier), (10, .redact), (11, .redact), (15, .entityIdentifier), (16, .redact)],
        // #67: fields a type rule reaches on some versions only, covered on every version: CTD-7 and PRA-6 are
        // a CM laid out as a PLN on v2.3 to v2.4; RXA-10 and RXO-14 are withdrawn on v2.9 and v2.9.1; FT1-2 is
        // text until v2.9 makes it a CX; CER-12 is an ID on v2.5.1 and v2.6.
        "CTD": [(7, .entityIdentifier)], "PRA": [(1, .codedKey), (6, .entityIdentifier)], "FT1": [(2, .identifier)],
        "CER": [(12, .entityIdentifier)],
        // #83 (owner, 3 Dec): a delivery, dispensing or administration address, which can be the patient's home, on
        // every version, withdrawn ones included: RXO-8 and RXE-8 (deliver-to, LA1), RXD-13 (dispense-to) and RXA-11
        // (administered-at, LA2); and RXG-28, the dispense-to pharmacy's address, an XAD withdrawn on v2.9 and v2.9.1.
        "RXO": [(8, .addressInComponent), (14, .provider)], "RXE": [(8, .addressInComponent)],
        "RXD": [(13, .addressInComponents)], "RXA": [(10, .provider), (11, .addressInComponents)],
        "RXG": [(28, .address)],
        // #83 (owner, 3 Dec): the staff key, held as a code, which can carry the staff member's name as its text.
        "STF": [(1, .codedKey)],
        // #83 (owner, 3 Dec, after the review): the older query's free-text filters, which can name the patient.
        "QRF": [(1, .redact), (5, .redact)],
    ]

    /// The rule each identifying data type takes wherever the message's version types a field with it, in
    /// every segment the version defines (#67). Organisations and locations (XON, PL, HD), free text (ST, TX,
    /// FT), dates and codes take none: they are covered only where `coverage` lists them.
    /// PN, CN, AD, TN, FN and SAD type no field, but OBX-2 can name them for OBX-5: a name, a provider, an
    /// address, a phone, and a family name or street address, which become `[REDACTED]` whole. A DLN's
    /// licence number is replaced as an EI's identifier, its issuing state and expiry kept.
    static let typeRules: [String: Rule] = [
        "CX": .identifier, "CK": .identifier,
        "XPN": .name, "PN": .name, "XAD": .address, "AD": .address, "XTN": .phone, "TN": .phone,
        "XCN": .provider, "PPN": .provider, "CNN": .provider, "CN": .provider, "NDL": .provider,
        "EI": .entityIdentifier, "PLN": .entityIdentifier, "AUI": .entityIdentifier, "DLN": .entityIdentifier,
        "EIP": .entityIdentifierPair, "FN": .redact, "SAD": .redact,
        // A query's input parameters (ERQ-3, SPR-4) and selection criteria (VTQ-5), v2.3 to v2.5.1: each names an item
        // and a value of any type, so it is redacted whole (#83).
        "QIP": .redact, "QSC": .redact,
    ]

    /// Fields of an identifying type that stay as read, each with its reason: they identify something
    /// other than a person or a person's records (#67).
    static let kept: [String: [Int: String]] = [
        "MSH": [21: "a published message profile"],
        "EQU": [1: "an equipment instance"],
        "TCC": [2: "an equipment's test application"],
        "IPC": [7: "an imaging station's name"],
        "SCP": [4: "a sterilisation device"],
        "SDD": [1: "a sterilisation lot", 2: "a sterilisation device"],
        "SLT": [1: "a sterilisation device", 3: "a lot", 4: "an item"],
        "ITM": [1: "an inventory item", 7: "a manufacturer", 25: "an item set", 32: "a safety data sheet"],
        "IVT": [2: "an inventory location", 4: "a source location", 7: "a bin location", 10: "an asset account",
                19: "a substitute item", 20: "a latex-free substitute item"],
        "PKG": [11: "a vendor catalogue number"],
        "VND": [2: "a vendor", 4: "a vendor catalogue number", 6: "a corporation", 9: "a contract"],
        "FAC": [1: "a facility, an organisation"],
        "LCH": [3: "a location master file's key"], "LRL": [3: "a location master file's key"],
        "OMC": [3: "a master file's key"],
        "CM0": [2: "a sponsor's study", 3: "an alternate study ID"],
        "CSR": [1: "a sponsor's study", 2: "an alternate study ID"],
        "CTI": [1: "a sponsor's study"],
        "CTR": [1: "a contract", 21: "an associated contract"],
        "BPX": [10: "a commercial product's lot"], "BTX": [7: "a commercial product's lot"],
        "SAC": [10: "a carrier", 13: "a tray"],
    ]

    /// The grammar segment `id` is read by and the version it is from: the message's own, or, for a segment that version
    /// does not define (QRD and QRF, withdrawn on v2.7.1 on; a later segment in an earlier version's message), the nearest
    /// modelled version that defines it, the latest earlier one first. Nil when no version defines it (#83; owner, 3 Dec).
    static func segmentGrammar(_ id: String, version: Version, own: [String: SegmentGrammar])
        -> (grammar: SegmentGrammar, version: Version)? {
        if let grammar = own[id] { return (grammar, version) }
        let modelled = Version.allCases.filter { $0.grammarVersion == $0 }
        guard let at = modelled.firstIndex(of: version.grammarVersion) else { return nil }
        for candidate in modelled[..<at].reversed() + modelled[(at + 1)...] {
            if let grammar = SegmentGrammarTable.table(for: candidate)[id] { return (grammar, candidate) }
        }
        return nil
    }

    /// The rule an RDT column takes from its column description (RCD, 2.A.59): the rule of the field RCD.1 names
    /// (`@PID.5`, read in any case, with or without `@`, and `PID-5` too), or `[REDACTED]` for a part of one
    /// (`@PID.5.1`); else the rule of the type RCD.2 names; `[REDACTED]` for a column typed as text (ST, TX, FT) or CM,
    /// untyped, or typed as `valueTypes` does not define, as free-text OBX-5 is; nil to keep it (#83; owner, 3 Dec).
    static func columnRule(_ rcd: Repetition, grammar: [String: SegmentGrammar], valueTypes: HL7Table?) -> Rule? {
        let name = (value(rcd, 0) ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        let parts = (name.hasPrefix("@") ? name.dropFirst() : Substring(name))
            .split(whereSeparator: { $0 == "." || $0 == "-" }).map(String.init)
        if parts.count >= 2, parts[0].count == 3, let field = Int(parts[1]),
           let rule = namedRule(parts[0], field, grammar: grammar[parts[0]]) {
            return parts.count > 2 ? .redact : rule
        }
        let type = (value(rcd, 1) ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        if let rule = typeRules[type] { return rule }
        guard !type.isEmpty, !["ST", "TX", "FT", "CM"].contains(type), valueTypes?.codes.contains(type) != false else {
            return .redact
        }
        return nil
    }

    /// The rule field `field` of segment `segmentID` takes, MSH-3 to MSH-6, NTE-3 and OBX-5 included; nil when kept.
    static func namedRule(_ segmentID: String, _ field: Int, grammar: SegmentGrammar?) -> Rule? {
        switch (segmentID, field) {
        case ("MSH", 3...6): return .facility
        case ("NTE", 3), ("OBX", 5): return .redact
        default: return rules(for: segmentID, grammar: grammar).first { $0.field == field }?.rule
        }
    }

    /// The rules of segment `segmentID` whose grammar under the message's version is `grammar`: the rows of
    /// `coverage`, then the type rule of every other field the version types as identifying, less `kept`.
    static func rules(for segmentID: String, grammar: SegmentGrammar?) -> [(field: Int, rule: Rule)] {
        let rows = coverage[segmentID] ?? []
        let listed = Set(rows.map(\.field))
        let typed = (grammar?.fields ?? []).compactMap { field -> (field: Int, rule: Rule)? in
            guard !listed.contains(field.index), kept[segmentID]?[field.index] == nil,
                  let rule = typeRules[field.dataType] else { return nil }
            return (field.index, rule)
        }
        return rows + typed
    }
}
