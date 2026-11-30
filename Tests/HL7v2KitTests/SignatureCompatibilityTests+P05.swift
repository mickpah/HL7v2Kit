// SignatureCompatibilityTests+P05.swift
// ADR-014 pins for the additions of 3.40.0. Changing any of them stops this file compiling.

import Testing
import HL7v2Kit

extension SignatureCompatibilityTests {
    @Test("#64: LocaleFieldUsage.Statement.revision keeps its signature")
    func statementRevisionSignature() {
        let revision: KeyPath<LocaleFieldUsage.Statement, Int?> = \.revision
        _ = revision
    }
}
