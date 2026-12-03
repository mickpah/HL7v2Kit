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

    @Test("#80: SourceMap.bytes(for:) and SourceMap.WriteError keep their signatures")
    func sourceMapBytesForSignature() {
        let write: (SourceMap) -> (String) throws(SourceMap.WriteError) -> Data = SourceMap.bytes(for:)
        let errors: [SourceMap.WriteError] = [.characterNotWritable(utf16Offset: 0), .unsupportedCharacterEncoding(declared: "")]
        _ = (write, errors)
    }
}
