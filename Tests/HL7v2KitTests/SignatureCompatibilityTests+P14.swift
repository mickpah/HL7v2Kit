// SignatureCompatibilityTests+P14.swift
// ADR-014 pins for the additions of 3.49.0. Changing any of them stops this file compiling.

import Foundation
import Testing
import HL7v2Kit

extension SignatureCompatibilityTests {
    @Test("#83: Anonymiser.init(key:replacingIdentifier:zSegmentGrammars:) keeps its signature")
    func anonymiserZSegmentGrammarsSignature() {
        let make: (UInt64, (@Sendable (Anonymiser.Identifier) -> String)?, [ZSegmentGrammar]) -> Anonymiser
            = Anonymiser.init(key:replacingIdentifier:zSegmentGrammars:)
        _ = make
    }
}
