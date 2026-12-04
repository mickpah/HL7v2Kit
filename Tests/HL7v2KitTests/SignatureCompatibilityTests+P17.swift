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

    @Test("#88: ConformancePoint, its enums and HL7Locale.conformancePoints keep their signatures")
    func conformancePointSignatures() {
        let points: KeyPath<HL7Locale, [ConformancePoint]> = \.conformancePoints
        let parts: (KeyPath<ConformancePoint, String>, KeyPath<ConformancePoint, Int?>, KeyPath<ConformancePoint, String>,
                    KeyPath<ConformancePoint, ConformancePoint.Applicability?>,
                    KeyPath<ConformancePoint, [ConformancePoint.MessageType]>,
                    KeyPath<ConformancePoint, ConformancePoint.Status>, KeyPath<ConformancePoint, String?>)
            = (\.id, \.revision, \.page, \.appliesTo, \.messageTypes, \.status, \.note)
        let applicability: [ConformancePoint.Applicability] = [.senders, .receivers, .sendersAndReceivers, .pathologySenders]
        let types: [ConformancePoint.MessageType] =
            [.orders, .results, .referrals, .referralsLevel2, .acknowledgements, .referralResponses]
        let statuses: [ConformancePoint.Status] =
            [.enforced, .partlyEnforced, .enforcedByBase, .registered, .withdrawn, .receiverBehaviour, .outOfScope]
        #expect(applicability == ConformancePoint.Applicability.allCases && types == ConformancePoint.MessageType.allCases
                && statuses == ConformancePoint.Status.allCases)
        _ = (points, parts)
    }
}
