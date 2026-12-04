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
}
