// Validator+Citations.swift
// #87 (P17-3): every finding leaves the validator with a citation. A check that knows its own (the AU rules) sets
// it where it reports; the rest are given one here, in one place, so none can be missed.

import Foundation

extension Validator {
    /// `issues`, each with a citation. One that has none gets, in order: the print its own message names
    /// ("v2.5.1 section 2.7"); for a field of a segment the version defines, that segment's attribute table (its
    /// section and printed page); for a field of any other segment, the caller's Z grammar, the only grammar
    /// such a field is checked against; otherwise the version alone.
    func cited(_ issues: [ValidationIssue], version: Version) -> [ValidationIssue] {
        let version = version.grammarVersion
        return issues.map { issue in
            guard issue.citation == nil else { return issue }
            return ValidationIssue(severity: issue.severity, code: issue.code, location: issue.location,
                                   message: issue.message, citation: Self.baseCitation(issue, version: version))
        }
    }

    private static func baseCitation(_ issue: ValidationIssue, version: Version) -> IssueCitation {
        if let named = IssueCitation.hl7(reading: issue.message) { return named }
        guard issue.location.fieldIndex != nil else { return IssueCitation(source: .hl7(version)) }
        guard grammarTable(for: version)[issue.location.segmentID] != nil else { return IssueCitation(source: .callerGrammar) }
        let printed = SegmentSections.printed(issue.location.segmentID, in: version)
        return IssueCitation(source: .hl7(version), section: printed?.section, page: printed?.page)
    }
}
