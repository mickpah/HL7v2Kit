// SourceMap.swift
// Parser.sourceMap(of:): the byte range in the input of everything a parse produced (P01 R4, #37).

import Foundation

/// The position in the input of everything a parse produced.
///
/// Build one with ``Parser/sourceMap(of:)``, look a place up with ``range(of:)`` and a byte with
/// ``location(at:)``. A range is a byte offset into the data as given, so a byte-order mark's
/// three bytes come before offset 3. A value is covered as written: an escape sequence by its
/// wire text, MSH-1 by the line's fourth character.
public struct SourceMap: Sendable {
    /// The decoded text of the input, without a byte-order mark.
    ///
    /// The offsets ``range(of:)`` gives count bytes of the input `Data` as given, not characters
    /// of this text: after a byte-order mark, the text's first character is at offset 3.
    /// ``utf16Range(_:)`` converts them to offsets in this text.
    public let text: String

    // A value's byte range and the values it splits into: a segment's fields, a field's
    // repetitions, a repetition's components, a component's subcomponents.
    struct Node: Sendable, Equatable {
        let range: Range<Int>
        let children: [Node]
    }

    let segments: [Node]
    // Each segment ID's occurrences, as positions in `segments`, in order.
    let segmentsByID: [String: [Int]]
    // The ID and occurrence of each segment, by its position in `segments`.
    let segmentLocations: [WireLocation]
    // The bytes of the input that `text` decodes (after any byte-order mark), and how.
    let textBytes: Range<Int>
    let characterEncoding: CharacterEncoding
    // Under a multi-byte set, UTF-16 or UTF-32 (#70): each Unicode scalar's start in `text` as a UTF-8
    // offset, and in the input as a byte offset from `textBytes.lowerBound`, in order, the end appended.
    var scalarUTF8Starts: [Int]? = nil
    var scalarByteStarts: [Int]? = nil
    // What the map was made from, for `Message.serialize(keepingBytesOf:)` (#82, #84): set by `parseWithSourceMap(_:)`.
    var origin: Origin? = nil

    // The input as given and the message the parse produced from it, with the facts that decide how its values are
    // written. The segments share their storage with the message returned beside the map until it is edited.
    struct Origin: Sendable {
        let data: Data
        let segments: [Segment]
        let trailingSegmentTerminator: Bool
        let encodingCharacters: EncodingCharacters
        let characterEncoding: CharacterEncoding
        let alternateCharacterSets: [CharacterEncoding]
        let characterSetSwitching: CharacterSetSwitching?
        // HL7's escape character where the message switches by HL7's escapes, as its serialiser writes them.
        let hl7Escape: Character?

        init(_ data: Data, _ message: Message) {
            self.data = data
            segments = message.segments
            trailingSegmentTerminator = message.trailingSegmentTerminator
            encodingCharacters = message.encodingCharacters
            characterEncoding = message.characterEncoding
            alternateCharacterSets = message.alternateCharacterSets
            characterSetSwitching = message.characterSetSwitching
            hl7Escape = Serializer.hl7Escape(of: message)
        }

        // Whether `message` writes its values as the parsed one did: the same delimiters and character sets.
        func writesAlike(_ message: Message) -> Bool {
            message.encodingCharacters == encodingCharacters && message.characterEncoding == characterEncoding
                && message.alternateCharacterSets == alternateCharacterSets
                && message.characterSetSwitching == characterSetSwitching
        }
    }

    /// Byte range in the input of the value at `location`, or nil when the parse produced no
    /// such value. An empty value has an empty range at its offset.
    ///
    /// Offsets are into the input `Data` as given, from its first byte, a byte-order mark
    /// included. For a `Data` whose `startIndex` is not zero, add `data.startIndex` before
    /// subscripting. A nil index answers the level above it: no field is the segment, no
    /// repetition the field, and so on; a component without a repetition is read in the first
    /// repetition.
    public func range(of location: WireLocation) -> Range<Int>? {
        guard let occurrences = segmentsByID[location.segmentID],
              location.segmentIndex >= 1, location.segmentIndex <= occurrences.count else { return nil }
        var node = segments[occurrences[location.segmentIndex - 1]]
        // A component without a repetition is in the first repetition, as `WireLocation(_:)` places it.
        let repetition = location.repetitionIndex ?? (location.componentIndex == nil ? nil : 1)
        for index in [location.fieldIndex, repetition, location.componentIndex, location.subcomponentIndex] {
            guard let index else { break }
            guard index >= 1, index <= node.children.count else { return nil }
            node = node.children[index - 1]
        }
        return node.range
    }

    /// The deepest value whose range holds the byte at `offset`, or nil when the byte is a
    /// segment terminator, a byte-order mark or outside the input. A delimiter belongs to no
    /// value at its own level, so it answers the value that encloses it: a component separator
    /// its repetition, a field separator its segment.
    ///
    /// `offset` counts as ``range(of:)`` counts. A byte in MSH-1 or MSH-2 (BHS, FHS) answers
    /// repetition 1, component 1, subcomponent 1, as a byte of any other value does; a byte of a
    /// segment ID answers the segment.
    public func location(at offset: Int) -> WireLocation? {
        guard let s = Self.position(in: segments, holding: offset) else { return nil }
        var indices: [Int] = []
        var node = segments[s]
        while let i = Self.position(in: node.children, holding: offset) {
            indices.append(i + 1)
            node = node.children[i]
        }
        func at(_ k: Int) -> Int? { k < indices.count ? indices[k] : nil }
        let segment = segmentLocations[s]
        return WireLocation(segmentID: segment.segmentID, segmentIndex: segment.segmentIndex, fieldIndex: at(0),
                            repetitionIndex: at(1), componentIndex: at(2), subcomponentIndex: at(3))
    }

    /// `byteRange` as UTF-16 offsets in ``text``, for a text view. A bound inside a character
    /// is moved back to the character's first byte.
    ///
    /// A character here is a Unicode scalar: a bound inside one's UTF-8 bytes moves back, so a
    /// range never splits a surrogate pair; a bound between a letter and its combining mark
    /// stays. A bound in a byte-order mark or before the input moves to the text's start; a bound
    /// past the input's end moves to the text's end.
    public func utf16Range(_ byteRange: Range<Int>) -> Range<Int> {
        let bytes = byteRange.clamped(to: textBytes)
        return utf16Offset(bytes.lowerBound)..<utf16Offset(bytes.upperBound)
    }

    // A byte offset in `textBytes` as a UTF-16 offset in `text`. In ASCII and ISO 8859-1 a byte
    // is one character, which is one UTF-16 unit. Under UTF-8 `text`'s own bytes are the input's,
    // and the standard library converts: a native string's UTF-8 offset is direct and its UTF-16
    // offset comes from a table it builds once, on first use, safely across threads.
    private func utf16Offset(_ byte: Int) -> Int {
        let offset = byte - textBytes.lowerBound
        if let byteStarts = scalarByteStarts, let utf8Starts = scalarUTF8Starts {
            // The last scalar starting at or before `offset`: a bound inside one moves to its start.
            var low = 0, high = byteStarts.count
            while low < high {
                let mid = (low + high) / 2
                if byteStarts[mid] <= offset { low = mid + 1 } else { high = mid }
            }
            let utf8 = utf8Starts[max(low - 1, 0)]
            return text.utf8.index(text.utf8.startIndex, offsetBy: utf8).utf16Offset(in: text)
        }
        guard characterEncoding == .utf8 else { return offset }
        var index = text.utf8.index(text.utf8.startIndex, offsetBy: offset)
        while index.samePosition(in: text.unicodeScalars) == nil { index = text.utf8.index(before: index) }
        return index.utf16Offset(in: text)
    }

    /// The position in `nodes` (in order, none overlapping) of the one whose range holds
    /// `offset`; an empty range holds nothing.
    static func position(in nodes: [Node], holding offset: Int) -> Int? {
        var low = 0
        var high = nodes.count
        while low < high {   // the first node starting after `offset`
            let mid = (low + high) / 2
            if nodes[mid].range.lowerBound <= offset { low = mid + 1 } else { high = mid }
        }
        return low > 0 && nodes[low - 1].range.contains(offset) ? low - 1 : nil
    }

    /// The byte ranges of `pieces`, slices of `parent` in order, with `parent` starting at byte
    /// `start`. Each gap and piece is measured once, so the cost is the parent's length.
    static func ranges(of pieces: [Substring], in parent: Substring, at start: Int,
                       width: (Substring) -> Int) -> [Range<Int>] {
        var offset = start
        var cursor = parent.startIndex
        return pieces.map { piece in
            offset += width(parent[cursor..<piece.startIndex])
            let lower = offset
            offset += width(piece)
            cursor = piece.endIndex
            return lower..<offset
        }
    }

    /// The values the first of `splits` cuts `parent` into, each with the rest of `splits` below it.
    static func nodes(in parent: Substring, at start: Int, splits: ArraySlice<(Substring) -> [Substring]>,
                      width: (Substring) -> Int) -> [Node] {
        guard let split = splits.first else { return [] }
        let pieces = split(parent)
        return zip(pieces, ranges(of: pieces, in: parent, at: start, width: width)).map { piece, range in
            Node(range: range, children: nodes(in: piece, at: range.lowerBound, splits: splits.dropFirst(), width: width))
        }
    }

    /// The same tree as `nodes(in:at:splits:width:)` gives below a field, for ASCII text split at
    /// ASCII delimiters: there a character is a byte, so the bytes are scanned. `range` is in
    /// `bytes`; a node's range is `shift` further on, in the input.
    static func nodes(in bytes: [UInt8], _ range: Range<Int>, shift: Int, delimiters: ArraySlice<UInt8>) -> [Node] {
        guard let delimiter = delimiters.first else { return [] }
        var nodes: [Node] = []
        var start = range.lowerBound
        func close(at end: Int) {
            let children = Self.nodes(in: bytes, start..<end, shift: shift, delimiters: delimiters.dropFirst())
            nodes.append(Node(range: (start + shift)..<(end + shift), children: children))
            start = end + 1
        }
        for i in range where bytes[i] == delimiter { close(at: i) }
        close(at: range.upperBound)
        return nodes
    }

    /// A value the parse keeps whole (MSH-1, MSH-2): one repetition, component and subcomponent,
    /// each with the value's range.
    static func literal(_ range: Range<Int>, depth: Int = 3) -> Node {
        Node(range: range, children: depth == 0 ? [] : [literal(range, depth: depth - 1)])
    }
}

extension Parser {
    /// The byte range in `data` of every segment, field, repetition, component and subcomponent
    /// ``parse(_:)-(Data)`` produces from it.
    ///
    /// It parses `data` first, so it throws what `parse(_:)` throws for the same input and options;
    /// ``parseWithSourceMap(_:)`` returns that message as well. Offsets count the bytes of `data`
    /// as given: one per character in the single-byte sets, a character's UTF-8 length under UTF-8,
    /// and under the multi-byte sets, UTF-16 and UTF-32 the length it has in the input. A
    /// segment's range is its line without the terminator. Where the input's bytes cannot be
    /// followed character by character, it throws ``ParseError/unsupportedCharacterEncoding(declared:)``
    /// rather than give wrong offsets.
    ///
    /// Two messages in one `Data` are mapped as `parse(_:)` reads them: one message whose later
    /// header is a second `MSH` segment (`MSH[2]`), and the map covers all of it. To map each
    /// on its own, split the input with ``messageRanges(inCarried:)`` and map `data[range]`;
    /// an offset in the input is then the range's lower bound plus the offset in that map.
    public func sourceMap(of data: Data) throws(ParseError) -> SourceMap {
        try parseWithSourceMap(data).sourceMap
    }

    /// The message ``parse(_:)-(Data)`` produces from `data` and its ``sourceMap(of:)``, from one
    /// parse. Throws what `parse(_:)` throws.
    public func parseWithSourceMap(_ data: Data) throws(ParseError) -> (message: Message, sourceMap: SourceMap) {
        let message = try parse(data)
        var map = try SourceMap(mapping: data, encoding: message.encodingCharacters, policy: options.lineTerminator)
        map.origin = SourceMap.Origin(data, message)
        return (message, map)
    }
}

extension SourceMap {
    /// The map of `data`, which `parse` has accepted with `encoding` under `policy`.
    /// `scanBytes: false` keeps to the character splits where bytes could be scanned, for the
    /// test that the two agree.
    init(mapping data: Data, encoding: EncodingCharacters, policy: LineTerminatorPolicy,
         scanBytes: Bool = true) throws(ParseError) {
        var switchedWidths: [Int]? = nil
        var (text, characterEncoding) = try Parser.decodeWirePayload(data) { switchedWidths = $0.widths }
        // A string Foundation bridged would make each `utf16Range` call walk the text.
        text.makeContiguousUTF8()
        // In ASCII text a character is a byte, in a line too: no line holds a "\r\n". With ASCII
        // delimiters the values below a field are then split by scanning bytes, about twice as
        // fast as the parser's character splits, which everything else keeps.
        let ascii = text.utf8.allSatisfy { $0 < 0x80 }
        let delimiters = [encoding.repetitionSeparator, encoding.componentSeparator, encoding.subcomponentSeparator]
            .compactMap(\.asciiValue)
        // A switched message's byte widths come from the state machine that read it (#73).
        let starts: (utf8: [Int], bytes: [Int])?
        if let switchedWidths {
            starts = SourceMap.starts(of: text, widths: switchedWidths)
        } else {
            starts = try SourceMap.scalarStarts(of: text, in: data, encoding: characterEncoding)
        }
        // Byte scanning reads a text byte as an input byte, which a multi-byte set or UTF form breaks.
        let bytes = scanBytes && ascii && delimiters.count == 3 && starts == nil ? Array(text.utf8) : nil
        let width: (Substring) -> Int
        if let starts {
            var byteAtUTF8 = [Int](repeating: 0, count: text.utf8.count + 1)
            for (utf8, byte) in zip(starts.utf8, starts.bytes) { byteAtUTF8[utf8] = byte }
            let base = text.utf8.startIndex
            width = { byteAtUTF8[text.utf8.distance(from: base, to: $0.endIndex)]
                      - byteAtUTF8[text.utf8.distance(from: base, to: $0.startIndex)] }
        } else {
            width = characterEncoding == .utf8 || ascii ? { $0.utf8.count } : { $0.unicodeScalars.count }
        }
        let below: [(Substring) -> [Substring]] = [
            { Parser.repetitionSlices(of: $0, encoding: encoding) },
            { Parser.componentSlices(of: $0, encoding: encoding) },
            { Parser.subcomponentSlices(of: $0, encoding: encoding) },
        ]
        let whole = text[...]
        let lines = Parser.lineSlices(of: text, policy: policy)
        // The bytes decoding dropped in front: a byte-order mark, or two (Foundation's UTF-8 decode drops one).
        let textBytes = (data.count - width(whole))..<data.count
        let lineRanges = SourceMap.ranges(of: lines, in: whole, at: textBytes.lowerBound, width: width)
        var segments: [SourceMap.Node] = []
        var segmentsByID: [String: [Int]] = [:]
        var segmentLocations: [WireLocation] = []
        for (i, (line, range)) in zip(lines, lineRanges).enumerated() {
            if line.isEmpty { continue }   // a blank line is no segment, as in `parse`
            let separatorSegment = Parser.isSeparatorLine(line, at: i, fieldSeparator: encoding.fieldSeparator)
            // The parse has already rejected a line too short to have an ID.
            guard let slices = Parser.fieldSlices(of: line, encoding: encoding, separatorSegment: separatorSegment) else {
                continue
            }
            let fieldRanges = SourceMap.ranges(of: slices.fields, in: line, at: range.lowerBound, width: width)
            let shift = textBytes.lowerBound
            let fields = zip(slices.fields, fieldRanges).enumerated().map { f, pair in
                if separatorSegment && f < 2 { return SourceMap.literal(pair.1) }
                let children = bytes.map {
                    SourceMap.nodes(in: $0, (pair.1.lowerBound - shift)..<(pair.1.upperBound - shift), shift: shift,
                                    delimiters: delimiters[...])
                } ?? SourceMap.nodes(in: pair.0, at: pair.1.lowerBound, splits: below[...], width: width)
                return SourceMap.Node(range: pair.1, children: children)
            }
            let id = String(slices.id)
            segmentsByID[id, default: []].append(segments.count)
            segmentLocations.append(WireLocation(segmentID: id, segmentIndex: segmentsByID[id]?.count ?? 1))
            segments.append(SourceMap.Node(range: range, children: fields))
        }
        self.init(text: text, segments: segments, segmentsByID: segmentsByID, segmentLocations: segmentLocations,
                  textBytes: textBytes, characterEncoding: characterEncoding,
                  scalarUTF8Starts: starts?.utf8, scalarByteStarts: starts?.bytes)
    }

    /// The UTF-8 and byte start of each Unicode scalar of `text`, and the end, from each scalar's byte width (#73).
    static func starts(of text: String, widths: [Int]) -> (utf8: [Int], bytes: [Int]) {
        var utf8Starts: [Int] = [0], byteStarts: [Int] = [0]
        for (scalar, width) in zip(text.unicodeScalars, widths) {
            utf8Starts.append(utf8Starts[utf8Starts.count - 1] + UTF8.width(scalar))
            byteStarts.append(byteStarts[byteStarts.count - 1] + width)
        }
        return (utf8Starts, byteStarts)
    }

    /// Under a multi-byte set, UTF-16 or UTF-32 (#70), where each scalar of `text` starts: as a UTF-8
    /// offset in `text` and a byte offset in the input after its byte-order mark, the end appended.
    /// The input's own bytes are measured, not a re-encoding: a non-ASCII character's length is the
    /// lead-byte rule's when its bytes decode to it, else the length that does (GB 18030 reads 0x80
    /// as €, one byte; EUC-TW reads 0x80 to 0x9F as one). `nil` for the one-byte sets and UTF-8;
    /// throws ``ParseError/unsupportedCharacterEncoding(declared:)`` rather than give wrong offsets
    /// if the walk cannot follow the input.
    static func scalarStarts(of text: String, in data: Data, encoding: CharacterEncoding)
        throws(ParseError) -> (utf8: [Int], bytes: [Int])? {
        let mark = CharacterEncoding.wideForm(of: data)?.markLength ?? (data.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0)
        let body = Array(data.dropFirst(mark))
        let length: (Unicode.Scalar, Int) -> Int
        switch encoding {
        case .utf16BigEndian, .utf16LittleEndian: length = { scalar, _ in scalar.value > 0xFFFF ? 4 : 2 }
        case .utf32BigEndian, .utf32LittleEndian: length = { _, _ in 4 }
        case .gb18030, .big5, .ksX1001, .cns11643:
            let rule: (Int) -> Int = switch encoding {
            case .gb18030: { i in i + 1 < body.count && (0x30...0x39).contains(body[i + 1]) ? 4 : 2 }
            case .cns11643: { i in body[i] == 0x8E ? 4 : 2 }
            default: { _ in 2 }
            }
            length = { scalar, i in
                guard body[i] >= 0x80 else { return 1 }
                for n in [rule(i), 1, 2, 4, 3] where i + n <= body.count {
                    if encoding.decode(Data(body[i..<(i + n)]))?.unicodeScalars.elementsEqual([scalar]) == true { return n }
                }
                return rule(i)
            }
        default: return nil
        }
        var utf8Starts: [Int] = [], byteStarts: [Int] = []
        utf8Starts.reserveCapacity(text.unicodeScalars.count + 1)
        byteStarts.reserveCapacity(text.unicodeScalars.count + 1)
        var utf8 = 0, byte = 0
        let unmeasured = ParseError.unsupportedCharacterEncoding(declared: encoding.wireValue)
        for scalar in text.unicodeScalars {
            guard byte < body.count else { throw unmeasured }
            utf8Starts.append(utf8)
            byteStarts.append(byte)
            utf8 += UTF8.width(scalar)
            byte += length(scalar, byte)
        }
        utf8Starts.append(utf8)
        byteStarts.append(byte)
        guard byte == body.count else { throw unmeasured }
        return (utf8Starts, byteStarts)
    }
}
