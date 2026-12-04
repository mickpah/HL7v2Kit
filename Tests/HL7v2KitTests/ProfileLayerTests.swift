// ProfileLayerTests.swift
// #89, P18-1: the validator runs an ordered list of internal profiles: the locale's, then any further layers.
// A further layer adds its findings and removes none; it speaks for itself, not as the AU profile.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("The validator runs its profiles as ordered layers (#89)")
struct ProfileLayerTests {
    static let wire = "MSH|^~\\&|LAB|FAC|HOSPITAL|FAC|20260101||ORU^R01|MSG00001|P|2.4\rPID|1||123^^^HOSP^MR||DOE^JOHN\rOBR|1\rOBX|1|ST|A||x||||||Q\r"

    static func caller(_ id: String, _ overrides: [FieldOverride], cardinality: [String: [SegmentCardinalityRule]] = [:]) -> Profile {
        Profile(locale: .international, fieldOverrides: overrides, cardinalityExtensions: cardinality, callerID: id)
    }
    static let needsPID8 = FieldOverride(segmentID: "PID", fieldIndex: 8, profileUsage: .required, specCitation: "LAB-001")
    static let obx11 = FieldOverride(segmentID: "OBX", fieldIndex: 11, componentValueSets: [
        ComponentValueSet(component: 1, allowedValues: ["F", "C"], specCitation: "LAB-004"),
    ])

    static func issues(locale: HL7Locale = .international, layers: [Profile]) throws -> [ValidationIssue] {
        Validator(locale: locale, layers: layers).validate(try Parser(locale: locale).parse(wire)).issues
    }
    static func profileRules(_ issues: [ValidationIssue]) -> [String] {
        issues.compactMap { if case .profileConstraintViolation(let rule) = $0.code { rule } else { nil } }
    }

    @Test("With no further layer every finding is as it was, in both locales")
    func noLayerNoChange() throws {
        for locale in [HL7Locale.international, .auLocalisation] {
            let message = try Parser(locale: locale).parse(Self.wire)
            #expect(Validator(locale: locale, layers: []).validate(message).issues == Validator(locale: locale).validate(message).issues)
        }
    }

    @Test("A layer adds its findings after the locale's and removes none")
    func layerAdds() throws {
        for locale in [HL7Locale.international, .auLocalisation] {
            let before = try Self.issues(locale: locale, layers: [])
            let after = try Self.issues(locale: locale, layers: [Self.caller("lab", [Self.needsPID8, Self.obx11])])
            let added = after.filter { !before.contains($0) }
            #expect(before.allSatisfy(after.contains), "\(locale.rawValue)")
            #expect(Self.profileRules(added) == ["LAB-001", "LAB-004"], "\(added.map(\.message))")
        }
    }

    @Test("Layers run in the order given; the same rule in two layers fires once for each")
    func order() throws {
        let first = Self.caller("first", [Self.needsPID8])
        let second = Self.caller("second", [Self.needsPID8, Self.obx11])
        let found = try Self.issues(layers: [first, second]).filter { $0.location.segmentID == "PID" && $0.location.fieldIndex == 8 }
        #expect(found.map(\.citation?.source) == [.profile("first"), .profile("second")])
        #expect(try Self.profileRules(Self.issues(layers: [second, first])) == ["LAB-001", "LAB-001", "LAB-004"])
    }

    @Test("A layer speaks for itself: its message does not say AU, and its citation names the layer and the rule")
    func voice() throws {
        let found = try Self.issues(layers: [Self.caller("lab", [Self.needsPID8, Self.obx11])])
        let required = try #require(found.first { $0.code == .profileConstraintViolation(localeRule: "LAB-001") })
        #expect(required.message.hasPrefix("Profile rule violated at PID[1]-8"), "\(required.message)")
        #expect(!required.message.contains("AU"))
        #expect(required.citation == IssueCitation(source: .profile("lab"), rules: ["LAB-001"]))
        let valueSet = try #require(found.first { $0.code == .profileConstraintViolation(localeRule: "LAB-004") })
        #expect(valueSet.message.hasPrefix("Profile value-set rule violated at OBX[1]-11"), "\(valueSet.message)")
        #expect(valueSet.citation == IssueCitation(source: .profile("lab"), rules: ["LAB-004"]))
    }

    @Test("A rule with no identifier falls back to one in the layer's own namespace")
    func namespace() throws {
        let bare = FieldOverride(segmentID: "PID", fieldIndex: 8, profileUsage: .required)
        #expect(try Self.profileRules(Self.issues(layers: [Self.caller("lab", [bare])])) == ["lab:PID-8"])
    }

    @Test("A layer's cardinality rule is merged with the locale's and fires")
    func cardinality() throws {
        let rule = SegmentCardinalityRule(countedSegmentID: "OBX", scope: .messageWide, minCount: 2, predicate: "OBX-2 = ST",
                                          specCitation: "LAB-008")
        let found = try Self.issues(layers: [Self.caller("lab", [], cardinality: ["OBX": [rule]])])
        #expect(found.contains { if case .segmentCardinalityBelowMinimum = $0.code { true } else { false } }, "\(found.map(\.message))")
    }

    @Test("Under the AU locale the AU findings keep their wording and citations beside a layer's")
    func auUnchanged() throws {
        let au = try Self.issues(locale: .auLocalisation, layers: [])
        let both = try Self.issues(locale: .auLocalisation, layers: [Self.caller("lab", [Self.needsPID8])])
        #expect(!au.isEmpty && au.allSatisfy { issue in both.contains(issue) })
        #expect(both.filter { $0.citation?.source == .adrm2021 } == au.filter { $0.citation?.source == .adrm2021 })
    }
}
