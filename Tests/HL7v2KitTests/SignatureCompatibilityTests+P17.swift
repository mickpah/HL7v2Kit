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

    @Test("#90: every localisation says which HL7 version it is written for; the base spec says none")
    func localeBaseVersion() {
        let baseVersion: KeyPath<HL7Locale, Version?> = \.baseVersion
        #expect(HL7Locale.international[keyPath: baseVersion] == nil)
        #expect(HL7Locale.auLocalisation.baseVersion == .v2_4)
        for locale in HL7Locale.allCases where locale != .international {
            #expect(locale.baseVersion != nil, "\(locale.rawValue) gives no base version")
        }
        // Reading it changes nothing a validator reports: a v2.3.1 message still draws the AU version rule.
        let wire = "MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||ORM^O01|1|P|2.3.1^AUS&&ISO3166_1\rPID|1\r"
        let issues = (try? Parser(locale: .auLocalisation).parse(wire)).map { Validator(locale: .auLocalisation).validate($0).issues } ?? []
        #expect(issues.contains { $0.citation?.rules.contains("HL7au:000040.1") == true })
    }

    @Test("#88: ConformancePoint, its enums and HL7Locale.conformancePoints keep their signatures")
    func conformancePointSignatures() {
        let points: KeyPath<HL7Locale, [ConformancePoint]> = \.conformancePoints
        let make: (String, Int?, String, ConformancePoint.Applicability?, [ConformancePoint.MessageType],
                   ConformancePoint.Status, String?) -> ConformancePoint =
            ConformancePoint.init(id:revision:page:appliesTo:messageTypes:status:note:)
        #expect(ConformancePoint(id: "X:1", page: "1", status: .registered)
                == make("X:1", nil, "1", nil, [], .registered, nil))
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
