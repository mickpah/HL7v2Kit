// Validator+LengthAndFormat.swift
// Field length (P6-6) and primitive value format (P6-7) checks, kept out of
// Validator.swift, which only calls them.

import Foundation

extension Validator {

    /// LEN check for one populated field (V231-C15). Pre-v2.7 maximum lengths
    /// apply to the whole occurrence; v2.7+ normative lengths apply only where
    /// the field's datatype is primitive (v2.8.2 §2.5.5.0: "Normative lengths are
    /// only specified for primitive data types"). A range printed against a
    /// composite field is registered, not enforced.
    ///
    /// Under a locale whose profile prints its own LEN for the field
    /// (`FieldOverride.length`, P12 S3-2: the AU ADRM-2021 variations from
    /// v2.4), that LEN is read instead, as a maximum, on a message of any
    /// version, as every other profile rule is (ruling G-AU1; on the
    /// messages it scopes, HL7au:000040.1 requires MSH-12.1 = 2.4).
    func checkFieldLength(
        _ grammar: FieldGrammar,
        field: Field,
        segmentID: String,
        version: Version,
        lengthVersion: Version? = nil,
        dataType: String,
        encoding: EncodingCharacters,
        location: IssueLocation,
        profile: Profile? = nil,
        issues: inout [ValidationIssue]
    ) {
        // P00 S4 fix: a caller's Z grammar reads its LEN cell in its own version; data types
        // stay in the message's version.
        let cellVersion = lengthVersion ?? version
        // MSH-1 (and the batch and file headers' field 1) is the field separator, not data.
        if ["MSH", "BHS", "FHS"].contains(segmentID), grammar.index == 1 { return }
        // v2.3 to v2.5.1 print BHS-2 as LEN 3, though it holds four encoding characters, so
        // it stays exempt there (limitations register). Elsewhere field 2 of MSH, BHS and
        // FHS is measured on its literal characters, so a truncation character on a version
        // printing LEN 4 is reported (P00 S1).
        if segmentID == "BHS", grammar.index == 2, grammar.length == "3" { return }
        let literalDelimiters = ["MSH", "BHS", "FHS"].contains(segmentID) && grammar.index == 2
        let profileLength = profile?.fieldOverrides.first {
            $0.segmentID == segmentID && $0.fieldIndex == grammar.index && $0.length != nil
        }
        let printed: String
        let rule: FieldLengthRule
        let source: String
        var auCitation: String?   // read into a citation only when a finding is reported
        if let profileLength, let length = profileLength.length,
           let parsed = FieldLengthRule.localised(length) {
            printed = length
            rule = parsed
            source = "the AU ADRM-2021 attribute table prints LEN \(length)"
                + (profileLength.lengthCitation.map { " (\($0))" } ?? "")
            auCitation = profileLength.lengthCitation ?? ""
        } else {
            guard let base = grammar.length,
                  let parsed = FieldLengthRule.parse(base, version: cellVersion) else { return }
            printed = base
            rule = parsed
            source = segmentID.hasPrefix("Z")
                ? "the supplied \(segmentID) grammar (v\(cellVersion.grammarVersion.rawValue)) prints LEN \(base)"
                : "the v\(version.grammarVersion.rawValue) attribute table prints LEN \(base)"
        }
        let severity: IssueSeverity?
        switch rule {
        case .maximum:
            severity = options.fieldLengthSeverity
        case .range, .oneOf:
            guard Self.fieldGrammar(segment: segmentID, field: grammar.index, dataType: dataType,
                                    version: version) == nil else { return }
            severity = options.normativeLengthSeverity
        }
        guard let severity else { return }
        // P6-13 / P6-14: content after the value of a primitive field is reported once, as
        // extraComponentsInPrimitiveField, and the length is that of the value a recipient
        // reads, but only while that report is at least as severe as this length rule; a
        // length rule the caller has made more binding is never hidden behind it. Otherwise,
        // and with that check off, the whole occurrence is measured as before.
        let limit = Self.rank(options.extraComponentsSeverity) >= Self.rank(severity)
            ? Self.primitiveComponentLimit(dataType, version: version) : nil
        for (offset, whole) in field.repetitions.enumerated() {
            var repetition = whole
            if let limit, !Self.extraPrimitiveContent(whole, limit: limit).isEmpty {
                repetition = Self.acceptedPrimitiveContent(whole, limit: limit)
            }
            let measured = literalDelimiters ? whole.stringValue?.count : Self.occupiedLength(repetition, encoding: encoding)
            guard let length = measured, !rule.admits(length) else { continue }
            let at = location.repetition(offset + 1)
            issues.append(ValidationIssue(
                severity: severity,
                code: .fieldLengthOutOfRange(length: printed, actual: length),
                location: at,
                message: "Field \(at.pathDescription) ('\(grammar.name)') repetition \(offset + 1) has length \(length); \(source)",
                citation: auCitation.map { IssueCitation.adrm2021($0) }
            ))
        }
    }

    /// The normative component lengths each grammar version prints (a range or a list),
    /// keyed by the printed cell and parsed once (S1-5: parsing each cell per component
    /// per field put the 5,000-segment ORU past its derived scaling limit). A version that
    /// prints maxima has no entry, since no component table enforces a maximum, so the
    /// check returns there before resolving a grammar.
    static let componentLengthRules: [Version: [String: FieldLengthRule]] = {
        var table: [Version: [String: FieldLengthRule]] = [:]
        for version in indexedGrammarVersions {
            var rules: [String: FieldLengthRule] = [:]
            let grammars = Array(DataTypeGrammarTable.grammars(for: version).values)
                + Array(DataTypeGrammarTable.fieldGrammars(for: version).values)
            for entry in grammars.flatMap(\.components) {
                guard let printed = entry.length, rules[printed] == nil,
                      let rule = FieldLengthRule.parse(printed, version: version) else { continue }
                if case .maximum = rule { continue }
                rules[printed] = rule
            }
            if !rules.isEmpty { table[version] = rules }
        }
        return table
    }()

    /// The grammar versions the component indexes are built over: every grammar
    /// version ``Version`` defines, once each, so a grammar version added later is
    /// indexed rather than silently skipped (S1-fix M2).
    static let indexedGrammarVersions: [Version] = Version.allCases.reduce(into: []) { versions, version in
        if !versions.contains(version.grammarVersion) { versions.append(version.grammarVersion) }
    }

    /// The grammar keys of each grammar version that print a checkable component length.
    static let componentLengthKeys: [Version: Set<String>] = grammarKeys { entry, version in
        entry.length.flatMap { componentLengthRules[version]?[$0] } != nil
    }

    /// For each grammar version, the keys of its grammars (the datatype name, or `SEG-n`
    /// for a field-local grammar) with at least one component `relevant` selects, or one
    /// composite component whose own type's grammar has a component it selects (a
    /// subcomponent, S1-fix I1). A component pass checks
    /// ``mayResolve(into:segment:field:dataType:version:)`` first, so a field whose
    /// grammar has nothing to check costs one set lookup (S1-5).
    static func grammarKeys(_ relevant: (ComponentGrammar, Version) -> Bool) -> [Version: Set<String>] {
        var table: [Version: Set<String>] = [:]
        for version in indexedGrammarVersions {
            let grammars = DataTypeGrammarTable.grammars(for: version).merging(
                DataTypeGrammarTable.fieldGrammars(for: version)) { own, _ in own }
            let keys = grammars.filter {
                $0.value.components.contains { entry in
                    relevant(entry, version)
                        || componentGrammar(entry.dataType, version: version)?.components
                            .contains { relevant($0, version) } == true
                }
            }.keys
            if !keys.isEmpty { table[version] = Set(keys) }
        }
        return table
    }

    /// Whether field `field` of `segment`, typed `dataType`, can resolve through
    /// ``fieldGrammar(segment:field:dataType:version:)`` to a grammar whose key is in
    /// `keys`: its field-local grammar where one is printed, else its datatype's.
    static func mayResolve(into keys: Set<String>, segment: String, field: Int?, dataType: String,
                           version: Version) -> Bool {
        let locals = DataTypeGrammarTable.fieldGrammars(for: version)
        if !locals.isEmpty, let field, locals["\(segment)-\(field)"] != nil {
            return keys.contains("\(segment)-\(field)")
        }
        return keys.contains(dataType)
    }

    /// Normative length of each primitive component of a composite field (S1-1,
    /// register section G), and of each primitive subcomponent of a composite component
    /// (S1-fix I1). v2.7.1 and v2.8.2 print `m..n` or `x,y,z` on components as well as
    /// fields ("they may also be specified on the components and/or fields where the
    /// data type is used ... If not specified, then the information specified on the
    /// data type itself, if present, applies where the data type is used", section
    /// 2.5.5.4) and conformant messages lie within them (section 2.5.5.0). A component
    /// table therefore binds wherever its type is used, as a subcomponent too: HD.3
    /// (`1..6`) inside CX.4 is checked at `CX.4.3`, resolved through the component's
    /// datatype on the same version. Only those two forms are read, through
    /// ``FieldLengthRule/parse(_:version:)``; a pre-v2.7 component cell is a maximum
    /// no component table enforces, and conformance lengths are not limits. A
    /// component is measured as ``checkFieldLength`` measures a field
    /// (``occupiedLength(_:encoding:)``), reduced to the subcomponents its datatype
    /// admits while the extra-content report is at least as severe; a subcomponent is
    /// one value, measured the same way. Every printed normative length sits on a
    /// primitive (2.5.5.4: "Minimum and maximum lengths are not assigned for composite
    /// data types"), so a composite component is never measured whole and an item is
    /// reported at one level only. The printed cells are parsed once, in
    /// ``componentLengthRules``.
    func checkComponentLength(
        field: Field,
        version: Version,
        dataType: String,
        encoding: EncodingCharacters,
        location: IssueLocation,
        issues: inout [ValidationIssue]
    ) {
        let grammarVersion = version.grammarVersion
        guard let severity = options.normativeLengthSeverity,
              let rules = Self.componentLengthRules[grammarVersion],
              let keys = Self.componentLengthKeys[grammarVersion],
              Self.mayResolve(into: keys, segment: location.segmentID, field: location.fieldIndex,
                              dataType: dataType, version: grammarVersion),
              let composite = Self.fieldGrammar(segment: location.segmentID, field: location.fieldIndex,
                                                dataType: dataType, version: grammarVersion) else { return }
        let reduce = Self.rank(options.extraComponentsSeverity) >= Self.rank(severity)
        func report(_ printed: String, _ length: Int, component: Int, subcomponent: Int?, repetition: Int,
                    _ text: String) {
            let at = IssueLocation(segmentID: location.segmentID, segmentIndex: location.segmentIndex,
                                   fieldIndex: location.fieldIndex, repetitionIndex: repetition,
                                   componentIndex: component, subcomponentIndex: subcomponent)
            issues.append(ValidationIssue(
                severity: severity,
                code: .componentLengthOutOfRange(length: printed, actual: length),
                location: at,
                message: (subcomponent == nil ? "Component " : "Subcomponent ") + "\(at.pathDescription) " + text
            ))
        }
        for entry in composite.components {
            guard let subcomponentLimit = Self.subcomponentLimit(
                componentType: entry.dataType, component: entry.index, fieldType: dataType,
                segmentID: location.segmentID, fieldIndex: location.fieldIndex, version: grammarVersion
            ) else {
                // A composite component: its own type's table binds its subcomponents.
                guard let inner = Self.componentGrammar(entry.dataType, version: grammarVersion) else { continue }
                for sub in inner.components {
                    guard let printed = sub.length, let rule = rules[printed],
                          Self.primitiveComponentLimit(sub.dataType, version: grammarVersion) != nil else { continue }
                    for (offset, repetition) in field.repetitions.enumerated()
                    where repetition.components.count >= entry.index {
                        let parts = repetition.components[entry.index - 1].subcomponents
                        guard parts.count >= sub.index,
                              let length = Self.occupiedLength(parts[(sub.index - 1)..<sub.index], encoding: encoding),
                              !rule.admits(length) else { continue }
                        report(printed, length, component: entry.index, subcomponent: sub.index,
                               repetition: offset + 1,
                               "('\(sub.name)') of component \(entry.index) ('\(entry.name)') repetition \(offset + 1) "
                                   + "has length \(length); the v\(grammarVersion.rawValue) \(inner.dataType) "
                                   + "component table prints LEN \(printed)")
                    }
                }
                continue
            }
            guard let printed = entry.length, let rule = rules[printed] else { continue }
            for (offset, repetition) in field.repetitions.enumerated()
            where repetition.components.count >= entry.index {
                var parts = repetition.components[entry.index - 1].subcomponents[...]
                // As checkFieldLength: set aside only content the extra-content check reports.
                if reduce, parts.dropFirst(subcomponentLimit).contains(where: { !$0.value.isEmpty }) {
                    parts = parts.prefix(subcomponentLimit)
                }
                guard let length = Self.occupiedLength(parts, encoding: encoding),
                      !rule.admits(length) else { continue }
                report(printed, length, component: entry.index, subcomponent: nil, repetition: offset + 1,
                       "('\(entry.name)') repetition \(offset + 1) has length \(length); the "
                           + "v\(grammarVersion.rawValue) \(composite.dataType) component table prints LEN \(printed)")
            }
        }
    }

    /// Severity order for comparing two settings: error > warning > info > off (`nil`).
    static func rank(_ severity: IssueSeverity?) -> Int {
        switch severity {
        case .error: return 3
        case .warning: return 2
        case .info: return 1
        case nil: return 0
        }
    }

    /// Characters one repetition occupies: every subcomponent value, measured in
    /// its encoded form, plus the component and subcomponent separators between
    /// them (v2.3.1 section 2.6.2; v2.5.1 section 2.5.3.2). Inside an escape
    /// sequence every character between the opening and closing escape character
    /// counts, the escape characters themselves do not: `\F\` is 1, `\.br\` 3,
    /// `\X0D0A\` 5 (v2.8.2 section 2.7, "This applies to all the escape
    /// sequences, including the formatting ones"; the pre-v2.7 texts say nothing
    /// on escapes and length, so the v2.8.2 rule applies to every version).
    /// Measured on the wire form (`EscapeSequences.wireForm`): a parsed value as it was
    /// written, so a non-canonical `\X41\` counts 3 (#13); a value built in code on its
    /// encoding. `nil` for an empty
    /// repetition or the HL7 null `""`, which has no length (v2.8.2 section
    /// 2.5.5.0 note); a `""` subcomponent inside a composite has no length itself. A
    /// separator before trailing empty parts does not count: they are not present,
    /// and `F^` is the same value as `F` (v2.3 CH02 2.10 b) 5) iv) and 6); #71). The
    /// HL7 null is present, as ``Repetition/stringValue`` reads it, so `F^""` is 2.
    static func occupiedLength(_ repetition: Repetition, encoding: EncodingCharacters) -> Int? {
        let parts = repetition.components.map { presentParts($0.subcomponents[...], encoding: encoding) }
        guard let last = parts.lastIndex(where: { $0 != nil }) else { return nil }
        let characters = parts[...last].reduce(0) { $0 + ($1?.characters ?? 0) }
        guard characters > 0 else { return nil }
        return characters + last + parts[...last].reduce(0) { $0 + ($1?.separators ?? 0) }
    }

    /// ``occupiedLength(_:encoding:)`` of one component holding `subcomponents` (a whole
    /// component, its admitted prefix, or a single subcomponent), without building a
    /// repetition: their characters plus the subcomponent separators between them, none
    /// before trailing empty subcomponents.
    static func occupiedLength(_ subcomponents: ArraySlice<Subcomponent>, encoding: EncodingCharacters) -> Int? {
        guard let parts = presentParts(subcomponents, encoding: encoding), parts.characters > 0 else { return nil }
        return parts.characters + parts.separators
    }

    // The characters of the subcomponents up to the last present one (a value, the HL7 null
    // included), and the separators between them; nil when none is present.
    private static func presentParts(_ subcomponents: ArraySlice<Subcomponent>,
                                     encoding: EncodingCharacters) -> (characters: Int, separators: Int)? {
        guard let last = subcomponents.lastIndex(where: { !$0.value.isEmpty }) else { return nil }
        let kept = subcomponents[...last]
        return (kept.reduce(0) { $0 + encodedLength($1, encoding: encoding) }, kept.count - 1)
    }

    /// Characters one value occupies on the wire, escape characters not counted; 0 for the
    /// HL7 null `""`. Read from the wire form, so a parsed value counts as written (#13).
    static func encodedLength(_ subcomponent: Subcomponent, encoding: EncodingCharacters) -> Int {
        let value = subcomponent.value
        if value.isEmpty || value == "\"\"" { return 0 }
        let escape = encoding.escapeCharacter
        return EscapeSequences.wireForm(of: subcomponent, encoding: encoding)
            .reduce(0) { $1.isDelimiter(escape) ? $0 : $0 + 1 }
    }

    /// Lexical format of populated primitive values (V251-C10, PrimitiveFormat).
    /// Where `dataType` has a component grammar on the version
    /// (``fieldGrammar(segment:field:dataType:version:)``, which keeps a primitive primitive
    /// and gives a pre-v2.5 `CM` field the components its definition prints), each component
    /// whose grammar datatype has a rule is checked, and a composite component is
    /// descended one level into its subcomponents, as the component code-table
    /// check does (TS.1 is DTM on v2.5.1). Otherwise a datatype with a rule is
    /// checked on the value a recipient reads, the first subcomponent of the
    /// first component (``primitiveValue(_:)``; v2.5.1 and v2.8.2 section 2.6.2
    /// a): a primitive, including TS on v2.3 to v2.4, whose Format-line grammar
    /// prints no datatype codes and whose second component is the degree of
    /// precision (P5-2). Empty values and
    /// the HL7 null `""` carry no value to check.
    func checkValueFormat(
        dataType: String,
        field: Field,
        version: Version,
        location: IssueLocation,
        issues: inout [ValidationIssue]
    ) {
        guard let severity = options.valueFormatSeverity else { return }
        let grammarVersion = version.grammarVersion
        func report(_ value: String?, as type: String, component: Int?, subcomponent: Int?, repetition: Int) {
            guard let value, !value.isEmpty, value != "\"\"",
                  PrimitiveFormat.isValid(value, dataType: type, version: version) == false else { return }
            let at = IssueLocation(segmentID: location.segmentID, segmentIndex: location.segmentIndex,
                                   fieldIndex: location.fieldIndex, componentIndex: component,
                                   subcomponentIndex: subcomponent).repetition(repetition)
            issues.append(ValidationIssue(
                severity: severity,
                code: .valueFormatInvalid(dataType: type),
                location: at,
                message: "\(at.pathDescription) repetition \(repetition) value \(options.quoted(value)) does not match the v\(grammarVersion.rawValue) \(type) format"
            ))
        }
        for (offset, repetition) in field.repetitions.enumerated() {
            let n = offset + 1
            guard let grammar = Self.fieldGrammar(segment: location.segmentID, field: location.fieldIndex,
                                                  dataType: dataType, version: grammarVersion) else {
                if PrimitiveFormat.checkedTypes.contains(dataType) {
                    report(Self.primitiveValue(repetition), as: dataType, component: nil, subcomponent: nil, repetition: n)
                }
                continue
            }
            for entry in grammar.components where repetition.components.count >= entry.index {
                let component = repetition.components[entry.index - 1]
                if let nested = Self.componentGrammar(entry.dataType, version: grammarVersion) {
                    for inner in nested.components
                    where component.subcomponents.count >= inner.index
                        && PrimitiveFormat.checkedTypes.contains(inner.dataType) {
                        report(component.subcomponents[inner.index - 1].value, as: inner.dataType,
                               component: entry.index, subcomponent: inner.index, repetition: n)
                    }
                } else if PrimitiveFormat.checkedTypes.contains(entry.dataType) {
                    report(component.subcomponents.first?.value, as: entry.dataType,
                           component: entry.index, subcomponent: nil, repetition: n)
                }
            }
        }
    }
}
