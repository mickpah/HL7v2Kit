// SignatureCompatibilityTests+P12.swift
// ADR-014 pins for the additions of 3.47.0. Changing any of them stops this file compiling.

import Foundation
import Testing
import HL7v2Kit

extension SignatureCompatibilityTests {
    @Test("#73: the switching readings, options and types keep their signatures")
    func characterSetSwitchingSignatures() {
        let alternates: KeyPath<Message, [CharacterEncoding]> = \.alternateCharacterSets
        let scheme: KeyPath<Message, CharacterSetSwitching?> = \.characterSetSwitching
        let reject: WritableKeyPath<ParserOptions, Bool> = \.rejectCharacterSetFaults
        let read: (String) -> CharacterSetSwitching? = CharacterSetSwitching.init(mshField20:)
        let code: KeyPath<CharacterSetSwitching, String> = \.wireValue
        let parse: (CharacterSetFault, Int) -> ParseError = ParseError.characterSetFault
        let issue: (CharacterSetFault) -> IssueCode = IssueCode.characterSetFault
        let sets: [CharacterEncoding] = [.isoIR87, .isoIR159, .jisX0202]
        let faults: [CharacterSetFault] = [.notReturned, .undefinedCode, .undeclaredSet, .undeclaredScheme, .eightBitByte, .endsSwitched,
                                           .outsideTextType]
        _ = (alternates, scheme, reject, read, code, parse, issue, sets, faults)
    }

    @Test("#74: Message.wireText(at:trailingEmptyParts:) and TrailingEmptyParts keep their signatures")
    func trailingEmptyPartsSignatures() {
        let read: (Message) -> (Path, TrailingEmptyParts) -> String? = Message.wireText(at:trailingEmptyParts:)
        let cases: [TrailingEmptyParts] = [.kept, .omitted]
        _ = (read, cases)
    }
}
