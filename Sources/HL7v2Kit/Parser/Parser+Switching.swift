// Parser+Switching.swift
// #73: a payload that switches character sets, read by the ISO 2022 state machine, and where a fault lies. Split
// from Parser.swift.

import Foundation

extension Parser {
    /// A payload holding ISO 2022 escapes, read by the state machine (#73): under a one-byte or ISO 2022 default, with
    /// the sets MSH-18's repetitions name; an escape HL7 does not list, or any under a multi-byte or Unicode default,
    /// is refused by the scheme's name (owner, 2 Dec). Faults are refused under `rejectFaults`, else returned.
    static func readSwitched(_ payload: Data, probe: String, defaultSet: CharacterEncoding, rejectFaults: Bool,
                                     hl7Escape: UInt8?, version23: Bool)
        throws(ParseError) -> (text: String, faults: [(fault: CharacterSetFault, scalar: Int)], widths: [Int]) {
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
        // The scalar each fault's byte lies in (the last scalar for one past the end).
        var starts: [Int] = []
        var offset = 0
        for width in reading.scalarWidths { starts.append(offset); offset += width }
        let located = found.map { item -> (fault: CharacterSetFault, scalar: Int) in
            let index = (starts.lastIndex { $0 <= item.byte }) ?? 0
            return (item.fault, index)
        }
        return (reading.text, located, reading.scalarWidths)
    }

    /// Where Unicode scalar `index` of a decoded message lies: its segment (by ID and occurrence) and field (#73).
    static func location(ofScalar index: Int, in text: String, fieldSeparator: Character) -> IssueLocation {
        let separator = fieldSeparator.unicodeScalars.first ?? "|"
        var occurrences: [String: Int] = [:]
        var id = ""          // the current line's segment ID so far
        var separators = 0   // field separators met on the current line
        for (position, scalar) in text.unicodeScalars.enumerated() {
            if position == index { break }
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
        if separators == 0 { occurrences[id, default: 0] += 1 }
        let occurrence = occurrences[id] ?? 1
        guard separators > 0 else { return IssueLocation(segmentID: id, segmentIndex: occurrence) }
        // MSH-1 is the separator itself, so MSH's field after the first separator is MSH-2.
        return IssueLocation(segmentID: id, segmentIndex: occurrence,
                             fieldIndex: isSeparatorSegment(id) ? separators + 1 : separators)
    }
}
