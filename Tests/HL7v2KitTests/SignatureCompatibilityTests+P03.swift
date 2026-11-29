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

    @Test("#62: Segment.wireText(encoding:) and Segment.wireText(field:repetition:encoding:) keep their signatures")
    func segmentWireTextSignature() {
        let line: (Segment) -> (EncodingCharacters) -> String = Segment.wireText(encoding:)
        let part: (Segment) -> (Int, Int?, EncodingCharacters) -> String? = Segment.wireText(field:repetition:encoding:)
        _ = (line, part)
    }

    @Test("#58: HL7Table.rows and HL7Table.Row keep their signatures")
    func tableRowsSignature() {
        let rows: KeyPath<HL7Table, [HL7Table.Row]> = \.rows
        let pattern = HL7Table.CodePattern(code: "Zxx", description: "local", regex: "^Z[A-Z]{2}$")
        let cases: [HL7Table.Row] = [.value(HL7Table.Entry(code: "A", description: "a")), .pattern(pattern)]
        let sendable: any Sendable = Set(cases)
        _ = (rows, sendable)
    }

    @Test("#60: LocaleFieldUsage's parts and LocaleFieldUsage.Statement keep their signatures")
    func usagePartsSignature() {
        let page: KeyPath<LocaleFieldUsage, Int?> = \.page
        let section: KeyPath<LocaleFieldUsage, String?> = \.section
        let statements: KeyPath<LocaleFieldUsage, [LocaleFieldUsage.Statement]> = \.statements
        let id: KeyPath<LocaleFieldUsage.Statement, String?> = \.id
        let statementPage: KeyPath<LocaleFieldUsage.Statement, Int> = \.page
        let text: KeyPath<LocaleFieldUsage.Statement, String> = \.text
        let sendable: any Sendable = Set<LocaleFieldUsage.Statement>()
        _ = (page, section, statements, id, statementPage, text, sendable)
    }

    @Test("#57: DataTypeGrammarTable.effectiveDataType(in:field:repetition:version:) keeps its signature")
    func effectiveDataTypeSignature() {
        let read: (Segment, Int, Int, Version) -> String? = DataTypeGrammarTable.effectiveDataType(in:field:repetition:version:)
        _ = read
    }
}
