// SignatureCompatibilityTests+P18.swift
// ADR-014 pins for the additions of 3.53.0. Changing any of them stops this file compiling.

import Foundation
import Testing
import HL7v2Kit

extension SignatureCompatibilityTests {
    @Test("#89: a citation's source can name a caller's profile")
    func profileCitationSource() {
        let source: (String) -> IssueCitation.Source = IssueCitation.Source.profile
        #expect(source("lab") == .profile("lab") && source("lab") != .profile("other") && source("lab") != .adrm2021)
    }

    @Test("#89: ConformanceProfile, its rules, kinds, scopes and errors keep their signatures")
    func conformanceProfileSignatures() throws {
        typealias P = ConformanceProfile
        let make: (String, String?, [Version], [P.Rule]) throws(ConformanceProfileError) -> P = P.init(id:title:versions:rules:)
        let rule: (String, P.Kind, String?, IssueSeverity, String?, String?, String?) -> P.Rule =
            P.Rule.init(id:_:when:severity:section:page:summary:)
        let reference: (String) -> P.FieldReference? = P.FieldReference.init(_:)
        let parts: (String, Int) -> P.FieldReference? = P.FieldReference.init(segment:field:)
        let field = try #require(reference("PID-8"))
        #expect(parts("PID", 8) == field)
        let kinds: [P.Kind] = [
            .required(field), .prohibited(field), .requiredComponents(field, components: [1]),
            .valueSet(field, component: 1, subcomponent: nil, values: ["F"]),
            .valueSetFromTable(field, component: nil, subcomponent: nil, table: "0001"),
            .pattern(field, component: 1, prefix: "A", digits: 2, allowEmpty: false),
            .length(field, component: nil, max: 10),
            .cardinality(segment: "OBX", within: .message, matching: nil, min: 1, max: nil),
        ]
        #expect(P.Scope.allCases == [.message, .orderGroup, .observationGroup])
        let errors: [ConformanceProfileError] = [
            .invalidIdentifier(""), .noVersions, .duplicateRule(id: ""), .tooLarge(what: "", limit: 0),
            .conditionUnreadable(rule: "", atom: ""), .ruleInconsistent(rule: "", reason: ""),
            .tableNotDefined(rule: "", table: "", version: .v2_5_1),
            .notAProfile, .unsupportedFormatVersion(2), .malformed(path: "", reason: ""), .unknownVersion(""),
            .fieldUnreadable(rule: "", value: ""), .ruleIncomplete(rule: "", missing: ""),
            .fieldNotDefined(rule: "", field: "", version: .v2_5_1),
        ]
        let load: (Data) throws(ConformanceProfileError) -> P = P.init(json:)
        #expect(throws: ConformanceProfileError.notAProfile) { try load(Data("{}".utf8)) }
        let profile = try make("lab", nil, [.v2_5_1], kinds.enumerated().map { rule("R\($0.offset)", $0.element, nil, .error, nil, nil, nil) })
        let read: (KeyPath<P, String>, KeyPath<P, String?>, KeyPath<P, [Version]>, KeyPath<P, [P.Rule]>) = (\.id, \.title, \.versions, \.rules)
        #expect(profile.rules.count == 8 && errors.count == 14)
        _ = read
    }

    @Test("#89: the validators that take profiles keep their signatures, beside the ones that do not")
    func validatorSignatures() {
        let plain: (ValidationOptions, HL7Locale) -> Validator = Validator.init(options:locale:)
        let layered: (ValidationOptions, HL7Locale, [ConformanceProfile]) -> Validator = Validator.init(options:locale:profiles:)
        let batchPlain: (ValidationOptions, HL7Locale) -> BatchValidator = BatchValidator.init(options:locale:)
        let batchLayered: (ValidationOptions, HL7Locale, [ConformanceProfile]) -> BatchValidator = BatchValidator.init(options:locale:profiles:)
        let read: (KeyPath<Validator, [ConformanceProfile]>, KeyPath<BatchValidator, [ConformanceProfile]>) = (\.profiles, \.profiles)
        #expect(plain(.default, .international).profiles.isEmpty && layered(.default, .international, []).profiles.isEmpty)
        #expect(batchPlain(.default, .international).profiles.isEmpty && batchLayered(.default, .international, []).profiles.isEmpty)
        _ = read
    }
}
