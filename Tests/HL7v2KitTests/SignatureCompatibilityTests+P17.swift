// SignatureCompatibilityTests+P17.swift
// ADR-014 pins for the additions of 3.52.0. Changing any of them stops this file compiling.

import Foundation
import Testing
import HL7v2Kit

extension SignatureCompatibilityTests {
    @Test("#87: IssueCitation, its sources and ValidationIssue's citation keep their signatures")
    func issueCitationSignatures() {
        let make: (IssueCitation.Source, [String], Int?, String?, String?, String?) -> IssueCitation =
            IssueCitation.init(source:rules:revision:section:page:summary:)
        let sources: [IssueCitation.Source] = [.hl7(.v2_5_1), .adrm2021, .callerGrammar]
        let parts: (KeyPath<IssueCitation, IssueCitation.Source>, KeyPath<IssueCitation, [String]>,
                    KeyPath<IssueCitation, Int?>, KeyPath<IssueCitation, String?>, KeyPath<IssueCitation, String?>,
                    KeyPath<IssueCitation, String?>) = (\.source, \.rules, \.revision, \.section, \.page, \.summary)
        let issue: (IssueSeverity, IssueCode, IssueLocation, String, IssueCitation?) -> ValidationIssue =
            ValidationIssue.init(severity:code:location:message:citation:)
        let plain: (IssueSeverity, IssueCode, IssueLocation, String) -> ValidationIssue =
            ValidationIssue.init(severity:code:location:message:)
        let citation: KeyPath<ValidationIssue, IssueCitation?> = \.citation
        _ = (make, sources, parts, issue, plain, citation)
    }
}
