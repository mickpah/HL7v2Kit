// Message+KeepingBytes.swift
// #82, #84: a message written over the bytes it was parsed from, each value an edit did not touch kept as read.

import Foundation

extension Message {
    /// The bytes `source` was made from, with only what this message changed since that parse written anew.
    ///
    /// Pass the map ``Parser/parseWithSourceMap(_:)`` returned with the message, then edit the message with
    /// ``set(_:at:)``, ``clear(at:)`` or ``insertRepetition(_:at:)``. Each segment, field, repetition, component and
    /// subcomponent equal to its source is written as the bytes it was read from; only a part that differs is
    /// written, as ``serialize()`` writes it, in the message's character sets. Everything outside the segments is
    /// kept: each segment's terminator, blank lines, a byte-order mark. So a literal control character, an escape
    /// spelt another way, or a switched run written in another valid form stays as read wherever the edit did not
    /// reach (<doc:RoundTripGuarantee>). With no edit, the result is the input.
    ///
    /// A part equal to its source keeps its bytes, so a value set to what it held is unchanged. A field that grew
    /// (an edit that created fields or repetitions to reach its target) keeps its parts and has the new ones
    /// written after them, and a repetition inserted before others is written before them, which keep theirs; a part
    /// whose own parts no longer line up with the source's is written whole. A changed
    /// ``trailingSegmentTerminator`` adds the last segment's terminator, or drops it with any blank line after it.
    ///
    /// Where MSH-18 or MSH-20 now read otherwise than in `source`, every value is written in the new sets, so the
    /// result is ``serialize(keepingSegmentTerminators:)``'s, as it is for a message that is not the map's (another
    /// count of segments, or another segment at a position) and for a map not made by ``Parser/parseWithSourceMap(_:)``
    /// or ``Parser/sourceMap(of:)``.
    public func serialize(keepingBytesOf source: SourceMap) -> Data {
        guard let origin = source.origin, origin.writesAlike(self), origin.segments.count == segments.count,
              source.segments.count == segments.count else {
            return serialize(keepingSegmentTerminators: true)
        }
        let encoding = encodingCharacters
        var pieces: [(range: Range<Int>, text: String)] = []
        for (index, segment) in segments.enumerated() where segment != origin.segments[index] {
            let was = origin.segments[index]
            guard segment.segmentID == was.segmentID else { return serialize(keepingSegmentTerminators: true) }
            let node = source.segments[index]
            let mark = pieces.count
            if !Self.changes(segment.fields.dropFirst().map(Part.field), was.fields.dropFirst().map(Part.field),
                             node.children, end: node.range.upperBound, separator: encoding.fieldSeparator,
                             leads: true, encoding: encoding, into: &pieces) {
                pieces.removeSubrange(mark...)
                let text = Serializer.serializeSegment(segment, encoding: encoding,
                                                       isMSH: Parser.isSeparatorSegment(segment.segmentID))
                pieces.append((node.range, text))
            }
        }
        let data = origin.data
        let lastEnd = source.segments.last?.range.upperBound ?? data.count
        var end = data.count
        if trailingSegmentTerminator != origin.trailingSegmentTerminator {
            if trailingSegmentTerminator {
                let ends = segmentTerminators.count == segments.count ? segmentTerminators.map(\.rawValue) : []
                pieces.append((end..<end, ends.last ?? "\r"))
            } else {
                end = lastEnd
            }
        }
        var out = Data()
        out.reserveCapacity(data.count)
        var cursor = 0
        for piece in pieces {
            guard let bytes = Serializer.encoded(piece.text, for: self) else {
                return serialize(keepingSegmentTerminators: true)
            }
            out.append(data[(data.startIndex + cursor)..<(data.startIndex + piece.range.lowerBound)])
            out.append(bytes)
            cursor = piece.range.upperBound
        }
        out.append(data[(data.startIndex + cursor)..<(data.startIndex + end)])
        return out
    }

    // One level of a value: what it holds, what it is written as, and the parts below it with their separator.
    private enum Part: Equatable {
        case field(Field), repetition(Repetition), component(Component), subcomponent(Subcomponent)

        func below(_ encoding: EncodingCharacters) -> (parts: [Part], separator: Character)? {
            switch self {
            case .field(let field): (field.repetitions.map(Part.repetition), encoding.repetitionSeparator)
            case .repetition(let repetition): (repetition.components.map(Part.component), encoding.componentSeparator)
            case .component(let component): (component.subcomponents.map(Part.subcomponent), encoding.subcomponentSeparator)
            case .subcomponent: nil
            }
        }

        func text(_ encoding: EncodingCharacters) -> String {
            switch self {
            case .field(let field): Serializer.serializeField(field, encoding: encoding)
            case .repetition(let repetition): Serializer.serializeRepetition(repetition, encoding: encoding)
            case .component(let component): Serializer.serializeComponent(component, encoding: encoding)
            case .subcomponent(let subcomponent): EscapeSequences.wireForm(of: subcomponent, encoding: encoding)
            }
        }
    }

    // Appends, in byte order, the pieces that turn `before` into `now` over `nodes`, the source's parts at one level,
    // which end at `end` and are joined by `separator` (`leads`: one also comes before the first, as before a
    // segment's first field). False when the level does not line up with the source (a part fewer, or a count the
    // map splits otherwise), and the caller writes its whole value instead.
    private static func changes(_ now: [Part], _ before: [Part], _ nodes: [SourceMap.Node], end: Int,
                                separator: Character, leads: Bool = false, encoding: EncodingCharacters,
                                into pieces: inout [(range: Range<Int>, text: String)]) -> Bool {
        guard before.count == nodes.count, now.count >= before.count else { return false }
        // Parts inserted at one place (`insertRepetition`): every source part keeps its bytes, the later ones moved.
        let head = zip(now, before).prefix { $0 == $1 }.count
        if now.count > before.count, head < before.count, head + zip(now.reversed(), before.reversed()).prefix(while: { $0 == $1 }).count >= before.count {
            let added = now[head..<(head + now.count - before.count)].map { $0.text(encoding) + String(separator) }
            let at = nodes[head].range.lowerBound
            pieces.append((at..<at, added.joined()))
            return true
        }
        for index in before.indices where now[index] != before[index] {
            let mark = pieces.count
            if let parts = now[index].below(encoding), let old = before[index].below(encoding),
               changes(parts.parts, old.parts, nodes[index].children, end: nodes[index].range.upperBound,
                       separator: parts.separator, encoding: encoding, into: &pieces) {
                continue
            }
            pieces.removeSubrange(mark...)
            pieces.append((nodes[index].range, now[index].text(encoding)))
        }
        if now.count > before.count {
            let added = now[before.count...].enumerated().map { offset, part in
                (before.isEmpty && offset == 0 && !leads ? "" : String(separator)) + part.text(encoding)
            }
            pieces.append((end..<end, added.joined()))
        }
        return true
    }
}
