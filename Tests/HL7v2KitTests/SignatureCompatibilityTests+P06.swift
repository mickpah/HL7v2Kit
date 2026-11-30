// SignatureCompatibilityTests+P06.swift
// ADR-014 pins for the additions of 3.41.0. Changing any of them stops this file compiling.

import Testing
import HL7v2Kit

extension SignatureCompatibilityTests {
    @Test("#65: auMessagingService is a mutable Bool defaulting to false, not an init parameter")
    func messagingServiceSignature() {
        let assertion: WritableKeyPath<ValidationOptions, Bool> = \.auMessagingService
        _ = assertion
        #expect(ValidationOptions.default.auMessagingService == false)
    }
}
