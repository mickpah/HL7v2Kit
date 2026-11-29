// TableRowOrderTests.swift
// HL7Table.rows: a table's value and pattern rows together, in printed order (#58).

import Testing
@testable import HL7v2Kit

@Suite("Table rows in printed order")
struct TableRowOrderTests {
    static func code(_ row: HL7Table.Row) -> String {
        switch row {
        case .value(let entry): entry.code
        case .pattern(let pattern): pattern.code
        }
    }

    /// The printed neighbours of NNxxx in each version's Table 0203, read from the PDFs
    /// (v2.3.1, v2.4 to v2.7.1 Appendix A; v2.8.2 to v2.9.1 Chapter 2C).
    @Test("Table 0203's NNxxx row stands at its printed place among the values", arguments: [
        (Version.v2_3_1, "NH", "NPI"), (.v2_4, "NI", "NPI"), (.v2_5_1, "NIIP", "NP"), (.v2_6, "NIIP", "NP"),
        (.v2_7_1, "NIIP", "NP"), (.v2_8_2, "NIIP", "NP"), (.v2_9, "NIIP", "NP"), (.v2_9_1, "NIIP", "NP"),
    ])
    func nationalPersonIdentifier(version: Version, before: String, after: String) throws {
        let table = try #require(HL7TableRegistry.table("0203", version: version))
        try Self.expect(table, holds: "NNxxx", between: before, and: after)
    }

    @Test("The localisation's Table 0203 prints NNxxx between NIIP and NOI (ADRM-2021 p. 306)")
    func localisedNationalPersonIdentifier() throws {
        let table = try #require(HL7TableRegistry.table("0203", locale: .auLocalisation))
        try Self.expect(table, holds: "NNxxx", between: "NIIP", and: "NOI")
    }

    static func expect(_ table: HL7Table, holds code: String, between before: String, and after: String) throws {
        let codes = table.rows.map(Self.code)
        let at = try #require(codes.firstIndex(of: code))
        #expect(at > 0 && codes[at - 1] == before)
        #expect(at + 1 < codes.count && codes[at + 1] == after)
        guard case .pattern = table.rows[at] else {
            Issue.record("\(code) is not a pattern row")
            return
        }
    }

    @Test("Table 0141 is its three range rows, in order")
    func rangeRows() throws {
        let table = try #require(HL7TableRegistry.table("0141", version: .v2_5_1))
        #expect(table.entries.isEmpty)
        #expect(table.rows.map(Self.code) == ["E1... E9", "O1 ... O9", "W1 ... W4"])
    }

    @Test("Every table's rows are its entries and its patterns, nothing more")
    func rowsAreEntriesAndPatterns() {
        let tables = Version.allCases.flatMap { HL7TableRegistry.tables(for: $0).values }
            + HL7TableRegistry.au_adrm_2021.values
        var withPatterns = 0
        for table in tables {
            let values = table.rows.compactMap { if case .value(let entry) = $0 { entry } else { nil } }
            let patterns = table.rows.compactMap { if case .pattern(let pattern) = $0 { pattern } else { nil } }
            #expect(values == table.entries, "\(table.number)")
            #expect(patterns.count == table.patterns.count && Set(patterns) == Set(table.patterns), "\(table.number)")
            if !table.patterns.isEmpty { withPatterns += 1 }
        }
        #expect(withPatterns == 19)   // 0141, 0203 and 0291 across the versions, and the localisation's 0203
    }

    @Test("A table built in code lists its patterns after its values")
    func builtInCode() {
        let a = HL7Table.Entry(code: "A", description: "a"), b = HL7Table.Entry(code: "B", description: "b")
        let p = HL7Table.CodePattern(code: "Zxx", description: "local", regex: "^Z[A-Z]{2}$")
        let table = HL7Table(number: "9999", name: "n", kind: .userDefined, entries: [a, b], patterns: [p])
        #expect(table.rows == [.value(a), .value(b), .pattern(p)])
        #expect(HL7Table(number: "9999", name: "n", kind: .hl7, entries: [a]).rows == [.value(a)])
    }
}
