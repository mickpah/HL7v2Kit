// Message+CharacterSets.swift
// #73: MSH-18's alternate character sets and MSH-20's switching scheme, read from the message as it stands.

extension Message {
    /// The alternate character sets MSH-18's later repetitions name, in order (v2.5.1 section 2.15.9.18 c): "elements
    /// in the remainder of the sequence ... are alternate character sets that may be used"); a code HL7v2Kit does not
    /// recognise is left out. Read from MSH-18 as it stands, so an edit shows at once (#73).
    public var alternateCharacterSets: [CharacterEncoding] {
        guard let msh = segments.first, msh.segmentID == "MSH",
              let field = msh.field(18) else { return [] }
        return field.repetitions.dropFirst().compactMap { $0.stringValue.flatMap(CharacterEncoding.from(mshField18:)) }
    }

    /// The scheme MSH-20 names for switching to the alternate sets (Table 0356), or `nil` when MSH-20 is empty, the
    /// HL7 null or a value HL7v2Kit does not read (#73).
    public var characterSetSwitching: CharacterSetSwitching? {
        guard let msh = segments.first, msh.segmentID == "MSH",
              let value = msh.field(20)?.stringValue else { return nil }
        return CharacterSetSwitching(mshField20: value)
    }
}

extension Message {
    /// Whether `text` can be written in this message's character sets: the default, or for a one-byte or ISO 2022
    /// default, any set MSH-18's repetitions name for switching (#73).
    func canWrite(_ text: String) -> Bool {
        if characterEncoding.encodes(text) { return true }
        guard ISO2022.switches(under: characterEncoding) else { return false }
        let sets = ([characterEncoding] + alternateCharacterSets).flatMap(ISO2022.sets(declaredBy:))
        return text.unicodeScalars.allSatisfy { scalar in
            characterEncoding.encodes(String(scalar)) || sets.contains { ISO2022.holds(scalar, in: $0) }
        }
    }
}

/// A character-set switching fault a lenient parse read past, where it lies.
struct CharacterSetFaultRecord: Sendable, Equatable {
    let fault: CharacterSetFault
    let location: IssueLocation
}
