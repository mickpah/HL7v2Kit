// Message.swift
// The top-level type representing a parsed HL7 v2 message.

import Foundation

/// A parsed HL7 v2 message.
///
/// Lossless: round-trips to wire bytes byte-for-byte when the original was
/// syntactically valid and accepted by the parser. See `serialize()`.
///
/// Equality compares decoded values and ignores ``trailingSegmentTerminator`` and
/// ``segmentTerminators``, so two equal
/// messages can serialise differently, and draw different length or escape findings, when
/// their escapes were written differently (see ``Subcomponent``).
public struct Message: Sendable, Equatable, Hashable {
    /// The HL7 version declared in MSH-12. An edit to MSH-12 with ``set(_:at:)`` re-reads it.
    public internal(set) var version: Version

    /// The field separator (MSH-1) and the four encoding characters (MSH-2). A fifth MSH-2 character, the v2.7+ truncation character, is kept only in MSH-2's literal value.
    public let encodingCharacters: EncodingCharacters

    /// The segments in document order. The first segment is always MSH. Change a value
    /// with ``set(_:at:)``, ``clear(at:)`` or ``insertRepetition(_:at:)``.
    public internal(set) var segments: [Segment]

    /// The character set MSH-18's first repetition declares (or `.utf8` when it is absent or
    /// empty). `serialize()` re-emits bytes in this encoding. An edit to MSH-18 with
    /// ``set(_:at:)`` re-reads it.
    public internal(set) var characterEncoding: CharacterEncoding

    /// The locale the parser was configured with. Default is `.international`.
    /// Downstream consumers (e.g. a FHIR mapping layer) can read this to
    /// know which localisation promises the validator made. See ADR-007.
    public let locale: HL7Locale

    /// Whether the wire ended with a segment terminator after its last segment.
    /// ``Parser`` records it and ``serialize()`` puts back what it read; a message
    /// built in code ends with one. It takes no part in equality or hashing: two
    /// messages that differ only in the final terminator hold the same segments.
    /// `BatchParser` and `StreamingBatchParser` frame each message with a final `\r`, so
    /// their messages report `true`.
    public var trailingSegmentTerminator: Bool = true

    /// The terminator that ended each segment as ``Parser`` read it: one per segment, in order.
    /// When the input ended with none, the last entry repeats the one before it (a carriage
    /// return for a message of one segment); ``trailingSegmentTerminator`` says whether one
    /// follows the last segment. A blank line between segments is skipped, so the entry is the
    /// terminator straight after the segment. Under ``LineTerminatorPolicy/strict`` every entry
    /// is a carriage return, and `BatchParser` and `StreamingBatchParser` frame each message
    /// with carriage returns, so theirs are too. Empty for a message built in code.
    /// ``serialize()`` ends each segment with a carriage return (the last one only when
    /// ``trailingSegmentTerminator`` is true), and ``serialize(keepingSegmentTerminators:)``
    /// with these. Like the final terminator,
    /// they take no part in equality or hashing.
    public internal(set) var segmentTerminators: [SegmentTerminator] = []

    /// How group-dependent predicates find a segment's group (P8b-17). The
    /// Validator sets it on its own copy; it takes no part in equality.
    var groupScoping: GroupScoping = .walk

    /// Without spans, whether the walk ends an order group at a second OBR: set by the Validator
    /// when the message's structure gives each ORC one OBR (#68). Takes no part in equality.
    var walkReadsOwnOrders = false

    /// The character-set switching faults a lenient parse read past, for the Validator to report (#73). Takes no part
    /// in equality.
    var characterSetFaults: [CharacterSetFaultRecord] = []

    /// The scheme a parse saw the message switch with, so `serialize()` writes it back in that scheme where MSH-20
    /// names none (v2.3, #73). Takes no part in equality.
    var switchingRead: CharacterSetSwitching?

    public init(
        version: Version,
        encodingCharacters: EncodingCharacters,
        segments: [Segment],
        characterEncoding: CharacterEncoding = .utf8,
        locale: HL7Locale = .international
    ) {
        self.version = version
        self.encodingCharacters = encodingCharacters
        self.segments = segments
        self.characterEncoding = characterEncoding
        self.locale = locale
    }

    // groupScoping, walkReadsOwnOrders, characterSetFaults, trailingSegmentTerminator and segmentTerminators take no
    // part (see their docs).
    public static func == (lhs: Message, rhs: Message) -> Bool {
        lhs.version == rhs.version && lhs.encodingCharacters == rhs.encodingCharacters
            && lhs.segments == rhs.segments && lhs.characterEncoding == rhs.characterEncoding
            && lhs.locale == rhs.locale
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(version)
        hasher.combine(encodingCharacters)
        hasher.combine(segments)
        hasher.combine(characterEncoding)
        hasher.combine(locale)
    }

    /// A copy whose group-dependent predicates use `scoping`.
    func scoped(_ scoping: GroupScoping) -> Message {
        var copy = self
        copy.groupScoping = scoping
        return copy
    }

    // MARK: - Path access (ad-hoc)

    /// Read a field, component, or subcomponent by HL7 path string.
    ///
    /// Examples:
    /// ```
    /// msg["MSH-9"]      // message type field
    /// msg["MSH-9.1"]    // message code
    /// msg["PID-5.1"]    // family name (first repetition, first component)
    /// msg["OBX[2]-5"]   // second OBX segment, field 5
    /// ```
    ///
    /// Returns `nil` if the path doesn't resolve or refers to a non-scalar
    /// node. Trailing component and subcomponent separators are no value, so
    /// `F^` and `F&` read as `F` (``Repetition/stringValue``). For structured
    /// access, use the typed segment accessors.
    public subscript(pathString: String) -> String? {
        guard let path = try? Path(pathString) else { return nil }
        return self[path]
    }

    /// Read a value by parsed `Path`, in either syntax. A wildcard path (`[*]`) names more
    /// than one location: read it with ``values(at:)``; here it returns `nil`.
    public subscript(path: Path) -> String? {
        guard !path.repetitionWildcard, let segment = segment(at: path) else { return nil }
        return Self.value(in: segment, at: path, repetition: path.repetition ?? 1)
    }

    /// The segment `path` names: the occurrence it gives, or the first when it gives none. The
    /// path may name a segment alone (`OBX[3]`) or a place inside one (`OBX[3]-5.1`). `nil`
    /// when the message has no such occurrence, or for a segment wildcard (`OBX[*]`), which
    /// names more than one.
    public func segment(at path: Path) -> Segment? {
        indexOfSegment(at: path).map { segments[$0] }
    }

    /// The index in ``segments`` of the segment `path` names, by the rule of ``segment(at:)``:
    /// the occurrence the path gives, or the first when it gives none, for a path with or
    /// without a field. It counts from 0, as an array index does; a path's own
    /// ``Path/segmentIndex`` counts occurrences of one segment ID from 1. `nil` when the
    /// message has no such occurrence, or for a segment wildcard.
    public func indexOfSegment(at path: Path) -> Int? {
        guard !path.segmentWildcard else { return nil }
        // The scan stops at the requested occurrence (P12 S3-2: it filtered the whole
        // message, so every `MSH-9.1` read cost one pass over the segments).
        let segmentIndex = path.segmentIndex ?? 1
        guard segmentIndex >= 1 else { return nil }
        var seen = 0
        return segments.firstIndex { seg in
            guard seg.segmentID == path.segmentID else { return false }
            seen += 1
            return seen == segmentIndex
        }
    }

    /// The scalar at `path` inside `segment`, reading repetition `repIndex`; `nil` when the
    /// location is absent or holds more than one value. Shared with `values(at:)`.
    static func value(in segment: Segment, at path: Path, repetition repIndex: Int) -> String? {
        guard let field = segment.field(path.field) else { return nil }
        guard repIndex >= 1, repIndex <= field.repetitions.count else { return nil }
        let repetition = field.repetitions[repIndex - 1]

        // No component → return the whole repetition as a flattened string.
        guard let componentIndex = path.component else {
            return repetition.stringValue
        }
        guard componentIndex >= 1, componentIndex <= repetition.components.count else { return nil }
        let component = repetition.components[componentIndex - 1]

        // No subcomponent → return the component scalar.
        guard let subIndex = path.subcomponent else {
            return component.stringValue
        }
        guard subIndex >= 1, subIndex <= component.subcomponents.count else { return nil }
        return component.subcomponents[subIndex - 1].value
    }

    // MARK: - Typed segment access

    /// Find the first segment of the given typed-segment type, if present.
    public func firstSegment<S: TypedSegment>(_ type: S.Type) -> S? {
        for segment in segments {
            if case .typed(let any) = segment, let typed = any.cast(to: S.self) {
                return typed
            }
        }
        return nil
    }

    /// Find all segments of the given typed-segment type, in document order.
    public func allSegments<S: TypedSegment>(_ type: S.Type) -> [S] {
        segments.compactMap { segment -> S? in
            if case .typed(let any) = segment {
                return any.cast(to: S.self)
            }
            return nil
        }
    }

    // MARK: - Cross-segment helpers (v0.7-S1, ADR-008)

    /// MSH-9.1 — message code (e.g. "ORU", "ADT", "ORM").
    /// Reads the first component of MSH-9 via the path subscript.
    /// Used by the cross-segment / message-context predicate DSL.
    var messageCode: String? {
        self["MSH-9.1"]
    }

    /// MSH-9.2 — trigger event (e.g. "R01", "A01", "O01").
    var triggerEvent: String? {
        self["MSH-9.2"]
    }

    /// MSH-9.3 — message structure (e.g. "ORU_R01", "ADT_A01").
    /// Returns `nil` when MSH-9 carries only the legacy two-component
    /// form (`code^event`) common on v2.3 wires.
    var messageStructure: String? {
        self["MSH-9.3"]
    }

    /// Resolve the segment of `id` "associated" with the segment at
    /// `fromIndex`, per ADR-008's ORC/OBR group semantics.
    ///
    /// With group spans (P8b-17, ADR-019) the group is the anchor's own
    /// scope (`GroupSpanIndex.context(around:of:for:)`): the extended own
    /// level of an enclosing group, or inside the anchor's own group, never
    /// a repeating sibling group or a nested pairing group. Otherwise it is
    /// the group `orcGroupRange(around:)` walks: from the most recent ORC to the
    /// next, or, where the structure gives each ORC one OBR, to a second OBR,
    /// which opens a group of its own (#68). The first segment of `id` within
    /// that range, excluding `fromIndex` itself, is the associated peer.
    ///
    /// Returns `nil` when no match is found in the group — fail-safe
    /// for the predicate evaluator per ADR-008's invariant ("a malformed
    /// schema must never make a previously-accepted message
    /// non-conformant").
    func associatedSegment(_ id: String, fromIndex: Int) -> Segment? {
        associatedIndex(id, fromIndex: fromIndex).map { segments[$0] }
    }

    /// The message index of `associatedSegment(_:fromIndex:)`.
    func associatedIndex(_ id: String, fromIndex: Int) -> Int? {
        guard fromIndex >= 0, fromIndex < segments.count else { return nil }
        let range: [Int]
        if case .spans(let index) = groupScoping {
            range = index.context(around: fromIndex, of: segments[fromIndex].segmentID, for: id)
        } else {
            range = Array(orcGroupRange(around: fromIndex))
        }
        return range.first { $0 != fromIndex && segments[$0].segmentID == id }
    }

    /// The message indices of the group occurrence the segment at `index` stands in, its nested groups
    /// included (`anyInGroup`, #76): with group spans, the segment's scope
    /// (`GroupSpanIndex.occurrence(around:)`); without them, the group `orcGroupRange(around:)` walks
    /// where that walk ends a group at each OBR. `nil` where the group is not known: an index out of
    /// bounds, no structure resolved, one ORC over several OBRs, or a message code whose walk is
    /// unsound (`.gated`, OBR before ORC), where any peer of the walk's range could be another order's.
    func groupOccurrence(around index: Int) -> [Int]? {
        guard segments.indices.contains(index) else { return nil }
        switch groupScoping {
        case .spans(let spans): return spans.occurrence(around: index)
        case .walk where walkReadsOwnOrders: return Array(orcGroupRange(around: index))
        case .walk, .gated: return nil
        }
    }

    /// The order group range around `index`: a group opens at an ORC and, when
    /// `walkReadsOwnOrders` is set, at an OBR when its group already holds one,
    /// as `{[ORC] OBR ...}` defines (#68); before the first, the degenerate
    /// prefix group from the start of the message. Shared by `associatedSegment(_:fromIndex:)` and the
    /// Validator's group-scope cardinality resolution so the two group
    /// definitions cannot drift. Callers guarantee `index` is in bounds.
    func orcGroupRange(around index: Int) -> Range<Int> {
        var start = index
        while start > 0 && segments[start].segmentID != "ORC" {
            start -= 1
        }
        var groupHead = start
        var holdsOBR = false
        for i in start..<segments.count {
            let id = segments[i].segmentID
            if i > start && id == "ORC" { return groupHead..<i }
            guard id == "OBR", walkReadsOwnOrders else { continue }
            if holdsOBR {
                if i > index { return groupHead..<i }
                groupHead = i
            }
            holdsOBR = true
        }
        return groupHead..<segments.count
    }

    /// True when a segment of `id` exists in the same ORC/OBR group as
    /// the segment at `inGroupOf` (excluding the segment at that index
    /// itself). Uses the same group as `associatedSegment(_:fromIndex:)`.
    ///
    /// ADR-010 segment-presence atom (`<segmentID> present` /
    /// `<segmentID> absent`). Distinguishes "peer segment does not
    /// exist" from "peer segment exists but field is empty" — the
    /// unblock for §4.5.1.8 XOR softening on ORC-8 / OBR-29 where
    /// today's `<fieldref> empty` fails safe to `false` on a missing
    /// peer and cannot express the softening.
    func segmentExists(_ id: String, inGroupOf index: Int) -> Bool {
        associatedSegment(id, fromIndex: index) != nil
    }

    /// Resolve the most recent segment of `id` that occurs strictly
    /// before `beforeIndex`. Returns `nil` when none exists.
    ///
    /// Used by the `previousSegment(<ID>)` DSL atom (ADR-008) — for
    /// example, ORC-8's parent-child rule reads `previousSegment(ORC)
    /// .ORC-1`.
    func previousSegment(_ id: String, beforeIndex: Int) -> Segment? {
        guard beforeIndex > 0, beforeIndex <= segments.count else { return nil }
        for i in stride(from: beforeIndex - 1, through: 0, by: -1) {
            if segments[i].segmentID == id { return segments[i] }
        }
        return nil
    }

    // MARK: - Serialisation

    /// Serialise this message back to wire bytes.
    ///
    /// For messages produced by `Parser`, the output equals the input bytes
    /// (modulo the documented round-trip exceptions in the spec). The bytes are in
    /// ``characterEncoding``. A message built in code that holds a character its character
    /// set cannot encode is written entirely as UTF-8, so its bytes contradict its MSH-18;
    /// the validator reports it as ``IssueCode/characterNotEncodable(declared:)`` (#16).
    ///
    /// Every segment ends with `\r`, the standard's terminator, as the wire and MLLP need. To
    /// write a file back with the line ends it was read with, use
    /// ``serialize(keepingSegmentTerminators:)``; to keep every byte an edit did not touch, use
    /// ``serialize(keepingBytesOf:)``.
    public func serialize() -> Data {
        Serializer.serialize(self)
    }
}
