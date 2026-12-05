// ConformanceProfile+Compile.swift
// #89: a caller's profile compiled into the validator's internal rule types, so the existing profile checks
// enforce it (no second evaluator). Each internal profile holds one override per field, so a profile whose rules
// meet on a field compiles to as many layers as rules meet there.

import Foundation

extension ConformanceProfile {
    /// The layers the validator runs for a message validated against `version`: none when the profile does not
    /// list it.
    func layers(for version: Version) -> [Profile] {
        let version = version.grammarVersion
        guard versions.contains(where: { $0.grammarVersion == version }) else { return [] }
        var citations: [String: IssueCitation] = [:]
        var severities: [String: IssueSeverity] = [:]
        var overrides: [[FieldOverride]] = []          // one list per layer
        var depth: [FieldReference: Int] = [:]         // the next free layer for a field
        var cardinality: [String: [SegmentCardinalityRule]] = [:]
        var lengths: [AddedLength] = []

        func place(_ field: FieldReference, _ make: (String, Int) -> FieldOverride) {
            let layer = depth[field, default: 0]
            depth[field] = layer + 1
            if overrides.count <= layer { overrides.append([]) }
            overrides[layer].append(make(field.segment, field.field))
        }

        for rule in rules {
            citations[rule.id] = IssueCitation(source: .profile(id), rules: [rule.id], section: rule.section,
                                               page: rule.page, summary: rule.summary)
            severities[rule.id] = rule.severity
            switch rule.kind {
            case .required(let field):
                place(field) { FieldOverride(segmentID: $0, fieldIndex: $1, profileUsage: .required, condition: rule.when, specCitation: rule.id) }
            case .prohibited(let field):
                place(field) {
                    FieldOverride(segmentID: $0, fieldIndex: $1, prohibitions: [
                        ProfileFieldProhibition(condition: rule.when ?? "", severity: rule.severity, specCitation: rule.id),
                    ])
                }
            case .requiredComponents(let field, let components):
                place(field) { FieldOverride(segmentID: $0, fieldIndex: $1, condition: rule.when, requiredComponents: components, specCitation: rule.id) }
            case .valueSet(let field, let component, let subcomponent, let values):
                place(field) {
                    FieldOverride(segmentID: $0, fieldIndex: $1, componentValueSets: [
                        ComponentValueSet(component: component ?? 1, subcomponent: subcomponent, allowedValues: values,
                                          condition: rule.when, constrainsField: component == nil, specCitation: rule.id),
                    ])
                }
            case .valueSetFromTable(let field, let component, let subcomponent, let number):
                guard let table = HL7TableRegistry.table(number, version: version) else { continue }   // checked at init
                place(field) {
                    FieldOverride(segmentID: $0, fieldIndex: $1, componentValueSets: [
                        ComponentValueSet(component: component ?? 1, subcomponent: subcomponent, allowedValues: table.codes,
                                          allowedPatterns: table.patterns, localTableExtension: number,
                                          condition: rule.when, constrainsField: component == nil, specCitation: rule.id),
                    ])
                }
            case .pattern(let field, let component, let prefix, let digits, let allowEmpty):
                place(field) {
                    FieldOverride(segmentID: $0, fieldIndex: $1, componentPatterns: [
                        ComponentPattern(component: component ?? 1, prefix: prefix, digitsAfterPrefix: digits,
                                         condition: rule.when, allowEmpty: allowEmpty, specCitation: rule.id),
                    ])
                }
            case .length(let field, let component, let max):
                lengths.append(AddedLength(segmentID: field.segment, fieldIndex: field.field, component: component, max: max,
                                           condition: rule.when, rule: rule.id))
            case .cardinality(let segment, let within, let matching, let min, let max):
                // The rule is anchored on the segment that heads its group, so it is checked where the group is.
                let (scope, anchor): (GroupScope, String) = switch within {
                case .message: (.messageWide, "MSH")
                case .orderGroup: (.orcObxGroup, "ORC")
                case .observationGroup: (.obrObxGroup, "OBR")
                }
                cardinality[anchor, default: []].append(SegmentCardinalityRule(
                    countedSegmentID: segment, scope: scope, minCount: min, maxCount: max,
                    predicate: matching ?? "", applicableWhen: rule.when, specCitation: rule.id, owner: id))
            }
        }
        if overrides.isEmpty { overrides = [[]] }
        return overrides.enumerated().map { index, layer in
            Profile(locale: .international, fieldOverrides: layer,
                    cardinalityExtensions: index == 0 ? cardinality : [:],
                    callerID: id, ruleCitations: citations, ruleSeverities: severities,
                    addedLengths: index == 0 ? lengths : [])
        }
    }
}
