// SignatureCompatibilityTests+P11.swift
// ADR-014 pins for the additions of 3.46.0. Changing any of them stops this file compiling.

import Foundation
import Testing
import HL7v2Kit

extension SignatureCompatibilityTests {
    @Test("#72: Path.withWildcards(segment:repetition:) keeps its signature")
    func pathWithWildcardsSignature() {
        let make: (Path) -> (Bool, Bool) throws(PathError) -> Path = Path.withWildcards(segment:repetition:)
        _ = make
    }
}
