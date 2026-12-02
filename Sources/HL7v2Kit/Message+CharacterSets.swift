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

    /// The default an unvalued MSH-18 first repetition gives, `alternates` after it: ASCII when the message holds text
    /// only they write (2.15.9.18 b; owner, 2 Dec), as the parser reads the bytes written; UTF-8 otherwise (#17).
    func unvaluedDefault(alternates: [CharacterEncoding]) -> CharacterEncoding {
        guard !alternates.isEmpty else { return .utf8 }
        let values = segments.flatMap { segment in
            segment.fields.enumerated().filter { !(Parser.isSeparatorSegment(segment.segmentID) && $0.offset <= 2) }.map(\.element)
        }.flatMap(\.repetitions).flatMap(\.components).flatMap(\.subcomponents)
            .map { EscapeSequences.wireForm(of: $0, encoding: encodingCharacters) }
        let switching = values.contains { !$0.unicodeScalars.allSatisfy(\.isASCII) }
            && values.allSatisfy { ISO2022.canWrite($0, defaultSet: .ascii, alternates: alternates) }
        return switching ? .ascii : .utf8
    }

    /// Re-reads an unvalued MSH-18 first repetition with alternates from the content, as the parser reads the bytes
    /// written (#73): after an edit, an anonymisation or an acknowledgement.
    mutating func followUnvaluedDefault() {
        guard !characterEncoding.isWide, let msh = segments.first, msh.segmentID == "MSH",
              CharacterEncoding.isUnvalued(msh.field(18)?.repetitions.first?.stringValue ?? "") else { return }
        let alternates = alternateCharacterSets
        guard !alternates.isEmpty else { return }
        characterEncoding = unvaluedDefault(alternates: alternates)
    }

    /// Whether switching to an alternate is declared: MSH-20 names a scheme, the default is itself an ISO 2022 set, or
    /// the version is v2.3, which has no MSH-20 (#73).
    var switchingDeclared: Bool {
        characterSetSwitching != nil || ISO2022.base(of: characterEncoding) != characterEncoding || version == .v2_3
    }
}

extension Message {
    /// Whether `text` can be written in this message's character sets: the default, or for a one-byte or ISO 2022
    /// default, any set MSH-18's repetitions name for switching (#73).
    func canWrite(_ text: String) -> Bool {
        ISO2022.canWrite(text, defaultSet: characterEncoding, alternates: alternateCharacterSets)
    }

    /// ``canWrite(_:)``, counting the alternates only when switching is declared: the default is itself an ISO 2022 set,
    /// MSH-20 names a scheme, or the version is v2.3, which has no MSH-20. What an edit may leave in the message (#73).
    func canWriteDeclared(_ text: String, defaultSet: CharacterEncoding? = nil, alternates: [CharacterEncoding]? = nil,
                          switching: CharacterSetSwitching?? = nil, version: Version? = nil) -> Bool {
        let defaultSet = defaultSet ?? characterEncoding
        let declared = ISO2022.base(of: defaultSet) != defaultSet || (switching ?? characterSetSwitching) != nil
            || (version ?? self.version) == .v2_3
        return ISO2022.canWrite(text, defaultSet: defaultSet, alternates: declared ? alternates ?? alternateCharacterSets : [])
    }
}

extension Message {
    /// Takes what a switched read saw: its faults, located once per kind and field, and its scheme (#73).
    mutating func adopt(_ switched: SwitchedRead?) {
        guard let switched else { return }
        switchingRead = switched.scheme
        if !switched.faults.isEmpty {
            characterSetFaults = Parser.records(switched.faults, in: switched.text,
                                                fieldSeparator: encodingCharacters.fieldSeparator)
        }
    }
}

/// A character-set switching fault a lenient parse read past, where it lies.
struct CharacterSetFaultRecord: Sendable, Hashable {
    let fault: CharacterSetFault
    let location: IssueLocation
}
