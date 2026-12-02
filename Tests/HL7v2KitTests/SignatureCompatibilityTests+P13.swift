// SignatureCompatibilityTests+P13.swift
// ADR-014 pins for the additions of 3.48.0. Changing any of them stops this file compiling.

import Foundation
import Testing
import HL7v2Kit

extension SignatureCompatibilityTests {
    @Test("#79: Segment.wireText(field:repetition:encoding:trailingEmptyParts:) keeps its signature")
    func segmentTrailingEmptyPartsSignature() {
        let read: (Segment) -> (Int, Int?, EncodingCharacters, TrailingEmptyParts) -> String?
            = Segment.wireText(field:repetition:encoding:trailingEmptyParts:)
        _ = read
    }

    @Test("#78: CharacterEncoding.wideForm(of:) keeps its signature")
    func wideFormSignature() {
        let read: (Data) -> (encoding: CharacterEncoding, markLength: Int)? = CharacterEncoding.wideForm(of:)
        _ = read
    }
}
