// Validator+CharacterSet.swift
// 3.29.0 (#16): a field whose text the message's character set cannot encode.

import Foundation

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
        // HL7's switching escapes, kept as text where MSH-20 does not name `2.3` (and the version is not v2.3).
        let undeclaredHL7 = message.characterSetSwitching != .hl7Escapes && message.version != .v2_3
        let escapeByte = message.encodingCharacters.escapeCharacter.asciiValue ?? 0x5C
        for segment in message.segments {
            let occurrence = (occurrenceBySegmentID[segment.segmentID] ?? 0) + 1
            occurrenceBySegmentID[segment.segmentID] = occurrence
            for (fieldIndex, field) in segment.fields.enumerated() where fieldIndex >= 1 {
                if Parser.isSeparatorSegment(segment.segmentID), fieldIndex <= 2 { continue }
                var hl7Field = false
                defer {
                    if hl7Field {
                        let location = IssueLocation(segmentID: segment.segmentID, segmentIndex: occurrence, fieldIndex: fieldIndex)
                        issues.append(ValidationIssue(severity: .error, code: .characterSetFault(.undeclaredScheme), location: location,
                                                      message: "\(location.pathDescription): HL7's switching escape (\\Cxxyy\\ or \\Mxxyyzz\\) while MSH-20 does not name 2.3; kept as text"))
                    }
                }
                let fits = field.repetitions.allSatisfy { repetition in
                    repetition.components.allSatisfy { component in
                        component.subcomponents.allSatisfy {
                            let wire = EscapeSequences.wireForm(of: $0, encoding: message.encodingCharacters)
                            if undeclaredHL7, !hl7Field, ISO2022.holdsHL7Switch(Data(wire.utf8), escape: escapeByte) { hl7Field = true }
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
        if needsAlternate, !message.switchingDeclared,
           !message.characterSetFaults.contains(where: { $0.fault == .undeclaredScheme }) {
            let location = IssueLocation(segmentID: "MSH", segmentIndex: 1, fieldIndex: 20)
            issues.append(ValidationIssue(severity: .error, code: .characterSetFault(.undeclaredScheme), location: location,
                                          message: "\(location.pathDescription): \(Self.describe(.undeclaredScheme))"))
        }
    }

    /// #73: a character only an alternate set writes may stand in FT, ST and TX from v2.4 (v2.5.1 section 2.7.2), and in
    /// a PN or XPN field on v2.3 and v2.3.1 (section 2.9.2). Walks the field's typed leaves as ``checkValueFormat`` does;
    /// reported once per field. The default's own sets (kanji under `ISO IR87`) may stand anywhere.
    func checkSwitchedType(dataType: String, field: Field, message: Message, location: IssueLocation,
                           issues: inout [ValidationIssue]) {
        let encoding = message.characterEncoding
        let alternates = message.alternateCharacterSets
        guard !alternates.isEmpty, ISO2022.switches(under: encoding) else { return }
        func alternateOnly(_ subcomponent: Subcomponent) -> Bool {
            let wire = EscapeSequences.wireForm(of: subcomponent, encoding: message.encodingCharacters)
            return !ISO2022.canWrite(wire, defaultSet: encoding, alternates: [])
        }
        func anywhere(_ repetition: Repetition) -> Bool { repetition.components.contains { $0.subcomponents.contains(where: alternateOnly) } }
        let version = message.version
        var outside = false
        if version == .v2_3 || version == .v2_3_1 {
            outside = dataType != "PN" && dataType != "XPN" && field.repetitions.contains(where: anywhere)
        } else {
            let primitives = Self.primitiveTypes(version)
            func nonText(_ type: String) -> Bool { primitives.contains(type) && !["FT", "ST", "TX"].contains(type) }
            let grammarVersion = version.grammarVersion
            for repetition in field.repetitions where !outside {
                guard let grammar = Self.fieldGrammar(segment: location.segmentID, field: location.fieldIndex,
                                                      dataType: dataType, version: grammarVersion) else {
                    outside = nonText(dataType) && anywhere(repetition)
                    continue
                }
                for entry in grammar.components where repetition.components.count >= entry.index && !outside {
                    let component = repetition.components[entry.index - 1]
                    if let nested = Self.componentGrammar(entry.dataType, version: grammarVersion) {
                        outside = nested.components.contains { inner in
                            component.subcomponents.count >= inner.index && nonText(inner.dataType)
                                && alternateOnly(component.subcomponents[inner.index - 1])
                        }
                    } else {
                        outside = nonText(entry.dataType) && component.subcomponents.contains(where: alternateOnly)
                    }
                }
            }
        }
        guard outside else { return }
        issues.append(ValidationIssue(severity: .error, code: .characterSetFault(.outsideTextType), location: location,
                                      message: "\(location.pathDescription) (\(dataType)): \(Self.describe(.outsideTextType))"))
    }

    static func describe(_ fault: CharacterSetFault) -> String {
        switch fault {
        case .notReturned: return "a value did not return to the basic character set before a delimiter (Table 0356); read as returned there"
        case .undefinedCode: return "a two-byte code its character set does not define; a vendor row read as the platform reads it, any other as U+FFFD"
        case .undeclaredSet: return "a switch to a character set no MSH-18 repetition names"
        case .undeclaredScheme: return "a switch to an alternate character set while MSH-20 does not name ISO 2022-1994 (v2.5.1 section 2.15.9.20)"
        case .eightBitByte: return "a byte above 0x7F that no declared character set reads; read as U+FFFD"
        case .endsSwitched: return "the message ends outside the basic character set"
        case .outsideTextType: return "a character only an alternate character set writes, outside FT, ST and TX (v2.5.1 section 2.7.2; on v2.3 and v2.3.1, outside PN and XPN)"
        }
    }
}
