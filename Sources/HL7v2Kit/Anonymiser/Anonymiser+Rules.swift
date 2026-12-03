// Anonymiser+Rules.swift
// How each covered field is replaced. The coverage itself is in Anonymiser+Coverage.swift.

extension Anonymiser {
    /// True under a caller's key; false under the tool's rule.
    var keyed: Bool {
        if case .keyed = source { true } else { false }
    }

    /// Component `k` (0-based) of `repetition`, its first subcomponent; nil when empty or absent.
    static func value(_ repetition: Repetition, _ k: Int) -> String? {
        guard repetition.components.indices.contains(k),
              let value = repetition.components[k].subcomponents.first?.value, !value.isEmpty else { return nil }
        return value
    }

    /// Each repetition of field `index` mapped by `transform`, when the field is populated.
    func redactEach(_ fields: inout [Field], _ index: Int, _ transform: (Repetition) -> Repetition) {
        guard fields.indices.contains(index), isPopulated(fields[index]) else { return }
        fields[index] = Field(repetitions: fields[index].repetitions.map(transform))
    }

    /// A component as text: its subcomponents joined by `&`, whatever the message's delimiters.
    static func text(_ component: Component) -> String {
        component.subcomponents.map(\.value).joined(separator: "&")
    }

    /// A repetition as text: its components joined by `^`.
    static func text(_ repetition: Repetition) -> String {
        repetition.components.map(text).joined(separator: "^")
    }

    /// True when any subcomponent holds a value: an empty field (`||`) is one empty subcomponent.
    func isPopulated(_ field: Field) -> Bool {
        field.repetitions.contains { $0.components.contains { $0.subcomponents.contains { !$0.value.isEmpty } } }
    }

    /// Field `index` set to `field`, when the segment has it.
    func replace(_ fields: inout [Field], _ index: Int, with field: Field) {
        if fields.indices.contains(index) { fields[index] = field }
    }

    /// MSH-3 to MSH-6, the sending and receiving applications and facilities. Under a key only
    /// a populated one is replaced, and only its namespace ID.
    func replaceFacilities(_ fields: inout [Field]) {
        for (slot, index) in (3...6).enumerated() where fields.indices.contains(index) {
            let original = fields[index]
            if keyed, !isPopulated(original) { continue }
            let pick = source.pick("facility", original.first.map(Self.text) ?? "", slot: slot)
            let facility = syntheticFacility(salt: pick.salt, slot: pick.slot)
            fields[index] = keyed ? Field(repetitions: original.repetitions.map { setting($0, [0: facility]) })
                                  : .scalar(facility)
        }
    }

    /// OBX-5 when it holds text (TX, FT, ST) or encapsulated data (ED); a number, code or date
    /// is kept. Under a key each repetition is replaced, and an ED keeps its type and encoding,
    /// its data becoming `[REDACTED]` (Base64-encoded when ED-4 says Base64). An OBX-2 that reads
    /// as no type (absent, empty, the HL7 null `""`, or structured) fails closed: a populated
    /// OBX-5 is redacted as text.
    func redactObservationValue(_ fields: inout [Field], valueType: String?) {
        guard let valueType, !valueType.isEmpty, valueType != "\"\"" else {
            guard fields.indices.contains(5), isPopulated(fields[5]) else { return }
            return redactObservationValue(&fields, valueType: "TX")
        }
        guard ["TX", "FT", "ST", "ED"].contains(valueType.uppercased()) else { return }
        guard keyed else { return replace(&fields, 5, with: .scalar("[REDACTED]")) }
        redactEach(&fields, 5) { repetition in
            valueType.uppercased() == "ED"
                ? setting(repetition, [4: Self.value(repetition, 3) == "Base64" ? "W1JFREFDVEVEXQ==" : "[REDACTED]"])
                : .scalar("[REDACTED]")
        }
    }

    /// MFE-4 or MFA-5, a master file's key, repetition by repetition: the rule of the identifying type MFE-5 or MFA-6
    /// names, or in a staff or practitioner file (MFI-1 `STF` or `PRA`) a coded key's when the type is coded or unnamed;
    /// kept otherwise (#83; owner, 3 Dec).
    func replaceMasterFileKey(_ fields: inout [Field], at index: Int, in segment: Segment, version: Version, staffFile: Bool) {
        guard fields.indices.contains(index) else { return }
        fields[index] = Field(repetitions: fields[index].repetitions.enumerated().map { r, repetition in
            let type = DataTypeGrammarTable.effectiveDataType(in: segment, field: index, repetition: r + 1, version: version)
            let coded = type.map { ["CE", "CWE", "CNE"].contains($0) } ?? true
            guard repetition.components.contains(where: { $0.subcomponents.contains { !$0.value.isEmpty } }),
                  let rule = type.flatMap({ Self.typeRules[$0] }) ?? (staffFile && coded ? .codedKey : nil)
            else { return repetition }
            return replaced(repetition, under: rule, repetition: r, ts: type == "TS")
        })
    }

    /// NTE-3, the comment. The tool replaces it even when empty; under a key an empty one is kept.
    func redactComment(_ fields: inout [Field]) {
        guard keyed else { return replace(&fields, 3, with: .scalar("[REDACTED]")) }
        redactEach(&fields, 3) { _ in .scalar("[REDACTED]") }
    }

    /// Field `index` replaced under `rule`, when populated; an empty or absent field is kept. `ts` is
    /// true when the message's version types the field TS, so a date may carry TS.2.
    func apply(_ rule: Rule, to fields: inout [Field], at index: Int, ts: Bool, inComponent: Bool = false) {
        guard fields.indices.contains(index), isPopulated(fields[index]) else { return }
        let original = fields[index]
        fields[index] = Field(repetitions: original.repetitions.enumerated().map { i, repetition in
            replaced(repetition, under: rule, repetition: i, ts: ts, inComponent: inComponent)
        })
    }

    /// What TS.2, the degree of precision, may hold and be kept: nothing, or a code of Table 0529
    /// (v2.5.1 2.A.77.2 p 2-225; v2.3 2.8.42 p 2-45, v2.3.1 2.8.44 p 2-52 and v2.4 2.9.47 p 2-69 list
    /// the same six). A code names a precision and holds no part of the date; TS.1's digits decide
    /// how the date moves.
    static let degreesOfPrecision: Set<String> = ["", "Y", "L", "D", "H", "M", "S"]

    /// True for a DTM, the HL7 null `""` or nothing: what a date component may hold and be kept or moved.
    static func isDate(_ raw: String) -> Bool {
        raw.isEmpty || raw == "\"\"" || datePrecision(raw) != nil
    }

    /// One repetition of a covered field; `i` is its index in the field. `inComponent` is true when the
    /// version types the field NDL or a CM whose component 1 is a CN. The HL7 null `""` stays the null.
    func replaced(_ repetition: Repetition, under rule: Rule, repetition i: Int, ts: Bool,
                  inComponent: Bool = false) -> Repetition {
        if Self.text(repetition) == "\"\"" { return repetition }
        switch rule {
        case .identifier:
            guard case .keyed(let key) = source else {
                let id = repetition.components.first?.stringValue ?? ""
                return setting(repetition, [0: syntheticIdentifier(matching: id, salt: source.pick("identifier", id, offset: i).salt)])
            }
            // CX-1 as text, so one held in subcomponents is replaced too; an empty one is kept.
            guard let first = repetition.components.first,
                  first.subcomponents.contains(where: { !$0.value.isEmpty }) else { return repetition }
            let id = Self.text(first)
            let seed = anonymiserSeed(key: key, kind: "identifier", original: id)
            let replacement = replacingIdentifier?(Identifier(
                value: id, typeCode: Self.value(repetition, 4), assigningAuthority: Self.value(repetition, 3), seed: seed))
                ?? syntheticIdentifier(matching: id, salt: source.pick("identifier", id).salt)
            return setting(repetition, [0: replacement, 1: ""])   // CX-2: the original's check digit
        case .name:
            let family = source.pick("family", repetition.components.first.map(Self.text) ?? "", offset: i)
            let given = source.pick("given", repetition.components.dropFirst().first.map(Self.text) ?? "", offset: i)
            return setting(repetition, [0: syntheticName(salt: family.salt, slot: family.slot).family,
                                        1: syntheticName(salt: given.salt, slot: given.slot).given, 2: ""])
        case .address:
            let pick = source.pick("address", Self.text(repetition), slot: i)
            let a = syntheticAddress(salt: pick.salt, slot: pick.slot)
            return keyed
                ? setting(repetition, [0: a.street, 1: "", 2: a.city, 3: a.state, 4: a.postcode,
                                       7: "", 8: "", 9: "", 18: "", 19: "", 22: ""])
                : .components([a.street, "", a.city, a.state, a.postcode, "AU"])
        case .phone:
            let pick = source.pick("phone", Self.text(repetition), slot: i)
            let phone = syntheticPhone(salt: pick.salt, slot: pick.slot)
            let local = String(phone.filter(\.isNumber).suffix(8))
            return keyed
                ? setting(repetition, [0: phone, 3: "anonymised@example.invalid", 5: "2", 6: local,
                                       7: "", 8: "", 9: "", 10: "", 11: "02" + local, 16: ""])
                : .scalar(phone)
        case .provider where Self.holdsProviderInComponent(repetition, typed: inComponent):
            return providerInComponent(repetition, i)
        case .provider:
            let pick = source.pick("provider", Self.text(repetition), slot: i)
            let id = syntheticProviderID(salt: pick.salt, slot: pick.slot)
            let name = syntheticName(salt: pick.salt &+ 100, slot: pick.slot)
            return keyed
                ? setting(repetition, [0: id, 1: name.family, 2: name.given, 3: "", 10: ""])
                : .components([id, name.family, name.given])
        case .date:
            // Components as text, so a subcomponent makes component 1 no DTM and TS.2 no code.
            let parts = repetition.components.map(Self.text), raw = parts.first ?? ""
            let defined = parts.count <= 1 || (ts && parts.count == 2 && Self.degreesOfPrecision.contains(parts[1]))
            guard defined, Self.isDate(raw) else { return .scalar("[REDACTED]") }
            return raw.isEmpty ? repetition : setting(repetition, [0: scrubDOB(raw, salt: source.pick("date", raw).salt)])
        case .dateRange:
            let ends = repetition.components.map(Self.text)
            guard ends.count <= 2, ends.allSatisfy(Self.isDate) else { return .scalar("[REDACTED]") }
            // One shift, chosen from the start (or the end when it stands alone), at the coarser end's
            // precision, keeps the range in order.
            let start = ends.first ?? "", end = ends.count == 2 ? ends[1] : ""
            let salt = source.pick("date", start.isEmpty ? end : start).salt
            let coarser = [start, end].compactMap(datePrecision).min() ?? .day
            return setting(repetition, [0: scrubDOB(start, salt: salt, at: coarser),
                                        1: scrubDOB(end, salt: salt, at: coarser)])
        case .entityIdentifier:
            let id = repetition.components.first.map(Self.text) ?? ""
            return setting(repetition, [0: syntheticIdentifier(matching: id, salt: source.pick("identifier", id, offset: i).salt)])
        case .entityIdentifierPair:
            // Each EI as `setting` treats a component: under a key only a populated entity identifier. Under the
            // tool, at the first repetition's offset, so every repetition names what the same ID becomes in a
            // field that does not repeat (OBX-33's second as the second specimen's SPM-2).
            return Repetition(components: repetition.components.enumerated().map { k, component in
                let id = component.subcomponents.first?.value ?? ""
                guard k < 2, !keyed || !id.isEmpty else { return component }
                let replacement = syntheticIdentifier(matching: id, salt: source.pick("identifier", id).salt)
                return Component(subcomponents: [Subcomponent(replacement)] + component.subcomponents.dropFirst())
            })
        case .addressInComponent:
            guard repetition.components.count > 8 else { return repetition }
            let parts = repetition.components[8].subcomponents.map(\.value)
            guard !keyed || parts.contains(where: { !$0.isEmpty }) else { return repetition }
            // Chosen from the parts as an XAD's text, so the same address maps alike in PID-11.
            let pick = source.pick("address", parts.joined(separator: "^"), slot: i)
            let a = syntheticAddress(salt: pick.salt, slot: pick.slot)
            let synthetic = keyed
                ? parts.enumerated().map { k, part in
                    part.isEmpty ? part : [0: a.street, 1: "", 2: a.city, 3: a.state, 4: a.postcode, 7: ""][k] ?? part }
                : [a.street, "", a.city, a.state, a.postcode, "AU"]
            var components = repetition.components
            components[8] = Component(subcomponents: synthetic.map(Subcomponent.init))
            return Repetition(components: components)
        case .codedKey:
            let id = repetition.components.first.map(Self.text) ?? ""
            return setting(repetition, [0: syntheticIdentifier(matching: id, salt: source.pick("identifier", id, offset: i).salt),
                                        1: "", 3: "", 4: "", 8: ""])
        case .addressInComponents:
            let parts = repetition.components.dropFirst(8).map(Self.text)
            guard !parts.isEmpty else { return repetition }
            let pick = source.pick("address", parts.joined(separator: "^"), slot: i)
            let a = syntheticAddress(salt: pick.salt, slot: pick.slot)
            return setting(repetition, [8: a.street, 9: "", 10: a.city, 11: a.state, 12: a.postcode, 15: ""]
                .merging(keyed ? [:] : [13: "AU"]) { old, _ in old })
        case .facility:
            let pick = source.pick("facility", Self.text(repetition), slot: 1)
            let facility = syntheticFacility(salt: pick.salt, slot: pick.slot)
            return keyed ? setting(repetition, [0: facility]) : .scalar(facility)
        case .redact:
            return .scalar("[REDACTED]")
        }
    }

    /// True when `repetition` holds a provider in component 1's subcomponents, as an NDL does: components
    /// 2 and 3 are dates (or the null, or empty), and the field is typed so or component 1 has subcomponents.
    /// A value written as an XCN (`ID^FAMILY^GIVEN`) is not, so its names are replaced as an XCN's.
    static func holdsProviderInComponent(_ repetition: Repetition, typed: Bool) -> Bool {
        let parts = repetition.components.map(Self.text)
        guard parts.dropFirst().prefix(2).allSatisfy(Self.isDate), let first = repetition.components.first else { return false }
        return typed || first.subcomponents.count > 1
    }

    /// The provider in component 1's subcomponents replaced, seeded from them as an XCN's components so
    /// under a key it maps as the same provider in an XCN does (OBR-32 as OBR-16); the other components kept.
    func providerInComponent(_ repetition: Repetition, _ i: Int) -> Repetition {
        guard let first = repetition.components.first,
              !keyed || first.subcomponents.contains(where: { !$0.value.isEmpty }) else { return repetition }
        let pick = source.pick("provider", first.subcomponents.map(\.value).joined(separator: "^"), slot: i)
        let name = syntheticName(salt: pick.salt &+ 100, slot: pick.slot)
        let values = [syntheticProviderID(salt: pick.salt, slot: pick.slot), name.family, name.given, ""]
        let subcomponents = keyed
            ? first.subcomponents.enumerated().map { k, sub in k < 4 && !sub.value.isEmpty ? Subcomponent(values[k]) : sub }
            : values.prefix(3).map { Subcomponent($0) }
        return Repetition(components: [Component(subcomponents: subcomponents)] + repetition.components.dropFirst())
    }

    /// `repetition` with each component in `values` replaced where the repetition has it.
    /// Under a key only a populated component is replaced, so an empty one stays empty.
    func setting(_ repetition: Repetition, _ values: [Int: String]) -> Repetition {
        Repetition(components: repetition.components.enumerated().map { k, component in
            guard let value = values[k],
                  !keyed || component.subcomponents.contains(where: { !$0.value.isEmpty }) else { return component }
            return .scalar(value)
        })
    }
}
