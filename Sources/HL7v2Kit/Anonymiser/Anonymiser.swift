// Anonymiser.swift
// De-identifies a parsed message (spec section 10): every field whose type identifies a person
// or a person's records, in every segment the message's version defines (#67), and the fields a
// type cannot tell, listed by hand, become synthetic values. The HL7v2KitAnonymise tool calls it
// with its per-file salt.

import Foundation

/// Replaces the identifying fields of a message with synthetic values chosen from a key.
///
/// Under one key, the same original value gives the same synthetic value in every message,
/// whatever its MSH-10, so linkage across messages survives: two messages about one patient
/// are still about one synthetic patient. A different key gives different values, and the
/// same key gives the same output on every run and platform.
///
/// The output keeps the input's shape. An identifying component is replaced in place; the
/// other components (type codes, assigning authorities, use codes) are kept; an empty or
/// absent field or component stays empty or absent. So the output validates as the input did.
///
/// ```swift
/// let anonymiser = Anonymiser(key: sessionKey)
/// let safe = anonymiser.anonymise(try Parser().parse(bytes)).serialize()
/// ```
///
/// Covered, each field by the rule its type takes:
///
/// - Every field the message's version types as identifying, in every segment the version defines:
///   CX and CK as identifiers (the ID replaced, the check digit emptied); XPN as names; XAD as
///   addresses; XTN as phone numbers; XCN, PPN, CNN and NDL as providers; EI, PLN, AUI and DLN as an
///   entity identifier (the ID or licence number replaced, its other components kept); and EIP as
///   two. A provider held in component 1's subcomponents with dates in components 2 and 3 (an NDL,
///   or the v2.3 and v2.4 CM whose component 1 is a CN: OBR-32 to OBR-35) is replaced there, its
///   dates and point of care kept; written as an XCN, it is replaced as one. OBX-5 takes the rule of
///   the type its OBX-2 names when that type identifies, the older PN, CN, AD and TN included, and a
///   family name (FN) or street address (SAD) becomes `[REDACTED]`. The HL7 null `""` stays the
///   null. The same value of the same kind (identifiers, names, providers, addresses, phones) maps
///   alike in every field and repetition that holds it, under a key in every message and under the
///   tool's rule within a file, so MRG-1 still matches PID-3, and a staff identifier the patient's
///   identifier when they are the same; two different values map alike only by chance. A parent
///   or specimen reference names what the same number becomes elsewhere, at every repetition and
///   under both rules, so OBR-29 still matches its parent's OBR-2, and each repetition of OBX-33 the
///   SPM-2 it names.
/// - Fields a type cannot tell, listed by hand and covered on every version: MSH-3 to MSH-6 and the
///   network addresses MSH-24 and MSH-25, as facilities; identifiers held as text (a social security,
///   Medicare, Medicaid or military number: PID-19, IN2-2, and the like); the dates of birth and
///   death; fields a type rule reaches on some versions only (CTD-7, PRA-6, RXA-10, RXO-14, FT1-2,
///   CER-12); birth places, the patient's county and place of worship, an employer (XON), a military
///   unit and station and IN1's pre-admission certification, which become `[REDACTED]` whole; PID's
///   last update facility; free-text OBX-5, an OBX-5 whose OBX-2 reads as no type or names one the
///   version does not define (Table 0440, else 0125), or CM, and no rule covers, and NTE-3; and every field
///   of GSP, GSR and GSC (gender and sex) but the set ID, the action code, GSR-8 (the acquisition
///   date) and GSC's context and evidence, a coded value there becoming `[REDACTED]` whole, its coding
///   system included.
/// - The address of a delivery, dispensing or administration location, which can be the patient's
///   home: RXO-8 and RXE-8 (deliver-to), RXD-13 (dispense-to), RXA-11 (administered-at) and RXG-28 (the
///   dispensing pharmacy's), withdrawn versions included, the rest of the location kept.
/// - Values whose type the message states, not the grammar: a query's own parameters (QPD-3 on), its
///   input parameters and selection criteria (QIP and QSC: ERQ-3, SPR-4, VTQ-5), whose type the query
///   defines, and the older query's free-text filters (QRF-1, QRF-5) become `[REDACTED]` whole; each
///   RDT column follows its RDF column description, replaced as the field it names (`@PID.5`, in any
///   case, `PID-5` too) is, `[REDACTED]` for a part of a covered field (`@PID.5.1`), else by the type
///   it names, and `[REDACTED]` when that type is text (ST, TX, FT), CM, missing or not one the version
///   defines; MFE-4 and MFA-5 follow the type MFE-5 and MFA-6 name; and staff keys held as codes
///   (STF-1, PRA-1, and MFE-4 or MFA-5 in a staff or practitioner file, whatever type MFE-5 names) have
///   their identifier replaced, as STF-2's is, and their texts and alternates emptied.
///
/// A segment the message's version does not define is read by the nearest modelled version that defines it, the
/// latest earlier one first: QRD and QRF, withdrawn on v2.7.1 on, as v2.6 types them (QRD-8 names the patient), and a
/// later segment in an earlier version's message as the version that adds it. One no version defines, but a
/// Z-segment, has every field become `[REDACTED]` but a set ID in the first (up to four ASCII digits, or empty). A
/// Z-segment is read by the caller's grammar for it (``init(key:replacingIdentifier:zSegmentGrammars:)``), each field
/// by the rule its type takes and any field the grammar does not list `[REDACTED]`; without one, and always under the
/// command-line tool, it is redacted as an undefined segment is.
///
/// PRT, ROL and DEV, the participations, roles and devices (on v2.9 and v2.9.1, where ORC-12 and
/// OBR-16 are withdrawn, the ordering provider travels only in PRT), have every field replaced but
/// the action code, the coded fields and the dates: the person as a provider, the address and
/// phone as elsewhere, and the instance, device, donation and contact identifiers as an EI's
/// identifier, its other components kept, so DEV-2 still matches PRT-10. Their organisation and
/// location, and a device's lot and serial number, brand, model, catalogue and software version,
/// become `[REDACTED]` whole. Every repetition of a covered field is replaced.
///
/// Kept, though their type identifies, because they name something other than a person or a person's
/// records: MSH-21, the message profile; equipment and devices (EQU-1, TCC-2, IPC-7, SCP-4, SDD-1,
/// SDD-2, SLT-1, SLT-3, SLT-4); inventory items, locations and vendors (ITM-1, ITM-7, ITM-25,
/// ITM-32, IVT-2, IVT-4, IVT-7, IVT-10, IVT-19, IVT-20, PKG-11, VND-2, VND-4, VND-6, VND-9); the
/// facility master (FAC-1); master-file keys (LCH-3, LRL-3, OMC-3); a sponsor's study (CM0-2, CM0-3,
/// CSR-1, CSR-2, CTI-1); contracts (CTR-1, CTR-21); a commercial product's lot (BPX-10, BTX-7); and
/// a laboratory's carriers and trays (SAC-10, SAC-13). The specimen container itself (SAC-3, SAC-5)
/// is replaced.
///
/// Passed through unchanged:
///
/// - Organisations and locations (XON, PL, HD) outside PRT, ROL and DEV, but for the employers and
///   place of worship above: XON in MSH-22, PD1-3, IN1-4, IN1-9, GT1-21, IN2-69, ORC-21 and OBX-23,
///   for example; PL in PV1-3, PV1-6, PV1-11, PV1-42, PV1-43 and ORC-13, its facility (PL-4)
///   included; and the facilities EVN-7 and TXA-27.
/// - Free text (ST, TX, FT) but the fields above: a document's file name (TXA-16), a comment
///   (RF1-24), the placer and filler fields OBR-18 to OBR-21, for example.
/// - Dates but those of birth, death and validity: the event dates (MSH-7, EVN-2, ORC-9, OBR-7,
///   OBX-14, SPM-17, GSR-8, PRT-11, PRT-12, ROL-5 and ROL-6, and the device dates PRT-17, PRT-18,
///   DEV-12 and DEV-13): the tool moves every date of a file by one shift, so a moved event date
///   beside the same instant in clear would give that shift away, and with it every date of birth.
/// - Codes (CE, CWE, CNE) but in GSP, GSR and GSC, a device type (PRT-22, DEV-3) included, whose UDI
///   can hold a lot number.
/// - A location's or facility's own identifier, an EI nested in it: PL.10, and PIP.5 in PRA-7 (a CM on
///   v2.3.1 to v2.4), kept with the location and facility it names.
/// - A master file's key whose type does not identify, outside a staff or practitioner file (a
///   location's); an RDT column of a type the version defines that does not identify (NM, DT, CE), or
///   one with no RDF before it; and OMC-9 on v2.8.2, the answer type of a master file's question.
///
/// A covered date, of birth or death, moves by one to four whole weeks, or as many whole months
/// when given only to the month; one given only to the year is kept, and so is the HL7 null `""`.
/// A date moves only in the shape its type defines: its first component a date and, where the
/// version types the field TS (v2.3 to v2.5.1), a degree of precision that is empty or one of its
/// codes, which is kept.
/// Any other repetition becomes `[REDACTED]` whole: a value of any length that is not a date, and
/// one with a subcomponent or a further component. A range moves both ends at its coarser end's
/// precision, so it keeps its order: beside a year, the finer end is cut to its year. A range
/// with an end that is not a date, or more than its two components, becomes `[REDACTED]` whole.
/// Under a key, a range's end moves by its start's shift, so it may not map as the same date
/// elsewhere does.
public struct Anonymiser: Sendable {
    /// What a caller-supplied replacement sees for one identifier: a CX, or an identifier
    /// held as text (PID-19).
    public struct Identifier: Sendable, Equatable {
        /// The identifier being replaced: CX-1.
        public let value: String
        /// CX-5, the identifier type code (`NI` for an IHI), or `nil` when empty or absent.
        public let typeCode: String?
        /// CX-4.1, the assigning authority's namespace ID (`AUSHIC`), or `nil` when empty or absent.
        public let assigningAuthority: String?
        /// This value's seed under the anonymiser's key: the same for the same value and key
        /// on every call, run and platform. Generate a valid synthetic identifier from it.
        public let seed: UInt64
    }

    let source: SyntheticSource
    let replacingIdentifier: (@Sendable (Identifier) -> String)?
    let zSegmentGrammars: [ZSegmentGrammar]

    /// An anonymiser whose synthetic values are chosen from `key`.
    ///
    /// - Parameters:
    ///   - key: The caller's key. Use one key for the messages whose linkage should survive.
    ///     The key is a secret: anyone who holds it can anonymise candidate originals and compare.
    ///     Draw it once with `UInt64.random(in: .min ... .max)` and keep it apart from the output.
    ///   - replacingIdentifier: Returns the replacement for one identifier. Without it, an
    ///     identifier is replaced by one of the same form: digits by as many digits, anything
    ///     else by `SYN-` and four digits. Supply it when identifiers must pass a check that
    ///     form cannot, such as an IHI's check digit. It is asked for each CX and CK and each
    ///     identifier held as text (PID-19, IN2-2, FT1-2). An EI, such as an order number or GSP-3,
    ///     an EIP, a PLN, an AUI and a DLN are replaced without asking it, as providers are.
    public init(key: UInt64, replacingIdentifier: (@Sendable (Identifier) -> String)? = nil) {
        self.init(key: key, replacingIdentifier: replacingIdentifier, zSegmentGrammars: [])
    }

    /// An anonymiser whose synthetic values are chosen from `key`, reading Z-segments by the caller's grammars.
    ///
    /// A Z-segment one of `zSegmentGrammars` applies to (the first whose ID matches and whose scope admits the
    /// message's MSH-3.1, as the ``Validator`` chooses) has each field replaced by the rule its grammar's type takes,
    /// as a standard segment's is; its other fields, text and dates included, are kept, and any field the grammar does
    /// not list becomes `[REDACTED]`. A Z-segment no grammar applies to has every field `[REDACTED]` but a set ID (up to
    /// four ASCII digits) in the first (#83). Pass the grammars given to
    /// ``ValidationOptions/zSegmentGrammars``.
    ///
    /// - Parameters:
    ///   - key: As ``init(key:replacingIdentifier:)`` takes it.
    ///   - replacingIdentifier: As ``init(key:replacingIdentifier:)`` takes it.
    ///   - zSegmentGrammars: The caller's Z-segment grammars.
    public init(key: UInt64, replacingIdentifier: (@Sendable (Identifier) -> String)? = nil,
                zSegmentGrammars: [ZSegmentGrammar]) {
        source = .keyed(key)
        self.replacingIdentifier = replacingIdentifier
        self.zSegmentGrammars = zSegmentGrammars
    }

    /// The command-line tool's rule: every value chosen from one salt per file.
    package init(legacySalt: Int) {
        source = .legacy(salt: legacySalt)
        replacingIdentifier = nil
        zSegmentGrammars = []
    }

    /// `message` with its covered fields replaced; see the type's discussion.
    public func anonymise(_ message: Message) -> Message {
        let grammar = Validator.grammarTable(for: message.version)
        // The value types the version defines (Table 0440, else 0125), for OBX-5 (#83).
        let valueTypes = HL7TableRegistry.table("0440", resolving: message.version)
            ?? HL7TableRegistry.table("0125", resolving: message.version)
        // RDF-2, the column descriptions the RDT rows after it take; whether MFI-1 names a staff file (#83).
        var columns: [Repetition] = []
        var staffFile = false
        let sender = message["MSH-3.1"]
        let segments = message.segments.map { segment -> Segment in
            let id = segment.segmentID
            if id == "RDF" { columns = segment.field(2)?.repetitions ?? [] }
            if id == "MFI" {
                staffFile = ["STF", "PRA"].contains(segment.field(1)?.repetitions.first.flatMap { Self.value($0, 0) }?
                    .trimmingCharacters(in: .whitespaces).uppercased() ?? "")
            }
            // The segment's own grammar, or for one its version does not define the nearest version's (#83).
            // A Z-segment by the caller's grammar for it (#83; owner, 3 Dec).
            let read = Self.segmentGrammar(id, version: message.version, own: grammar)
                ?? (id.hasPrefix("Z") ? zSegmentGrammars.first { $0.applies(to: id, sendingApplication: sender) }
                    .map { ($0.grammar, message.version) } : nil)
            if read == nil, !Parser.isSeparatorSegment(id) {
                // No version defines it and no grammar the caller gave: every field redacted but a set ID in the first
                // (up to four ASCII digits, as SI is, or empty), which names nothing (the review, owner 3 Dec).
                var fields = segment.fields
                let first = fields.count > 1 ? Self.text(fields[1].repetitions.first ?? Repetition(components: [])) : ""
                let setID = fields.count > 1 && fields[1].repetitions.count <= 1 && first.count <= 4
                    && first.allSatisfy { $0.isASCII && $0.isNumber }
                for index in fields.indices where index >= (setID ? 2 : 1) { apply(.redact, to: &fields, at: index, ts: false) }
                return SegmentRegistry.hydrate(UnknownSegment(segmentID: id, fields: fields))
            }
            let segmentVersion = read?.version ?? message.version
            let rules = Self.rules(for: id, grammar: read?.grammar)
            guard id == "MSH" || id == "NTE" || id.hasPrefix("Z") || ["QPD", "RDT", "MFE", "MFA"].contains(id) || !rules.isEmpty
            else { return segment }
            var fields = segment.fields
            switch id {
            case "MSH": replaceFacilities(&fields)
            case "NTE": redactComment(&fields)
            case "OBX":
                // OBX-2 upper-cased and trimmed, so a padded or lower-case code does not let a value pass (#67).
                let named = segment.field(2)?.stringValue?.trimmingCharacters(in: .whitespaces).uppercased()
                // A type the version does not define, or CM, which has no structure, and no rule names, leaves a value
                // the package cannot judge: redacted as free text is (#83; owner, 3 Dec).
                let undefined = named.map { !$0.isEmpty && $0 != "\"\"" && Self.typeRules[$0] == nil
                    && ($0 == "CM" || valueTypes?.codes.contains($0) == false) } ?? false
                redactObservationValue(&fields, valueType: undefined ? "TX" : named)
                // An identifying value takes its type's rule, the type OBX-2 names, read as the version reads it
                // or, failing that, as written.
                if let type = DataTypeGrammarTable.effectiveDataType(in: segment, field: 5, version: message.version) ?? named,
                   let rule = Self.typeRules[type] {
                    apply(rule, to: &fields, at: 5, ts: false, inComponent: type == "NDL")
                }
            case "QPD":
                // The query's own parameters, typed by its profile, not the grammar: redacted whole (#83; owner, 3 Dec).
                for index in fields.indices where index >= 3 { apply(.redact, to: &fields, at: index, ts: false) }
            case "RDT":
                for index in fields.indices where index >= 1 && index <= columns.count {
                    if let rule = Self.columnRule(columns[index - 1], grammar: grammar, valueTypes: valueTypes) { apply(rule, to: &fields, at: index, ts: false) }
                }
            case "MFE", "MFA":
                replaceMasterFileKey(&fields, at: id == "MFE" ? 4 : 5, in: segment, version: message.version, staffFile: staffFile)
            default: break
            }
            for (index, rule) in rules {
                let type = read?.grammar.field(index)?.dataType
                // A field the version types EIP (ORC-4 on v2.8.2) holds two EIs; one it types NDL, or a CM whose
                // component 1 is a CN (OBR-32 to OBR-35 on v2.3 and v2.4), holds the provider in component 1.
                let inComponent = type == "NDL" || type == "CM" && DataTypeGrammarTable.grammar(
                    segment: id, field: index, version: segmentVersion)?.components.first?.dataType == "CN"
                // v2.3 prints RXE-8 with its address spelt out (16 components), as RXD-13 is, not as one AD.
                let spelt = rule == .addressInComponent && (DataTypeGrammarTable.grammar(
                    segment: id, field: index, version: segmentVersion)?.components.count ?? 0) > 9
                apply(rule == .entityIdentifier && type == "EIP" ? .entityIdentifierPair : spelt ? .addressInComponents : rule,
                      to: &fields, at: index, ts: type == "TS", inComponent: inComponent)
            }
            // A Z-segment's fields the caller's grammar does not list are untyped: redacted (the review, owner 3 Dec).
            if id.hasPrefix("Z"), let listed = read.map({ Set($0.grammar.fields.map(\.index)) }) {
                for index in fields.indices where index >= 1 && !listed.contains(index) { apply(.redact, to: &fields, at: index, ts: false) }
            }
            // Re-hydrated as the path editor does, so a typed segment stays typed (#12).
            return SegmentRegistry.hydrate(UnknownSegment(segmentID: id, fields: fields))
        }
        var result = Message(version: message.version, encodingCharacters: message.encodingCharacters,
                             segments: segments, characterEncoding: message.characterEncoding,
                             locale: message.locale)
        result.trailingSegmentTerminator = message.trailingSegmentTerminator
        result.segmentTerminators = message.segmentTerminators
        // Written back in the scheme the message was read in, its default following what is left (#73).
        result.switchingRead = message.switchingRead
        result.followUnvaluedDefault()
        return result
    }
}
