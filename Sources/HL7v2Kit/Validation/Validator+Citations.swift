// Validator+Citations.swift
// #87 (P17-3): every finding leaves the validator with a citation. A check that holds its own sets it where it
// reports (the AU rules, a message structure's print, a withdrawn segment's Appendix A); the rest are given one
// here, in one place, so none can be missed.

import Foundation

extension Validator {
    /// `issues`, each with a citation. One that has none is given it by its code and location alone, never by its
    /// message, which quotes values from the wire. `callerSegments` are the Z-segments of the message that were
    /// checked against a caller's grammar.
    func cited(_ issues: [ValidationIssue], version: Version, callerSegments: Set<String> = []) -> [ValidationIssue] {
        let version = version.grammarVersion
        return issues.map { issue in
            guard issue.citation == nil else { return issue }
            return ValidationIssue(severity: issue.severity, code: issue.code, location: issue.location,
                                   message: issue.message,
                                   citation: Self.baseCitation(issue, version: version, callerSegments: callerSegments))
        }
    }

    /// The Z-segments of `message` that a caller's grammar applies to.
    func callerSegments(in message: Message) -> Set<String> {
        guard !options.zSegmentGrammars.isEmpty else { return [] }
        return Set(message.segments.map(\.segmentID).filter { zSegmentGrammar(for: $0, in: message) != nil })
    }

    private static func baseCitation(_ issue: ValidationIssue, version: Version, callerSegments: Set<String>) -> IssueCitation {
        let versionAlone = IssueCitation(source: .hl7(version))
        switch issue.code {
        // Rules printed in one place, whatever segment the finding is on. Each string read here is the package's own.
        case .segmentIDMalformed:
            return IssueCitation(source: .hl7(.v2_5_1), section: "2.5.2")
        case .escapeSequenceUndefined:
            return IssueCitation(source: .hl7(version), section: version.escapeSequenceSection)
        case .extraComponentsInPrimitiveField:
            return IssueCitation.hl7(reading: recipientRuleCitation(version)) ?? versionAlone
        case .extraComponentsInCompositeField:
            return IssueCitation.hl7(reading: componentExtensionRule(version)) ?? versionAlone
        case .characterSetFault(let fault):
            return IssueCitation.hl7(reading: describe(fault)) ?? versionAlone
        case .pairedFieldMismatch:
            // ORC and OBR share the data element; the rule is printed with OBR (section 4.5.1 to v2.3.1, 4.5.3 after).
            let printed = SegmentSections.printed("OBR", in: version)
            return IssueCitation(source: .hl7(version), section: printed?.section, page: printed?.page)
        // Findings about the message as a whole or its encoding, and the note that a condition was not
        // evaluated (the package's limit, not a printed rule): no attribute table prints their rule.
        case .characterNotEncodable, .versionNotRecognised, .versionGrammarSubstituted, .messageStructureMismatch,
             .messageStructureNotModelled, .conditionNotEvaluated:
            return versionAlone
        default:
            break
        }
        guard issue.location.fieldIndex != nil else { return versionAlone }
        if let printed = SegmentSections.printed(issue.location.segmentID, in: version) {
            return IssueCitation(source: .hl7(version), section: printed.section, page: printed.page)
        }
        return callerSegments.contains(issue.location.segmentID) ? IssueCitation(source: .callerGrammar) : versionAlone
    }
}
