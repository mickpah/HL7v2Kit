// Segment+WireText.swift
// The text of a segment in hand, or of a field or repetition in it, as the serialiser writes
// it (#62). Not a kernel file (ADR-006).

extension Segment {
    /// The line ``Message/serialize()`` writes for this segment under `encoding`, without its
    /// segment terminator: escapes kept, fields joined by the field separator.
    ///
    /// Pass the encoding characters of the message the segment came from
    /// (``Message/encodingCharacters``) to get the text that message writes. A value read from
    /// the wire comes back as it was written while it is still faithful under `encoding`; any
    /// other value is encoded under it (see <doc:EscapeSequences>), so a segment read apart from
    /// its message encodes the same way. MSH, BHS and FHS begin with their field separator and
    /// MSH-2 as literals, both `encoding`'s, so the header declares the delimiters the line is
    /// written in: MSH-2 as read is kept while it is `encoding`'s four characters, alone or with a
    /// truncation character after them.
    public func wireText(encoding: EncodingCharacters) -> String {
        let isSeparator = Parser.isSeparatorSegment(segmentID)
        return Serializer.serializeSegment(self, encoding: encoding, isMSH: isSeparator,
                                           msh2: isSeparator ? Self.msh2(field(2), encoding: encoding) : nil)
    }

    /// The text ``Message/wireText(at:)`` gives for field `index` of this segment, or for one
    /// repetition of it, under `encoding`, with no scan of a message: escapes kept, parts joined
    /// by their separators.
    ///
    /// With `repetition` nil it is the whole field, every repetition. MSH-1 and MSH-2 (BHS, FHS)
    /// are their literal characters. `nil` for a field or repetition the segment does not have,
    /// and for a repetition of MSH-1 or MSH-2 other than the first.
    public func wireText(field index: Int, repetition: Int? = nil, encoding: EncodingCharacters) -> String? {
        guard let field = self.field(index) else { return nil }
        // The serialiser writes these two as literals, never through the escape encoder.
        if index <= 2, Parser.isSeparatorSegment(segmentID) {
            guard (repetition ?? 1) == 1 else { return nil }
            return index == 1 ? String(encoding.fieldSeparator) : Self.msh2(field, encoding: encoding)
        }
        guard let repetition else { return Serializer.serializeField(field, encoding: encoding) }
        guard repetition >= 1, repetition <= field.repetitions.count else { return nil }
        return Serializer.serializeRepetition(field.repetitions[repetition - 1], encoding: encoding)
    }

    /// The text ``wireText(field:repetition:encoding:)`` gives, or with its trailing empty components and
    /// subcomponents left out at every level: what ``Message/wireText(at:trailingEmptyParts:)`` gives for the same
    /// place, with no scan of a message (#79). With `.omitted`, `F^` and `^F^` give `F` and `^F`; escapes and
    /// repetitions stay as written, and MSH-1 and MSH-2 (BHS, FHS) read as with `.kept`.
    public func wireText(field index: Int, repetition: Int? = nil, encoding: EncodingCharacters,
                         trailingEmptyParts: TrailingEmptyParts) -> String? {
        guard trailingEmptyParts == .omitted, !(index <= 2 && Parser.isSeparatorSegment(segmentID)),
              let field = self.field(index) else {
            return wireText(field: index, repetition: repetition, encoding: encoding)
        }
        guard let repetition else {
            let repetitions = field.repetitions.map(Message.omittingTrailingEmptyParts)
            return Serializer.serializeField(Field(repetitions: repetitions), encoding: encoding)
        }
        // Only the repetition asked for, so reading each of n repetitions stays linear (#81).
        guard repetition >= 1, repetition <= field.repetitions.count else { return nil }
        return Serializer.serializeRepetition(Message.omittingTrailingEmptyParts(field.repetitions[repetition - 1]),
                                              encoding: encoding)
    }

    // MSH-2 under `encoding`: as read while it is the encoding's four characters, alone or with a
    // truncation character after them (v2.7), else the four. A shorter one would declare fewer
    // delimiters than the line is written in, and the parser rejects it.
    private static func msh2(_ field: Field?, encoding: EncodingCharacters) -> String {
        guard let stored = field?.stringValue, stored.hasPrefix(encoding.msh2String),
              stored.count <= encoding.msh2String.count + 1 else {
            return encoding.msh2String
        }
        return stored
    }
}
