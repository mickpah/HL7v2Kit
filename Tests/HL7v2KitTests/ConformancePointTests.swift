// ConformancePointTests.swift
// #88, P17-4: the AU conformance points as data, and the join between an AU finding's rules and the points.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("A localisation's conformance points as data (#88)")
struct ConformancePointTests {
    static let points = HL7Locale.auLocalisation.conformancePoints

    @Test("The international locale has none; the AU locale has Appendix 5's 263, by status")
    func counts() {
        #expect(HL7Locale.international.conformancePoints.isEmpty)
        #expect(Self.points.count == 263)
        let byStatus = Dictionary(grouping: Self.points, by: \.status).mapValues(\.count)
        #expect(byStatus == [.enforced: 80, .partlyEnforced: 16, .enforcedByBase: 9, .registered: 5, .withdrawn: 3,
                             .receiverBehaviour: 74, .outOfScope: 76])
    }

    @Test("Every point has an identifier, an Appendix 5 page and a scope; a partial or out-of-scope point says why")
    func parts() {
        for point in Self.points {
            #expect(point.id.hasPrefix("HL7au:") && !point.id.contains("("), "\(point.id)")
            #expect((417...474).contains(Int(point.page) ?? 0), "\(point.id) \(point.page)")
            if point.status != .withdrawn {
                #expect(point.appliesTo != nil && !point.messageTypes.isEmpty, "\(point.id)")
            }
            if point.status == .partlyEnforced || point.status == .outOfScope || point.status == .enforcedByBase {
                #expect(point.note?.isEmpty == false, "\(point.id)")
            }
            if point.status == .receiverBehaviour { #expect(point.appliesTo != .senders, "\(point.id)") }
        }
    }

    @Test("Spot values against the print")
    func spot() throws {
        let msh17 = try #require(Self.points.first { $0.id == "HL7au:000041" })
        #expect(msh17.revision == 2 && msh17.page == "446" && msh17.status == .enforced && msh17.appliesTo == .senders)
        let prd7 = try #require(Self.points.first { $0.id == "HL7au:00104.7.0" })
        #expect(prd7.revision == 3 && prd7.page == "472" && prd7.messageTypes == [.referrals])
        // Two rows share one identifier.
        #expect(Self.points.filter { $0.id == "HL7au:00044.3.4" }.map(\.status) == [.enforced, .outOfScope])
    }

    // Every HL7au identifier a finding's citation can carry: the loaded profile's, and the literals in the
    // validator's own sources (rules enforced outside the profile).
    static func citedRules() throws -> Set<String> {
        var rules = Set(try IssueCitationTests.profileCitations().flatMap { IssueCitation.adrm2021($0).rules })
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/HL7v2Kit")
        let literal = try NSRegularExpression(pattern: #""(HL7au:[^"]*)""#)
        let files = ["Validation", "Structures"].flatMap { directory in
            (FileManager.default.enumerator(at: sources.appendingPathComponent(directory), includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "swift" }
        }
        #expect(files.count > 20)
        for file in files {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                let text = String(line)
                for match in literal.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    rules.formUnion(IssueCitation.adrm2021(String(text[Range(match.range(at: 1), in: text)!])).rules)
                }
            }
        }
        return rules.filter { $0.hasPrefix("HL7au:") && !$0.contains("\\(") }
    }

    // The join's two exceptions, each with its reason.
    // A rule that names a point the package does not enforce: the AU OBX-5 length's citation names HL7au:000019
    // (a transport size limit, out of scope) as the print that gives "16 MB" its figure, not as the rule enforced.
    static let supportingOnly: Set<String> = ["HL7au:000019"]
    // A partly enforced point no finding names: HL7au:000022.1's acknowledgement half is enforced by running the
    // per-message rules HL7au:00047.1 and 00047.2 on every batched message, and those findings name their own points.
    static let enforcedThroughOtherRules: Set<String> = ["HL7au:000022.1"]

    @Test("Every rule a finding can name is a point, or a heading with points under it; none is withdrawn or a receiver's")
    func rulesAreaPoints() throws {
        let rules = try Self.citedRules()
        #expect(rules.count > 90)
        #expect(Self.supportingOnly.isSubset(of: rules))
        for rule in rules.subtracting(Self.supportingOnly).sorted() {
            let named = Self.points.filter { $0.id == rule }
            let under = Self.points.filter { $0.id.hasPrefix(rule + ".") }
            #expect(!named.isEmpty || !under.isEmpty, "\(rule) names no point")
            #expect(!named.contains { $0.status == .withdrawn }, "\(rule) is withdrawn")
            if !named.isEmpty {
                #expect(named.contains { [.enforced, .partlyEnforced, .enforcedByBase].contains($0.status) }, "\(rule) \(named.map(\.status))")
            }
        }
    }

    @Test("Every enforced or partly enforced point is named by a rule, itself or through its heading")
    func pointsAreCited() throws {
        let rules = try Self.citedRules()
        for point in Self.points where Self.enforcedThroughOtherRules.contains(point.id) {
            #expect(point.status == .partlyEnforced && !rules.contains(point.id), "\(point.id): the exception no longer holds")
        }
        for point in Self.points where (point.status == .enforced || point.status == .partlyEnforced)
            && !Self.enforcedThroughOtherRules.contains(point.id) {
            #expect(rules.contains { point.id == $0 || point.id.hasPrefix($0 + ".") }, "\(point.id) is \(point.status) but no rule names it")
        }
    }

    @Test("An AU finding whose rule names no page takes its point's Appendix 5 page")
    func pagesFromPoints() throws {
        #expect(IssueCitation.adrm2021("HL7au:000040.1/.2 (r2) — MSH-12.1 (Version ID) must be \"2.4\"").page
                == Self.points.first { $0.id == "HL7au:000040.1" }?.page)
        #expect(IssueCitation.adrm2021("HL7au:000041 (r2) — MSH-17 must be AUS; AU ADRM-2021 Appendix 5 p. 446").page == "446")
        #expect(IssueCitation.adrm2021("ADRM-prose:P-9 — words").page == nil)
        // Every Appendix 5 citation the profile holds that names a point now has a page.
        for text in Set(try IssueCitationTests.profileCitations()) {
            let citation = IssueCitation.adrm2021(text)
            if citation.section == "Appendix 5", citation.rules.contains(where: { rule in Self.points.contains { $0.id == rule } }) {
                #expect(citation.page != nil, "\(text)")
            }
        }
    }
}
