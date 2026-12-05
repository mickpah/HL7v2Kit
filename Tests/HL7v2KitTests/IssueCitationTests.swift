// IssueCitationTests.swift
// #87: a finding's citation as data. P17-1: the type, the second initialiser, the AU citation strings read into
// their parts, and every AU finding carrying them. Synthetic messages and the fixtures, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("A finding's citation as data (#87)")
struct IssueCitationTests {
    static func au(_ rules: [String] = [], revision: Int? = nil, section: String? = nil, page: String? = nil,
                   summary: String? = nil) -> IssueCitation {
        IssueCitation(source: .adrm2021, rules: rules, revision: revision, section: section, page: page, summary: summary)
    }

    @Test("Each form of the AU citation strings is read into its parts", arguments: [
        ("HL7au:000041 (r2) — MSH-17 must be AUS; AU ADRM-2021 Appendix 5 p. 446",
         au(["HL7au:000041"], revision: 2, section: "Appendix 5", page: "446", summary: "MSH-17 must be AUS")),
        ("HL7au:000040.1/.2 (r2) — MSH-12.1 (Version ID) must be \"2.4\"",
         au(["HL7au:000040.1", "HL7au:000040.2"], revision: 2, section: "Appendix 5", page: "445",
            summary: "MSH-12.1 (Version ID) must be \"2.4\"")),
        ("HL7au:000024.2/.3/.4/.5 — MSH-2 must be ^~\\&; AU ADRM-2021 Appendix 5 p. 441",
         au(["HL7au:000024.2", "HL7au:000024.3", "HL7au:000024.4", "HL7au:000024.5"], section: "Appendix 5", page: "441",
            summary: "MSH-2 must be ^~\\&")),
        ("HL7au:000043.1 / 00044.2.1 (r2) — MSH-4 namespace",
         au(["HL7au:000043.1", "HL7au:00044.2.1"], revision: 2, section: "Appendix 5", page: "447", summary: "MSH-4 namespace")),
        // The page and revision of an Appendix 5 point are the extracted print's, whatever the string says.
        ("HL7au:00104.7.3.1 — words; AU ADRM-2021 Appendix 5 p. 472",
         au(["HL7au:00104.7.3.1"], section: "Appendix 5", page: "473", summary: "words")),
        ("HL7au:00048.3.1 — words", au(["HL7au:00048.3.1"], revision: 3, section: "Appendix 5", page: "464", summary: "words")),
        ("HL7au:000008 (r2) — words", au(["HL7au:000008"], section: "Appendix 5", page: "420", summary: "words")),
        // Two places named: the first is the citation's (ORC-12's own section, then OBR-16's).
        ("ADRM-prose:P-21 — ORC-12 (Ordering Provider) is required; AU ADRM-2021 §5.4.1.12 p. 296, §4.4.1.16 p. 223",
         au(["ADRM-prose:P-21"], section: "5.4.1.12", page: "296", summary: "ORC-12 (Ordering Provider) is required")),
        // A page inside the summary, or of a supporting table, is not the citation's.
        ("HL7au:000034.1 — the coding system (\"99ZZZ or L\", Table 0396 p. 144) the alternate; AU ADRM-2021 Appendix 5 p. 444",
         au(["HL7au:000034.1"], section: "Appendix 5", page: "444",
            summary: "the coding system (\"99ZZZ or L\", Table 0396 p. 144) the alternate")),
        ("HL7au:00044.7.3 — XCN-9 from the table; AU ADRM-2021 table p. 62",
         au(["HL7au:00044.7.3"], section: "Appendix 5", page: "455", summary: "XCN-9 from the table")),
        // An attribute table's length: no rule, the table's page, and no section from a quoted footnote.
        ("AU ADRM-2021 MSH attribute table p. 38, LEN 250; p. 39: \"consistent with the CWE length specified in section 3.6 CWE\"",
         au(page: "38")),
        ("AU ADRM-2021 OBX attribute table p. 235, LEN 16 MB; 16 MB = 16,777,216 (HL7au:000019, p. 439)", au(page: "235")),
        ("HL7au:000032 / 000032.2 — OBR-24 must be valued",
         au(["HL7au:000032", "HL7au:000032.2"], section: "Appendix 5", page: "443", summary: "OBR-24 must be valued")),
        ("ADRM-prose:P-2 — the DSP segment must not be used; AU ADRM-2021 §7.4.2 p. 363",
         au(["ADRM-prose:P-2"], section: "7.4.2", page: "363", summary: "the DSP segment must not be used")),
        ("ADRM-prose:P-3 — MSH-9 must be REF^I12^REF_I12 (§7.3.1.9 p. 326)",
         au(["ADRM-prose:P-3"], section: "7.3.1.9", page: "326", summary: "MSH-9 must be REF^I12^REF_I12 (§7.3.1.9 p. 326)")),
        ("AU ADRM-2021 MSH attribute table p. 37, LEN 250",
         au(page: "37")),
        ("auLocalisation:PID-3.4", au()),
    ])
    func forms(_ text: String, _ expected: IssueCitation) {
        #expect(IssueCitation.adrm2021(text) == expected, "\(text)")
    }

    @Test("A string read twice gives the same citation, and its extra rules are part of what is read")
    func readOnce() {
        let text = "HL7au:000041 (r2) — MSH-17 country code; AU ADRM-2021 Appendix 5 p. 446"
        let plain = IssueCitation.adrm2021(text)
        #expect(IssueCitation.adrm2021(text) == plain)
        let extra = IssueCitation.adrm2021(text, rules: ["HL7au:000001"])
        #expect(extra.rules == plain.rules + ["HL7au:000001"])
        #expect(IssueCitation.adrm2021(text, rules: ["HL7au:000001"]) == extra)
        #expect(IssueCitation.adrm2021(text) == plain)
    }

    @Test("A structure's citation with its rule: the rule, the section and the first page")
    func structureCitation() {
        let text = "HL7AUSD-STD-OO-ADRM-2021.1, section 7.2.1 Patient Referral Message Structure (REF_I12), pp 324 to 325."
        #expect(IssueCitation.adrm2021(text, rules: ["HL7au:00060.1"])
                == Self.au(["HL7au:00060.1"], section: "7.2.1", page: "324"))
    }

    // Every specCitation the loaded AU profile holds, by reflection.
    static func profileCitations() throws -> [String] {
        func collect(_ value: Any, into out: inout [String]) {
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle == .optional {
                if let child = mirror.children.first { collect(child.value, into: &out) }
                return
            }
            for child in mirror.children {
                if child.label?.hasSuffix("Citation") == true {   // specCitation, lengthCitation, timezoneRequiredCitation
                    if let text = child.value as? String { out.append(text) }
                    else if let text = child.value as? String?, let text { out.append(text) }
                } else if !(child.value is String) && !(child.value is Int) {
                    collect(child.value, into: &out)
                }
            }
        }
        var all: [String] = []
        collect(try #require(Profile.load(for: .auLocalisation)), into: &all)
        return all
    }

    // The identifiers at the head of a citation string (before its dash), expanded, as the test reads them.
    static func headIdentifiers(_ text: String) -> [String] {
        let head = text.components(separatedBy: " — ").first ?? text
        var ids: [String] = []
        let pattern = #"(HL7au:)([0-9][0-9.]*[0-9])((?:\s*/\s*(?:\.[0-9]+|[0-9][0-9.]*[0-9]))*)|(ADRM-prose:P-[0-9A-Za-z]+)"#
        let regex = try! NSRegularExpression(pattern: pattern)
        for match in regex.matches(in: head, range: NSRange(head.startIndex..., in: head)) {
            if let prose = Range(match.range(at: 4), in: head) { ids.append(String(head[prose])); continue }
            let base = String(head[Range(match.range(at: 2), in: head)!])
            ids.append("HL7au:" + base)
            let rest = String(head[Range(match.range(at: 3), in: head)!])
            for part in rest.split(separator: "/").map({ $0.trimmingCharacters(in: .whitespaces) }) where !part.isEmpty {
                ids.append("HL7au:" + (part.hasPrefix(".") ? String(base[..<base.lastIndex(of: ".")!]) + part : part))
            }
        }
        return ids
    }

    @Test("Every citation the AU profile holds is read with no part lost")
    func everyProfileCitation() throws {
        let all = try Self.profileCitations()
        #expect(all.count > 150)
        let page = try NSRegularExpression(pattern: #"(?<![A-Za-z])pp?\.?\s?\d{1,3}\b"#)
        let section = try NSRegularExpression(pattern: #"§\s?[0-9]|section [0-9]|Appendix [0-9]"#)
        let revision = try NSRegularExpression(pattern: #"\(r[0-9]+\)"#)
        for text in Set(all) {
            let citation = IssueCitation.adrm2021(text)
            let range = NSRange(text.startIndex..., in: text)
            let named = text.contains(" — ") || text.hasPrefix("HL7au:") || text.hasPrefix("ADRM-prose:")
            #expect(citation.rules == (named ? Self.headIdentifiers(text) : []), "\(text)")
            // The revision is the print's where a rule is an Appendix 5 point, else the string's mark.
            let points = citation.rules.flatMap { rule in HL7Locale.auLocalisation.conformancePoints.filter { $0.id == rule }.prefix(1) }
            if points.isEmpty {
                #expect((citation.revision != nil) == (revision.firstMatch(in: text, range: range) != nil), "\(text)")
            } else {
                #expect(citation.revision == points.compactMap(\.revision).first, "\(text)")
            }
            // A citation in Appendix 5 gives a page inside it (pp 416 to 474), or none.
            if citation.section == "Appendix 5", let page = citation.page {
                #expect((416...474).contains(Int(page) ?? 0), "\(text) gives p \(page)")
            }
            if !points.isEmpty, citation.section == "Appendix 5" { #expect(citation.page == points[0].page, "\(text)") }
            // A citation with no page of its own takes its point's (P17-4), so only the one direction holds.
            if page.firstMatch(in: text, range: range) != nil { #expect(citation.page != nil, "\(text)") }
            // A section mark is the citation's place when it opens the "AU ADRM-2021" clause, or the string has no
            // such clause; one further in (a quoted footnote, a second place) is not.
            let clause = text.range(of: "AU ADRM-2021 ").map { String(text[$0.upperBound...]) }
            let opens = clause.map { section.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0))?.range.location == 0 }
            if opens ?? (section.firstMatch(in: text, range: range) != nil) { #expect(citation.section != nil, "\(text)") }
            if opens == false, citation.rules.allSatisfy({ !$0.hasPrefix("HL7au:") }) { #expect(citation.section == nil, "\(text)") }
            if text.contains(" — ") { #expect(citation.summary?.isEmpty == false, "\(text)") }
        }
    }

    // The AU finding codes, and the rule string each carries.
    static func localeRule(_ issue: ValidationIssue) -> String? {
        switch issue.code {
        case .profileConstraintViolation(let rule), .profileMaximumExceeded(let rule): rule
        default: nil
        }
    }

    @Test("Every AU finding over the fixtures, whole and with segments dropped, carries its rules")
    func auFindingsOverFixtures() throws {
        var seen = 0
        for url in try FixtureCorpus.validFixtureURLs() where url.lastPathComponent.hasPrefix("au_") {
            let wire = try String(contentsOf: url, encoding: .utf8)
            for variant in [wire] + ["PID", "PV1", "OBX", "ORC"].map({ segment in
                wire.split(separator: "\r").filter { !$0.hasPrefix(segment) }.joined(separator: "\r") + "\r"
            }) {
                guard let message = try? Parser(locale: .auLocalisation).parse(variant) else { continue }
                for issue in Validator(locale: .auLocalisation).validate(message).issues {
                    guard let rule = Self.localeRule(issue) else { continue }
                    seen += 1
                    let citation = try #require(issue.citation, "\(issue.message)")
                    #expect(citation.source == .adrm2021, "\(issue.message)")
                    #expect(Set(Self.headIdentifiers(rule)).isSubset(of: Set(citation.rules)), "\(rule) \(citation.rules)")
                }
            }
        }
        #expect(seen > 0)
    }

    @Test("A profile rule, a composite rule, a structure rule and a cardinality rule each cite their point")
    func auPaths() throws {
        func cited(_ wire: String, _ rule: String) throws -> [IssueCitation?] {
            AUFixtureTests.hits(try AUFixtureTests.issues(wire), rule).map(\.citation)
        }
        let msh17 = "MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|||ORU^R01|MSG00001|P|2.5.1|||AL|NE|USA||en^English^ISO639\rPID|1||999999^^^HOSP^MR\r"
        #expect(try cited(msh17, "HL7au:000041").allSatisfy { $0?.rules.contains("HL7au:000041") == true && $0?.source == .adrm2021 })
        let composite = "MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|||ORU^R01|MSG00001|P|2.5.1\rOBR|1|PLACER123^HOSP^1.2.36.1.2001.1003.0.ABC^ISO|FILLER456^LAB^1.2.36.1.2001.1003.0.DEF^ISO|GLU^Glucose\r"
        #expect(try cited(composite, "HL7au:00044.4.1").contains { $0?.rules == ["HL7au:00044.4.1"] })
        let noPID = try AUFixtureTests.dropping(["PID", "PV1"], from: "au_oru_r01_radiology.hl7")
        let structure = try cited(noPID, "HL7au:00060.1")
        #expect(structure.count == 1)
        #expect(structure.first??.rules == ["HL7au:00060.1"] && structure.first??.section != nil && structure.first??.page != nil)
        let cardinality = try AUFixtureTests.issues(try AUFixtureTests.dropping(["OBX"], from: "au_oru_r01_radiology.hl7"))
            .filter { if case .segmentCardinalityBelowMinimum = $0.code { return true } else { return false } }
        #expect(!cardinality.isEmpty)
        #expect(cardinality.allSatisfy { $0.citation?.source == .adrm2021 && $0.citation?.rules.isEmpty == false })
    }

    @Test("An AU length cites the ADRM attribute table's page")
    func auLength() throws {
        let wire = "MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||ORU^R01|MSG00001|P|" + String(repeating: "2", count: 251) + "\rPID|1\r"
        let lengths = try AUFixtureTests.issues(wire).filter {
            if case .fieldLengthOutOfRange = $0.code { return $0.location.fieldIndex == 12 } else { return false }
        }
        #expect(lengths.first?.citation == Self.au(page: "37"), "\(lengths.map(\.message))")
    }

    @Test("The batch rules cite their points")
    func batchRules() throws {
        let message = "MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||ORU^R01|1|P|2.4\rPID|1\r"
        let wire = "FHS|^~\\&|LAB\rBHS|^~\\&|LAB\r" + message + "BTS|1\rBHS|^~\\&|LAB\r" + message + "BTS|1\rFTS|2\r"
        let report = BatchValidator(locale: .auLocalisation).validate(try BatchParser().parse(wire))
        let single = report.batchIssues.first { Self.localeRule($0)?.hasPrefix("ADRM-prose:P-7") == true }
        #expect(single?.citation == Self.au(["ADRM-prose:P-7"], section: "1", page: "19",
                                           summary: "in Australia only one Batch is supported per file"),
                "\(report.batchIssues.map(\.message))")
    }

    @Test("The existing initialiser gives no citation; the new one keeps it; equality and hashing include it")
    func initialisers() {
        let location = IssueLocation(segmentID: "PID", segmentIndex: 1)
        let plain = ValidationIssue(severity: .error, code: .segmentNotInVersionGrammar, location: location, message: "m")
        #expect(plain.citation == nil)
        let cited = ValidationIssue(severity: .error, code: .segmentNotInVersionGrammar, location: location, message: "m",
                                    citation: IssueCitation(source: .hl7(.v2_5_1), section: "2.5.2"))
        #expect(cited.citation?.section == "2.5.2")
        #expect(cited != plain)
        #expect(Set([cited, plain]).count == 2)
    }
}
