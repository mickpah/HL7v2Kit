// SignatureCompatibilityTests+P15.swift
// ADR-014 pins for the additions of 3.50.0. Changing any of them stops this file compiling.

import Foundation
import Testing
import HL7v2Kit

extension SignatureCompatibilityTests {
    @Test("#82, #84: Message.serialize(keepingBytesOf:) keeps its signature")
    func serializeKeepingBytesOfSignature() {
        let write: (Message) -> (SourceMap) -> Data = Message.serialize(keepingBytesOf:)
        _ = write
    }
}
