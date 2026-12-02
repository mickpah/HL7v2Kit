// Parser+Switching.swift
// #73: a payload that switches character sets, read by the ISO 2022 state machine, and where a fault lies. Split
// from Parser.swift.

import Foundation

/// What a switched read saw: the text, its faults (each at the Unicode scalar it lies on), each scalar's bytes, and
/// the scheme its switches used (#73).
struct SwitchedRead: Sendable {
    var text: String
    var faults: [(fault: CharacterSetFault, scalar: Int)]
    var widths: [Int]
    var scheme: CharacterSetSwitching?
}

extension Parser {
    /// A payload holding ISO 2022 escapes, read by the state machine (#73): under a one-byte or ISO 2022 default, with
    /// the sets MSH-18's repetitions name; an escape HL7 does not list, or any under a multi-byte or Unicode default,
    /// is refused by the scheme's name (owner, 2 Dec). Faults are refused under `rejectFaults`, else returned.
    static func readSwitched(_ payload: Data, probe: String, defaultSet: CharacterEncoding, rejectFaults: Bool,
                                     hl7Escape: UInt8?, version23: Bool)
        throws(ParseError) -> SwitchedRead {
        guard ISO2022.switches(under: defaultSet) else {
            throw ParseError.unsupportedCharacterEncoding(declared: "ISO 2022-1994")
        }
        let alternates = CharacterEncoding.alternateNames(in: probe).compactMap(CharacterEncoding.from(mshField18:))
        let own = Set(ISO2022.sets(declaredBy: defaultSet))
        let declared = alternates.reduce(own) { $0.union(ISO2022.sets(declaredBy: $1)) }
        let reading = ISO2022.read(payload, defaultSet: ISO2022.base(of: defaultSet),
                                   delimiters: ISO2022.headerDelimiters(payload), declared: declared, hl7Escape: hl7Escape)
        var found: [(fault: CharacterSetFault, byte: Int)] = []
        for fault in reading.faults {
            switch fault.kind {
            case .unknownDesignation: throw ParseError.unsupportedCharacterEncoding(declared: "ISO 2022-1994")
            case .notReturned: found.append((.notReturned, fault.byteOffset))
            case .undefinedPair: found.append((.undefinedCode, fault.byteOffset))
            case .undeclaredSet: found.append((.undeclaredSet, fault.byteOffset))
            case .eightBitByte: found.append((.eightBitByte, fault.byteOffset))
            case .endsSwitched: found.append((.endsSwitched, fault.byteOffset))
            }
        }
        // Switching to an alternate by ISO 2022's ESC needs MSH-20's scheme, unless the default is itself an ISO 2022
        // set (2.15.9.20) or the version is v2.3, which has no MSH-20. HL7's escapes are read only where declared.
        let scheme = CharacterEncoding.msh20(in: probe).flatMap(CharacterSetSwitching.init(mshField20:))
        if scheme != .iso2022, !version23, ISO2022.base(of: defaultSet) == defaultSet,
           let first = reading.switches.first(where: { !own.contains($0.set) && !$0.hl7 }) {
            found.append((.undeclaredScheme, first.byteOffset))
        }
        found.sort { $0.byte < $1.byte }
        if rejectFaults, let first = found.first {
            throw ParseError.characterSetFault(first.fault, atByte: first.byte)
        }
        // The scalar each fault's byte lies in (the last scalar for one past the end), in one walk: the faults are sorted.
        var located: [(fault: CharacterSetFault, scalar: Int)] = []
        located.reserveCapacity(found.count)
        var scalar = 0
        var start = 0
        for item in found {
            while scalar + 1 < reading.scalarWidths.count, start + reading.scalarWidths[scalar] <= item.byte {
                start += reading.scalarWidths[scalar]
                scalar += 1
            }
            located.append((item.fault, scalar))
        }
        let seen: CharacterSetSwitching? = reading.switches.contains(where: \.hl7) ? .hl7Escapes
            : reading.switches.isEmpty ? nil : .iso2022
        return SwitchedRead(text: reading.text, faults: located, widths: reading.scalarWidths, scheme: seen)
    }

    /// Each fault where it lies, once per fault and field: `faults` sorted by scalar, located in one walk (#73).
    static func records(_ faults: [(fault: CharacterSetFault, scalar: Int)], in text: String,
                        fieldSeparator: Character) -> [CharacterSetFaultRecord] {
        let locations = Self.locations(ofScalars: faults.map(\.scalar), in: text, fieldSeparator: fieldSeparator)
        var seen = Set<CharacterSetFaultRecord>()
        return zip(faults, locations).compactMap { item, location in
            let record = CharacterSetFaultRecord(fault: item.fault, location: location)
            return seen.insert(record).inserted ? record : nil
        }
    }

    /// Whether the Data path would read HL7's switching escapes in `raw`: they are there, MSH-20 names `2.3` or the version
    /// is v2.3, and the default switches. Otherwise they are text, and the String is read as text (#73).
    static func readsHL7Switches(_ raw: String) -> Bool {
        guard ISO2022.holdsHL7Switch(raw) else { return false }
        guard CharacterEncoding.declaresVersion23(in: raw)
            || CharacterEncoding.msh20(in: raw).flatMap(CharacterSetSwitching.init(mshField20:)) == .hl7Escapes else { return false }
        guard var encoding = try? CharacterEncoding.declaredSet(in: raw) else { return false }
        if encoding == .utf8, CharacterEncoding.declaredName(in: raw).map(CharacterEncoding.isUnvalued) == true,
           CharacterEncoding.alternateNames(in: raw).contains(where: { !CharacterEncoding.isUnvalued($0) }) {
            encoding = .ascii
        }
        return ISO2022.switches(under: encoding)
    }

    /// Where Unicode scalar `index` of a decoded message lies: its segment (by ID and occurrence) and field (#73).
    static func location(ofScalar index: Int, in text: String, fieldSeparator: Character) -> IssueLocation {
        locations(ofScalars: [index], in: text, fieldSeparator: fieldSeparator)[0]
    }

    /// ``location(ofScalar:in:fieldSeparator:)`` for each of `indices` (sorted), in one walk of the text.
    static func locations(ofScalars indices: [Int], in text: String, fieldSeparator: Character) -> [IssueLocation] {
        let separator = fieldSeparator.unicodeScalars.first ?? "|"
        var occurrences: [String: Int] = [:]
        var id = ""          // the current line's segment ID so far
        var separators = 0   // field separators met on the current line
        var result: [IssueLocation] = []
        result.reserveCapacity(indices.count)
        func here() -> IssueLocation {
            let occurrence = (occurrences[id] ?? 0) + (separators == 0 ? 1 : 0)
            guard separators > 0 else { return IssueLocation(segmentID: id, segmentIndex: max(occurrence, 1)) }
            // MSH-1 is the separator itself, so MSH's field after the first separator is MSH-2.
            return IssueLocation(segmentID: id, segmentIndex: max(occurrence, 1),
                                 fieldIndex: isSeparatorSegment(id) ? separators + 1 : separators)
        }
        var next = 0
        for (position, scalar) in text.unicodeScalars.enumerated() {
            while next < indices.count, indices[next] == position { result.append(here()); next += 1 }
            if next == indices.count { break }
            if scalar == "\r" || scalar == "\n" {
                id = ""
                separators = 0
            } else if scalar == separator {
                if separators == 0 { occurrences[id, default: 0] += 1 }
                separators += 1
            } else if separators == 0 {
                id.unicodeScalars.append(scalar)
            }
        }
        while next < indices.count { result.append(here()); next += 1 }
        return result
    }
}
