// Message+WireText.swift
// The text of a value as the serialiser writes it (P01 R13). Not a kernel file (ADR-006).

extension Message {
    /// The text ``serialize()`` writes for the value `path` names, under the message's own
    /// delimiters: escapes kept, parts joined by their separators, so it parses back to the
    /// same value. Use it to show or copy a value that has parts; the path subscript gives a
    /// leaf's decoded text, which may hold a delimiter character that was escaped on the wire.
    ///
    /// ```swift
    /// // OBX|1|ST|X||A\S\B^C~D
    /// message.wireText(at: try Path("OBX-5"))      // "A\S\B^C~D", the whole field
    /// message.wireText(at: try Path("OBX-5~1"))    // "A\S\B^C"
    /// message.wireText(at: try Path("OBX-5.1"))    // "A\S\B"
    /// message["OBX-5.1"]                           // "A^B", decoded
    /// ```
    ///
    /// A path with a field and nothing below it names the whole field, every repetition; this
    /// differs from the path subscript, which reads the first. A component without a repetition
    /// is read in the first repetition, as the subscript reads it. A value read from the wire
    /// comes back as it was written; a value set in code is encoded (see <doc:EscapeSequences>).
    /// MSH-1 and MSH-2 (BHS, FHS) are their literal characters.
    ///
    /// `nil` for a wildcard path, a path that names a segment alone, a subcomponent without a
    /// component, and a place the message does not have.
    ///
    /// The segment is found by scanning the message for the path's occurrence. For a segment
    /// already in hand, ``Segment/wireText(field:repetition:encoding:)`` gives the same text for a
    /// field or repetition with no scan, and ``Segment/wireText(encoding:)`` gives its whole line.
    /// MSH-2 is the one difference: this read gives it as the message holds it, and the segment
    /// reads write the encoding characters they are given when it is not theirs, which only a
    /// message built from segments of other delimiters has.
    public func wireText(at path: Path) -> String? {
        guard !path.repetitionWildcard, let segment = segment(at: path),
              let field = segment.field(path.field) else { return nil }
        if path.subcomponent != nil && path.component == nil { return nil }
        let encoding = encodingCharacters
        // The serialiser writes these two as literals, never through the escape encoder; MSH-2
        // as the message holds it, as serialize() writes it.
        if path.field <= 2, Parser.isSeparatorSegment(segment.segmentID) {
            guard (path.repetition ?? 1) == 1, (path.component ?? 1) == 1, (path.subcomponent ?? 1) == 1 else {
                return nil
            }
            return path.field == 1 ? String(encoding.fieldSeparator) : field.stringValue ?? encoding.msh2String
        }
        guard let componentIndex = path.component else {
            return segment.wireText(field: path.field, repetition: path.repetition, encoding: encoding)
        }
        let repetitionIndex = path.repetition ?? 1
        guard repetitionIndex >= 1, repetitionIndex <= field.repetitions.count else { return nil }
        let repetition = field.repetitions[repetitionIndex - 1]
        guard componentIndex >= 1, componentIndex <= repetition.components.count else { return nil }
        let component = repetition.components[componentIndex - 1]
        guard let subcomponentIndex = path.subcomponent else {
            return Serializer.serializeComponent(component, encoding: encoding)
        }
        guard subcomponentIndex >= 1, subcomponentIndex <= component.subcomponents.count else { return nil }
        return EscapeSequences.wireForm(of: component.subcomponents[subcomponentIndex - 1], encoding: encoding)
    }

    /// The text at `path`, as ``wireText(at:)`` gives it, or with its trailing empty components and subcomponents left
    /// out at every level (#74): `^F^` and `A&B&^C` give `^F` and `A&B^C`, the text HL7 v2 reads them as ("components
    /// that are not present at the end of a field need not be represented by component separators ... the two data
    /// fields are equivalent", v2.3 CH02 2.10). Escapes stay as written, so an escaped separator (`F\S\`) is kept, the
    /// HL7 null `""` is a value, and repetitions stay as written (`F~` keeps its repetition). A component or
    /// subcomponent that only the omitted parts held reads `nil`, as it would were they not written (`PID-8.2` of `F^`,
    /// as of `F`); MSH-1 and MSH-2 read as ``wireText(at:)`` reads them. Compare two places' text this way to tell
    /// whether they hold the same value.
    public func wireText(at path: Path, trailingEmptyParts: TrailingEmptyParts) -> String? {
        guard trailingEmptyParts == .omitted else { return wireText(at: path) }
        guard !path.repetitionWildcard, let segment = segment(at: path), let field = segment.field(path.field) else { return nil }
        if path.field <= 2, Parser.isSeparatorSegment(segment.segmentID) { return wireText(at: path) }
        let encoding = encodingCharacters
        guard let componentIndex = path.component else {
            let repetitions = field.repetitions.map(Self.omittingTrailingEmptyParts)
            guard let index = path.repetition else { return Serializer.serializeField(Field(repetitions: repetitions), encoding: encoding) }
            guard index >= 1, index <= repetitions.count else { return nil }
            return Serializer.serializeRepetition(repetitions[index - 1], encoding: encoding)
        }
        let repetitionIndex = path.repetition ?? 1
        guard repetitionIndex >= 1, repetitionIndex <= field.repetitions.count else { return nil }
        // A component or subcomponent only the omitted parts held reads nil, as it would were they not written.
        let components = Self.omittingTrailingEmptyParts(field.repetitions[repetitionIndex - 1]).components
        guard componentIndex >= 1, componentIndex <= components.count else { return nil }
        let component = components[componentIndex - 1]
        guard let subcomponentIndex = path.subcomponent else { return Serializer.serializeComponent(component, encoding: encoding) }
        guard subcomponentIndex >= 1, subcomponentIndex <= component.subcomponents.count else { return nil }
        return EscapeSequences.wireForm(of: component.subcomponents[subcomponentIndex - 1], encoding: encoding)
    }

    // A repetition without its trailing empty components, each without its trailing empty subcomponents.
    static func omittingTrailingEmptyParts(_ repetition: Repetition) -> Repetition {
        var components = repetition.components.map(omittingTrailingEmptyParts)
        while components.count > 1, components[components.count - 1].isEmpty { components.removeLast() }
        return Repetition(components: components)
    }

    static func omittingTrailingEmptyParts(_ component: Component) -> Component {
        var subcomponents = component.subcomponents
        while subcomponents.count > 1, subcomponents[subcomponents.count - 1].value.isEmpty { subcomponents.removeLast() }
        return Component(subcomponents: subcomponents)
    }
}

/// Whether ``Message/wireText(at:trailingEmptyParts:)`` keeps a place's trailing empty components and subcomponents
/// (#74).
public enum TrailingEmptyParts: Sendable, Equatable, Hashable {
    /// As written: what ``Message/wireText(at:)`` gives.
    case kept
    /// Left out at every level, as HL7 v2 reads them (v2.3 CH02 2.10).
    case omitted

}
