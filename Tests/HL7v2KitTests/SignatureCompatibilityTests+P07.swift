// SignatureCompatibilityTests+P07.swift
// ADR-014 pins for the additions of 3.42.0. Changing any of them stops this file compiling.

import Foundation
import Testing
import HL7v2Kit

extension SignatureCompatibilityTests {
    @Test("#66: CharacterEncoding.decode(_:), encode(_:) and encodes(_:) keep their signatures")
    func characterEncodingConversionsSignature() {
        let decode: (CharacterEncoding) -> (Data) -> String? = CharacterEncoding.decode(_:)
        let encode: (CharacterEncoding) -> (String) -> Data? = CharacterEncoding.encode(_:)
        let encodes: (CharacterEncoding) -> (String) -> Bool = CharacterEncoding.encodes(_:)
        _ = (decode, encode, encodes)
    }
}
