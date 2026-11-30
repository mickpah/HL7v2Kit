// LocaleFieldUsagePartsTests.swift
// The parts of a usage's source: its page, its section, and each statement's number, page and
// text as HL7AUSD-STD-OO-ADRM-2021.1 prints it (#60). Read from the PDF on 29 Nov 2026.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Locale field usage: the parts of its source")
struct LocaleFieldUsagePartsTests {
    static let au = HL7Locale.auLocalisation
    static let appendix5 = "Appendix 5 Conformance Statements (Normative)"

    @Test("An attribute table gives its segment and page, and no statement")
    func attributeTable() {
        for (segment, field, page) in [("MSH", 15, 37), ("PID", 3, 58), ("OBR", 26, 208), ("RXC", 7, 359)] {
            let read = Self.au.fieldUsage(segment: segment, field: field)
            #expect(read?.page == page, "\(segment)-\(field)")
            #expect(read?.section == "\(segment) attribute table", "\(segment)-\(field)")
            #expect(read?.statements == [], "\(segment)-\(field)")
        }
    }

    static func statement(_ id: String?, revision: Int? = nil, _ page: Int, _ text: String) -> LocaleFieldUsage.Statement {
        LocaleFieldUsage.Statement(id: id, revision: revision, page: page, text: text)
    }

    /// Each usage statement, in a message it applies to, with its text as printed.
    static let printed: [(fixture: String, path: String, section: String, statements: [LocaleFieldUsage.Statement])] = [
        ("au_orm_o01", "MSH-6", appendix5, [statement("HL7au:000001", 417,
            "Order addressing - Senders and receivers must ensure an order message is addressed using MSH-6 Receiving facility, as per rules in sub points of HD Datatype conformance heading HL7au:00044.2.")]),
        ("au_orm_o01", "MSH-15", appendix5, [statement("HL7au:00047.1", 463,
            "MSH-15 Accept acknowledgement type (ID) must be valued AL")]),
        ("au_orm_o01", "MSH-16", appendix5, [statement("HL7au:00047.2", 463,
            "MSH-16 Application acknowledgement type (ID) must be valued AL")]),
        ("au_orm_o01", "MSH-17", appendix5, [statement("HL7au:000041", revision: 2, 446,
            "The country of origin of the message must be specified in MSH-17 Country code. For Australian originators the value must be \"AUS\".")]),
        ("au_orm_o01", "MSH-19", appendix5, [statement("HL7au:000042", 447,
            "MSH-19 must be valued as \"en^English^ISO639\".")]),
        ("au_orm_o01", "PID-1", "PID attribute table", [statement(nil, 61,
            "PID-1 is mandatory in the Australian context. Variance to HL7 International.")]),
        // OBR-24's usage draws on two statements, each for one message: a result reads the first,
        // a referral the second.
        ("au_oru_r01_pathology", "OBR-24", appendix5, [statement("HL7au:000032", 443,
            "In the ORU message the field OBR-24 \"Diagnostic serv sect ID\" must be valued and must have values from HL7 table 0074 - diagnostic service section.")]),
        ("au_ref_i12", "OBR-24", appendix5, [statement("HL7au:000032.2", 444,
            "In the REF message the field OBR-24 \"Diagnostic serv sect ID\" must be valued and must have values from HL7 table 0074 - diagnostic service section appropriate for the content in the OBR/OBX group.")]),
    ]

    @Test("A statement gives its number, page and text, and the usage its section and first page")
    func statements() throws {
        for (fixture, text, section, statements) in Self.printed {
            let message = try LocaleFieldUsageTests.fixture(fixture)
            let read = Self.au.fieldUsage(at: try Path(text), in: message)
            #expect(read?.source == .conformanceStatement, "\(text)")
            #expect(read?.statements == statements, "\(text)")
            #expect(read?.page == statements.first?.page, "\(text)")
            #expect(read?.section == section, "\(text)")
        }
    }

    @Test("PRD-7 on the Intended Recipient of a referral is HL7au:00104.7.0 (r3), p. 472")
    func intendedRecipient() throws {
        let referral = try LocaleFieldUsageTests.fixture("au_ref_i12")
        let index = try #require(referral.segments.firstIndex {
            $0.segmentID == "PRD" && $0.field(1)?.repetitions.contains { $0.components.first?.subcomponents.first?.value == "IR" } == true
        })
        let occurrence = referral.segments[...index].filter { $0.segmentID == "PRD" }.count
        let read = Self.au.fieldUsage(at: Path(segmentID: "PRD", segmentIndex: occurrence, field: 7), in: referral)
        #expect(read?.source == .conformanceStatement)
        #expect(read?.statements == [Self.statement("HL7au:00104.7.0", revision: 3, 472,
            "PRD-7 must have at least 1 repeat (for providers receiving electronic communication specified by IR - Intended Recipient in PRD-1).")])
        #expect(read?.section == Self.appendix5)
    }

    @Test("Every usage statement of the profile carries its parts")
    func everyStatementHasParts() throws {
        let profile = try #require(Profile.load(for: .auLocalisation))
        let stated = profile.fieldOverrides.filter { $0.profileUsage != nil }
        #expect(stated.count == 17)
        for override in stated {
            let field = "\(override.segmentID)-\(override.fieldIndex)"
            guard let source = override.usageSource else {
                // One that enforces its attribute table's own code reads as the table (#65).
                #expect(Self.au.fieldUsage(segment: override.segmentID, field: override.fieldIndex)?.usage
                        == override.profileUsage, "\(field)")
                continue
            }
            #expect(!source.section.isEmpty && !source.statements.isEmpty, "\(field)")
        }
    }

    // The revision mark `citation` prints after `id`, such as 2 in "HL7au:000041 (r2) — ...". A
    // second number may be written without its prefix, as in "HL7au:000032 / 000032.2".
    static func mark(after id: String, in citation: String) -> Int? {
        let forms = id.hasPrefix("HL7au:") ? [id, String(id.dropFirst("HL7au:".count))] : [id]
        for form in forms {
            guard let range = citation.range(of: form + " (r") else { continue }
            let rest = citation[range.upperBound...]
            let digits = rest.prefix { $0.isNumber }
            if !digits.isEmpty, rest.dropFirst(digits.count).first == ")" { return Int(digits) }
        }
        return nil
    }

    @Test("Each statement's revision is the mark its citation prints after its number, and nil where none is (#64)")
    func revisions() throws {
        let profile = try #require(Profile.load(for: .auLocalisation))
        var revised: [String: Int] = [:]
        for override in profile.fieldOverrides where override.profileUsage != nil {
            let field = "\(override.segmentID)-\(override.fieldIndex)"
            let citation = try #require(override.specCitation, "\(field)")
            for statement in (override.usageSource?.statements ?? []).map(\.statement) {
                guard let id = statement.id else {
                    #expect(statement.revision == nil, "\(field)")
                    continue
                }
                #expect(!id.contains("(r"), "\(field) \(id)")
                #expect(statement.revision == Self.mark(after: id, in: citation), "\(field) \(id)")
                if let revision = statement.revision { revised[id] = revision }
            }
        }
        // Appendix 5 prints a mark on two of the nine statements the profile records (pp 446, 472).
        #expect(revised == ["HL7au:000041": 2, "HL7au:00104.7.0": 3])
        // The reader of the citation sees an unprefixed second number, and no mark on a longer one.
        #expect(Self.mark(after: "HL7au:000032.2", in: "HL7au:000032 / 000032.2 (r2) — x") == 2)
        #expect(Self.mark(after: "HL7au:000032", in: "HL7au:000032.2 (r2) — x") == nil)
    }

    @Test("A statement with no recorded parts gives none, and its key as the citation")
    func noParts() {
        let override = FieldOverride(segmentID: "ZZZ", fieldIndex: 1, profileUsage: .required)
        let read = LocaleFieldUsage(statedBy: override, usage: .required, locale: Self.au)
        #expect(read.citation == "au-adrm-2021:ZZZ-1")
        #expect(read.page == nil && read.section == nil && read.statements == [])
    }

    @Test("The ORU rule for OBR-24 cites the page HL7au:000032 is printed on, p. 443")
    func resultRuleCitesItsPage() throws {
        var result = try LocaleFieldUsageTests.fixture("au_oru_r01_pathology")
        try result.set("ZZZ", at: Path("OBR-24"))
        let issues = Validator(locale: .auLocalisation).validate(result).issues
            .filter { $0.message.contains("HL7au:000032 —") }
        #expect(!issues.isEmpty)
        #expect(issues.allSatisfy { $0.message.contains("Appendix 5 p. 443") && !$0.message.contains("p. 444") })
    }

    @Test("The citation string is unchanged")
    func citationUnchanged() throws {
        let result = try LocaleFieldUsageTests.fixture("au_oru_r01_pathology")
        #expect(Self.au.fieldUsage(at: try Path("OBR-24"), in: result)?.citation
                == "HL7au:000032 / 000032.2 — OBR-24 (Diagnostic Serv Sect ID) must be valued on Senders Results/Referrals; AU ADRM-2021 Appendix 5 p. 444")
    }
}
