// Validator+CharacterSet.swift
// 3.29.0 (#16): a field whose text the message's character set cannot encode.

extension Validator {
    /// Reports ``IssueCode/characterNotEncodable(declared:)``, an error, once for each field
    /// holding a subcomponent whose text, as the serialiser writes it, the message's
    /// character set cannot encode. MSH-1 and MSH-2 (and their BHS and FHS twins) hold the
    /// delimiters and are skipped. Segment IDs are not checked. A UTF-8 message returns at once.
    func checkCharacterSet(message: Message, issues: inout [ValidationIssue]) {
        // #73: the switching faults a lenient parse read past.
        for record in message.characterSetFaults {
            issues.append(ValidationIssue(
                severity: .error,
                code: .characterSetFault(record.fault),
                location: record.location,
                message: "\(record.location.pathDescription): \(Self.describe(record.fault))"
            ))
        }
        let encoding = message.characterEncoding
        guard encoding != .utf8 else { return }
        var occurrenceBySegmentID: [String: Int] = [:]
        var needsAlternate = false
        for segment in message.segments {
            let occurrence = (occurrenceBySegmentID[segment.segmentID] ?? 0) + 1
            occurrenceBySegmentID[segment.segmentID] = occurrence
            for (fieldIndex, field) in segment.fields.enumerated() where fieldIndex >= 1 {
                if Parser.isSeparatorSegment(segment.segmentID), fieldIndex <= 2 { continue }
                let fits = field.repetitions.allSatisfy { repetition in
                    repetition.components.allSatisfy { component in
                        component.subcomponents.allSatisfy {
                            let wire = EscapeSequences.wireForm(of: $0, encoding: message.encodingCharacters)
                            guard message.canWrite(wire) else { return false }
                            if !needsAlternate, !encoding.encodes(wire) { needsAlternate = true }
                            return true
                        }
                    }
                }
                guard !fits else { continue }
                let location = IssueLocation(segmentID: segment.segmentID, segmentIndex: occurrence,
                                             fieldIndex: fieldIndex)
                issues.append(ValidationIssue(
                    severity: .error,
                    code: .characterNotEncodable(declared: encoding.wireValue),
                    location: location,
                    message: "\(location.pathDescription) holds a character the message's character set (\(encoding.wireValue)) cannot encode; serialize() would write the whole message as UTF-8."
                ))
            }
        }
        // #73: a value only an alternate set writes, while switching is not declared (a message built in code; a parsed
        // one carries the fault from its parse).
        if needsAlternate, ISO2022.base(of: encoding) == encoding, message.characterSetSwitching != .iso2022,
           !message.characterSetFaults.contains(where: { $0.fault == .undeclaredScheme }) {
            let location = IssueLocation(segmentID: "MSH", segmentIndex: 1, fieldIndex: 20)
            issues.append(ValidationIssue(severity: .error, code: .characterSetFault(.undeclaredScheme), location: location,
                                          message: "\(location.pathDescription): \(Self.describe(.undeclaredScheme))"))
        }
    }

    static func describe(_ fault: CharacterSetFault) -> String {
        switch fault {
        case .notReturned: return "a value did not return to the basic character set before a delimiter (Table 0356); read as returned there"
        case .undefinedCode: return "a two-byte code its character set does not define; read as U+FFFD"
        case .undeclaredSet: return "a switch to a character set no MSH-18 repetition names"
        case .undeclaredScheme: return "a switch to an alternate character set while MSH-20 does not name ISO 2022-1994 (v2.5.1 section 2.15.9.20)"
        case .eightBitByte: return "a byte above 0x7F that no declared character set reads; read as U+FFFD"
        case .endsSwitched: return "the message ends outside the basic character set"
        }
    }
}
