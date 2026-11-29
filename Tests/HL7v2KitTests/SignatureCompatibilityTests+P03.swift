// SignatureCompatibilityTests+P03.swift
// ADR-014 pins for the additions of 3.38.0. Changing any of them stops this file compiling.

import Foundation
import Testing
import HL7v2Kit

extension SignatureCompatibilityTests {
    @Test("#61, #56: Parser.messageRanges(inCarried:options:) and CarriedTextOptions keep their signatures")
    func messageRangesOptionsSignature() {
        let ranges: (Data, CarriedTextOptions) -> [Range<Int>] = Parser.messageRanges(inCarried:options:)
        let options: CarriedTextOptions = [.framingBytesInValues, .indentedMessageStarts]
        let sendable: any Sendable = Set([options, CarriedTextOptions(rawValue: 0)])
        _ = (ranges, sendable)
    }
}
