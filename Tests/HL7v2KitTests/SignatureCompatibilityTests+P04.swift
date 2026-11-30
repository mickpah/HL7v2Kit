// SignatureCompatibilityTests+P04.swift
// ADR-014 pins for the additions of 3.39.0. Changing any of them stops this file compiling.

import Foundation
import Testing
import HL7v2Kit

extension SignatureCompatibilityTests {
    @Test("#63: SegmentTerminator and Message.segmentTerminators keep their signatures")
    func segmentTerminatorsSignature() {
        let read: KeyPath<Message, [SegmentTerminator]> = \.segmentTerminators
        let cases: [SegmentTerminator] = [.carriageReturn, .lineFeed, .carriageReturnLineFeed]
        let raw: [String] = cases.map(\.rawValue)
        let sendable: any Sendable = Set(SegmentTerminator.allCases)
        _ = (read, raw, sendable)
    }

    @Test("#63: Message.serialize(keepingSegmentTerminators:) keeps its signature")
    func serializeKeepingSignature() {
        let write: (Message) -> (Bool) -> Data = Message.serialize(keepingSegmentTerminators:)
        _ = write
    }
}
