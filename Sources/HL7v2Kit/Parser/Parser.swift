// PORTABLE KERNEL — keep this file Foundation-free and byte/character-level.
// A future Rust/Go port translates this file directly. No NSRegularExpression,
// NSString, DateFormatter, CharacterSet, locale-aware ops, protocols, or
// generics in the parse path. `Data` only at the edges (to/from [UInt8]).
// See docs/design/architecture-decisions.md#adr-006-portable-core-boundary

// Parser.swift
// Single-message HL7 v2 parser. Structural only — splits segments, fields,
// repetitions, components, subcomponents. Does NOT hydrate typed segments,
// and does NOT validate field grammar (that's the Validator's job).
//
// v0.1.0 sprint-1 deliverable.

import Foundation

public struct Parser: Sendable {
    public let options: ParserOptions

    /// The locale this parser was configured with. Default `.international`.
    /// Propagates onto every `Message.locale` produced by `parse(_:)`. See
    /// ADR-007.
    public let locale: HL7Locale

    public init(options: ParserOptions = .default, locale: HL7Locale = .international) {
        self.options = options
        self.locale = locale
    }

    /// Parse a v2 message from raw bytes. Character encoding is taken from
    /// MSH-18 if declared; if absent, empty or `""`, defaults to UTF-8. If MSH-18
    /// is present but names a charset HL7v2Kit does not recognise, throws
    /// `ParseError.unsupportedCharacterEncoding`.
    ///
    /// A leading UTF-8 BOM (`EF BB BF`) is tolerated as a no-op prefix —
    /// the 3 bytes are stripped before charset detection. Windows-side
    /// senders occasionally emit one; the kit accepts it identically on
    /// macOS and Linux (Foundation's `String(data:encoding:.utf8)` strips
    /// the BOM on macOS but not on Linux Swift, so the explicit strip
    /// makes the byte path portable). The serializer never re-emits the
    /// BOM. A BOM-only input still throws `.emptyInput`.
    ///
    /// Embedded NUL bytes (`0x00`) are rejected with
    /// `ParseError.truncatedMessage(atByte:)`. Real HL7 v2 messages never
    /// carry NUL; if one appears it is almost always transport truncation
    /// (a fixed-size buffer NUL-padded beyond the real message). Rejecting
    /// up-front keeps the round-trip byte-equality invariant (spec §5)
    /// honest: every accepted message is NUL-free, so no carve-out is
    /// needed for serialise round-trips. The reported byte offset is into
    /// the post-BOM-strip payload, not the original buffer.
    public func parse(_ data: Data) throws(ParseError) -> Message {
        let payload = try Parser.readWirePayload(data, rejectFaults: options.rejectCharacterSetFaults)
        var message = try parse(payload.decoded, characterEncoding: payload.characterEncoding)
        if !payload.faults.isEmpty {
            message.characterSetFaults = payload.faults.map {
                CharacterSetFaultRecord(fault: $0.fault, location: Parser.location(ofScalar: $0.scalar, in: payload.decoded,
                                                                                   fieldSeparator: message.encodingCharacters.fieldSeparator))
            }
        }
        return message
    }

    /// ``decodeWirePayload(_:)``, with the character-set switching faults a lenient read passed, each at the index of
    /// the Unicode scalar it lies on (#73).
    static func readWirePayload(_ data: Data, rejectFaults: Bool) throws(ParseError)
        -> (decoded: String, characterEncoding: CharacterEncoding, faults: [(fault: CharacterSetFault, scalar: Int)]) {
        var faults: [(fault: CharacterSetFault, scalar: Int)] = []
        let (decoded, characterEncoding) = try decodeWirePayload(data, rejectFaults: rejectFaults) { faults = $0 }
        return (decoded, characterEncoding, faults)
    }

    /// Decode a raw wire buffer into text: strip a leading UTF-8 BOM
    /// (v0.2-P1), reject NUL bytes (v0.2-P2), detect the MSH-18 charset
    /// via an ISO-8859-1 probe — Latin-1 maps every byte to a code point,
    /// so the probe never fails and the structural ASCII (MSH, `|`, the
    /// encoding chars) survives untouched — then decode with the detected
    /// charset, and refuse text the charset cannot encode. Shared by ``Parser`` and ``BatchParser`` so the two Data
    /// entry points cannot drift (pinned by the BatchParserTests R5-C3
    /// rows).
    static func decodeWirePayload(_ data: Data, rejectFaults: Bool = false,
                                  faults: ([(fault: CharacterSetFault, scalar: Int)]) -> Void = { _ in },
                                  widths: ([Int]) -> Void = { _ in })
        throws(ParseError) -> (decoded: String, characterEncoding: CharacterEncoding) {
        guard !data.isEmpty else { throw ParseError.emptyInput }
        let payload: Data = data.starts(with: [0xEF, 0xBB, 0xBF])
            ? data.dropFirst(3)
            : data
        guard !payload.isEmpty else { throw ParseError.emptyInput }
        // UTF-16 and UTF-32 carry NUL bytes in their ASCII characters, so they are found first (#70).
        if let wide = CharacterEncoding.wideForm(of: payload) {
            let body = payload.dropFirst(wide.markLength)
            guard !body.isEmpty else { throw ParseError.emptyInput }
            return try decodeWide(body, as: wide.encoding)
        }
        if let nulIndex = payload.firstIndex(of: 0x00) {
            throw ParseError.truncatedMessage(
                atByte: payload.distance(from: payload.startIndex, to: nulIndex)
            )
        }
        // A switched payload's MSH-18 is found outside its switched runs, whose bytes may equal a delimiter (#73).
        let switched = CharacterEncoding.holdsISO2022Designation(payload)
        let probe = switched ? ISO2022.probe(payload) : CharacterEncoding.iso8859_1.decode(payload) ?? ""
        var characterEncoding = try CharacterEncoding.detect(in: probe)
        // A switched payload whose repeating MSH-18 leaves the first element unvalued (`~ISO IR87`) takes ASCII as its
        // default (v2.5.1 section 2.15.9.18 b; owner, 2 Dec); any other unvalued MSH-18 reads as UTF-8 (#17).
        if switched, characterEncoding == .utf8, CharacterEncoding.declaredName(in: probe).map(CharacterEncoding.isUnvalued) == true,
           CharacterEncoding.alternateNames(in: probe).contains(where: { !CharacterEncoding.isUnvalued($0) }) {
            characterEncoding = .ascii
        }
        // UTF-16 or UTF-32 declared, but the header is ASCII bytes: the bytes are not in that form.
        guard !characterEncoding.isWide else {
            throw ParseError.unsupportedCharacterEncoding(declared: characterEncoding.wireValue)
        }
        // An ISO 2022 default reads through the state machine even without an escape: a byte above 0x7F is a fault.
        if switched || ISO2022.base(of: characterEncoding) != characterEncoding {
            let reading = try readSwitched(payload, probe: probe, defaultSet: characterEncoding, rejectFaults: rejectFaults)
            faults(reading.faults)
            widths(reading.widths)
            return (reading.text, characterEncoding)
        }
        // The fit is checked here, not left to Foundation: its `.ascii` decode accepts a byte
        // above 0x7F in a binary linked against an older SDK (#16).
        guard let decoded = characterEncoding.decode(payload),
              characterEncoding.encodes(decoded) else {
            throw ParseError.unsupportedCharacterEncoding(declared: characterEncoding.wireValue)
        }
        return (decoded, characterEncoding)
    }

    /// A payload holding ISO 2022 escapes, read by the state machine (#73): under a one-byte or ISO 2022 default, with
    /// the sets MSH-18's repetitions name; an escape HL7 does not list, or any under a multi-byte or Unicode default,
    /// is refused by the scheme's name (owner, 2 Dec). Faults are refused under `rejectFaults`, else returned.
    private static func readSwitched(_ payload: Data, probe: String, defaultSet: CharacterEncoding, rejectFaults: Bool)
        throws(ParseError) -> (text: String, faults: [(fault: CharacterSetFault, scalar: Int)], widths: [Int]) {
        guard ISO2022.switches(under: defaultSet) else {
            throw ParseError.unsupportedCharacterEncoding(declared: "ISO 2022-1994")
        }
        let alternates = CharacterEncoding.alternateNames(in: probe).compactMap(CharacterEncoding.from(mshField18:))
        let own = Set(ISO2022.sets(declaredBy: defaultSet))
        let declared = alternates.reduce(own) { $0.union(ISO2022.sets(declaredBy: $1)) }
        let reading = ISO2022.read(payload, defaultSet: ISO2022.base(of: defaultSet),
                                   delimiters: ISO2022.headerDelimiters(payload), declared: declared)
        var found: [(fault: CharacterSetFault, byte: Int)] = []
        for fault in reading.faults {
            switch fault.kind {
            case .unknownDesignation: throw ParseError.unsupportedCharacterEncoding(declared: "ISO 2022-1994")
            case .notReturned: found.append((.notReturned, fault.byteOffset))
            case .undefinedPair: found.append((.undefinedCode, fault.byteOffset))
            case .undeclaredSet: found.append((.undeclaredSet, fault.byteOffset))
            case .eightBitByte: found.append((.eightBitByte, fault.byteOffset))
            case .endsSwitched: found.append((.endsSwitched, fault.byteOffset))
            }
        }
        // Switching to an alternate needs MSH-20's scheme, unless the default is itself an ISO 2022 set (2.15.9.20).
        let scheme = CharacterEncoding.msh20(in: probe).flatMap(CharacterSetSwitching.init(mshField20:))
        if scheme != .iso2022, ISO2022.base(of: defaultSet) == defaultSet,
           let first = reading.switches.first(where: { !own.contains($0.set) }) {
            found.append((.undeclaredScheme, first.byteOffset))
        }
        found.sort { $0.byte < $1.byte }
        if rejectFaults, let first = found.first {
            throw ParseError.characterSetFault(first.fault, atByte: first.byte)
        }
        // The scalar each fault's byte lies in (the last scalar for one past the end).
        var starts: [Int] = []
        var offset = 0
        for width in reading.scalarWidths { starts.append(offset); offset += width }
        let located = found.map { item -> (fault: CharacterSetFault, scalar: Int) in
            let index = (starts.lastIndex { $0 <= item.byte }) ?? 0
            return (item.fault, index)
        }
        return (reading.text, located, reading.scalarWidths)
    }

    /// Where Unicode scalar `index` of a decoded message lies: its segment (by ID and occurrence) and field (#73).
    static func location(ofScalar index: Int, in text: String, fieldSeparator: Character) -> IssueLocation {
        let separator = fieldSeparator.unicodeScalars.first ?? "|"
        var occurrences: [String: Int] = [:]
        var id = ""          // the current line's segment ID so far
        var separators = 0   // field separators met on the current line
        for (position, scalar) in text.unicodeScalars.enumerated() {
            if position == index { break }
            if scalar == "\r" || scalar == "\n" {
                id = ""
                separators = 0
            } else if scalar == separator {
                if separators == 0 { occurrences[id, default: 0] += 1 }
                separators += 1
            } else if separators == 0 {
                id.unicodeScalars.append(scalar)
            }
        }
        if separators == 0 { occurrences[id, default: 0] += 1 }
        let occurrence = occurrences[id] ?? 1
        guard separators > 0 else { return IssueLocation(segmentID: id, segmentIndex: occurrence) }
        // MSH-1 is the separator itself, so MSH's field after the first separator is MSH-2.
        return IssueLocation(segmentID: id, segmentIndex: occurrence,
                             fieldIndex: isSeparatorSegment(id) ? separators + 1 : separators)
    }

    /// A UTF-16 or UTF-32 payload, its byte-order mark removed (#70): MSH-18's first repetition must
    /// name that form, or bare `UNICODE` (read as the bytes show, owner, 1 Dec); a NUL is refused.
    private static func decodeWide(_ body: Data, as encoding: CharacterEncoding)
        throws(ParseError) -> (decoded: String, characterEncoding: CharacterEncoding) {
        // The platform drops a partial unit without a word: a stray byte at the end is a truncation.
        let unit = encoding == .utf16BigEndian || encoding == .utf16LittleEndian ? 2 : 4
        guard body.count % unit == 0 else {
            throw ParseError.truncatedMessage(atByte: body.count - body.count % unit)
        }
        guard let decoded = encoding.decode(body) else {
            throw ParseError.unsupportedCharacterEncoding(declared: encoding.wireValue)
        }
        if let nul = decoded.unicodeScalars.firstIndex(of: "\u{0}") {
            let bytesBefore = String(decoded.unicodeScalars[..<nul]).data(using: encoding.stringEncoding)?.count ?? 0
            throw ParseError.truncatedMessage(atByte: bytesBefore)
        }
        guard !CharacterEncoding.holdsISO2022Designation(decoded.utf8) else {
            throw ParseError.unsupportedCharacterEncoding(declared: "ISO 2022-1994")
        }
        let declared = CharacterEncoding.declaredName(in: decoded) ?? ""
        guard encoding.isNamed(by: declared) else { throw ParseError.unsupportedCharacterEncoding(declared: declared) }
        return (decoded, encoding)
    }

    /// Parse a v2 message from an already-decoded string.
    ///
    /// Even though the input is already-decoded text, MSH-18 is still
    /// consulted so that the resulting `Message.characterEncoding` reflects
    /// the wire declaration. **An unrecognised MSH-18 value throws
    /// `ParseError.unsupportedCharacterEncoding`** — same behaviour as
    /// `parse(_ data: Data)`. So does text the declared character set cannot
    /// encode (an `é` under `ASCII`, a `€` under `8859/1`), with the declared
    /// set's ``CharacterEncoding/wireValue``: as bytes the same message would
    /// not decode, and serialised it would be written in UTF-8 (#16). Text an
    /// alternate set MSH-18 names can write is accepted, and a String spelling
    /// ISO 2022 escapes (every scalar below U+0100) is read as the bytes it
    /// spells, as ``parse(_:)-(Data)`` reads them (#73).
    public func parse(_ raw: String) throws(ParseError) -> Message {
        // A String spelling ISO 2022 escapes reads as the bytes it spells, every scalar below 0x100 (owner, 2 Dec).
        if CharacterEncoding.holdsISO2022Designation(raw.utf8) {
            guard raw.unicodeScalars.allSatisfy({ $0.value < 0x100 }) else {
                throw ParseError.unsupportedCharacterEncoding(declared: "ISO 2022-1994")
            }
            return try parse(Data(raw.unicodeScalars.map { UInt8($0.value) }))
        }
        var characterEncoding = try CharacterEncoding.detect(in: raw)
        // Decoded text is read as is, against the default set and the alternates MSH-18 names (#73).
        let alternates = CharacterEncoding.alternateNames(in: raw).compactMap(CharacterEncoding.from(mshField18:))
        guard ISO2022.canWrite(raw, defaultSet: characterEncoding, alternates: alternates) else {
            throw ParseError.unsupportedCharacterEncoding(declared: characterEncoding.wireValue)
        }
        // Text only an alternate writes, under an unvalued first repetition, is a switched message: ASCII is its
        // default (2.15.9.18 b; owner, 2 Dec), as on the Data path.
        if characterEncoding == .utf8, CharacterEncoding.declaredName(in: raw).map(CharacterEncoding.isUnvalued) == true,
           !alternates.isEmpty, !raw.unicodeScalars.allSatisfy(\.isASCII),
           ISO2022.canWrite(raw, defaultSet: .ascii, alternates: alternates) {
            characterEncoding = .ascii
        }
        return try parse(raw, characterEncoding: characterEncoding)
    }

    private func parse(_ raw: String, characterEncoding: CharacterEncoding) throws(ParseError) -> Message {
        guard !raw.isEmpty else { throw ParseError.emptyInput }

        // The lines as the policy ends them, each copied whole through a `Substring`. Whether
        // the input ended with a terminator is recorded on the message so serialise() can put
        // it back (P00 S1-1), and so is the terminator after each segment (#63).
        let read = Parser.lines(of: raw, policy: options.lineTerminator)
        let segmentStrings = read.lines.map(String.init)

        // Under .strict only \r ends a segment, so a line starting with \n is a CRLF line
        // ending, not a segment (.lenient has already ended the line there).
        if options.lineTerminator == .strict {
            if let index = segmentStrings.firstIndex(where: { $0.unicodeScalars.first == "\n" }) {
                throw ParseError.lineFeedAfterSegmentTerminator(position: index + 1)
            }
            // #33: a line feed followed by a segment ID and the field separator is a line
            // ending too. Any other line feed is data and is kept.
            if let position = Parser.segmentAfterBareLineFeed(in: segmentStrings) {
                throw ParseError.lineFeedAfterSegmentTerminator(position: position)
            }
            // So is a line feed as the last byte of the input: it ends the last segment.
            if raw.unicodeScalars.last == "\n" {
                throw ParseError.lineFeedAfterSegmentTerminator(position: segmentStrings.count + 1)
            }
        }

        guard !segmentStrings.isEmpty else { throw ParseError.missingMSH }

        // MSH must come first.
        let mshLine = segmentStrings[0]
        guard mshLine.hasPrefix("MSH") else { throw ParseError.missingMSH }

        // MSH-1 is the field separator (the character right after "MSH").
        guard mshLine.count >= 8 else {
            throw ParseError.invalidMSH(reason: "too short")
        }
        let mshChars = Array(mshLine)
        let fieldSep = mshChars[3]

        // MSH-2 is four encoding characters (component, repetition, escape, subcomponent),
        // optionally followed by the v2.7+ truncation character, then the field separator
        // (P00 S1-2). MSH-2 is kept as one literal, so the fifth character round-trips; the
        // validator reports it where the version prints MSH-2 as four characters.
        let truncation: Character?
        if mshChars.count >= 9, mshChars[8].isDelimiter(fieldSep) {
            truncation = nil
        } else if mshChars.count >= 10, mshChars[9].isDelimiter(fieldSep) {
            truncation = mshChars[8]
        } else {
            throw ParseError.invalidMSH(reason: "MSH-2 not followed by field separator")
        }
        let encoding = EncodingCharacters(
            fieldSeparator: fieldSep,
            componentSeparator: mshChars[4],
            repetitionSeparator: mshChars[5],
            escapeCharacter: mshChars[6],
            subcomponentSeparator: mshChars[7]
        )
        // The truncation character cannot be the field separator, under any spelling, and must
        // not repeat any of the four.
        guard encoding.isValid, truncation.map({ $0 != fieldSep && !mshChars[4...7].contains($0) }) ?? true else {
            throw ParseError.invalidMSH(reason: "encoding characters not distinct")
        }

        // Parse all segments.
        var segments: [Segment] = []
        var terminators: [SegmentTerminator] = []
        for (i, segLine) in segmentStrings.enumerated() {
            if segLine.isEmpty { continue }   // tolerate blank lines mid-message
            let separatorSegment = Parser.isSeparatorLine(segLine[...], at: i, fieldSeparator: fieldSep)
            let segment = try parseSegment(segLine, encoding: encoding, separatorSegment: separatorSegment)
            // Enforce strict mode: if the registry returned `.unknown`, the
            // segment ID is not in the codegen-emitted typed-segment table.
            // Under `allowUnknownSegments: false` we reject it.
            if !options.allowUnknownSegments, case .unknown(let unk) = segment {
                throw ParseError.unknownSegment(id: unk.segmentID, position: i + 1)
            }
            segments.append(segment)
            // A last line with no terminator repeats the one before it (see Message.segmentTerminators).
            terminators.append(read.terminators[i] ?? terminators.last ?? .carriageReturn)
        }

        // Determine version from MSH-12 (or override). Read it off the
        // unified Segment.fields accessor so we don't care whether the MSH
        // came back as .typed (hydrated) or .unknown (fallback).
        let version: Version
        if let override = options.versionOverride {
            version = override
        } else {
            let msh12 = segments.first.flatMap { $0.segmentID == "MSH" ? $0.field(12) : nil }
            switch Version.reading(msh12: msh12, subcomponentSeparator: encoding.subcomponentSeparator) {
            case .recognised(let declared):
                version = declared
            case .unresolved(let vid1):
                // MSH-12 is populated but names no modelled version. Strict
                // parsing rejects it; otherwise parse against v2.5.1 and let
                // the Validator report `versionNotRecognised` (ADR-018).
                if options.rejectUnknownVersion {
                    throw ParseError.unsupportedVersion(found: vid1)
                }
                version = .v2_5_1
            case .empty:
                // No MSH or an empty MSH-12: fall back to v2.5.1 in every
                // mode. MSH-12 is required, so the Validator's required-field
                // check reports it; this is not a parser concern.
                version = .v2_5_1
            }
        }

        var message = Message(
            version: version,
            encodingCharacters: encoding,
            segments: segments,
            characterEncoding: characterEncoding,
            locale: locale
        )
        message.trailingSegmentTerminator = Parser.endsWithTerminator(raw, policy: options.lineTerminator)
        message.segmentTerminators = terminators
        return message
    }

    // MARK: - Shared slices

    /// The lines of `text` as slices of it, with the terminator that ended each: nil only for a
    /// final line with none. Under `.strict` a line ends at `\r`; under `.lenient` at `\r\n` (one
    /// terminator), `\n` or `\r`. Empty lines are kept; the empty entry after a final terminator
    /// is not. The walk is over scalars, not Characters: `"\r\n"` is one Character in Swift, so a
    /// Character split would fold a CRLF line into the segment before it (P00 S1-3).
    static func lines(of text: String, policy: LineTerminatorPolicy)
        -> (lines: [Substring], terminators: [SegmentTerminator?]) {
        let scalars = text.unicodeScalars
        let lenient = policy == .lenient
        var lines: [Substring] = []
        var terminators: [SegmentTerminator?] = []
        var start = scalars.startIndex
        var i = start
        while i < scalars.endIndex {
            let scalar = scalars[i]
            if scalar == "\r" || lenient && scalar == "\n" {
                lines.append(text[start..<i])
                i = scalars.index(after: i)
                if lenient, scalar == "\r", i < scalars.endIndex, scalars[i] == "\n" {
                    i = scalars.index(after: i)
                    terminators.append(.carriageReturnLineFeed)
                } else {
                    terminators.append(scalar == "\r" ? .carriageReturn : .lineFeed)
                }
                start = i
            } else {
                i = scalars.index(after: i)
            }
        }
        if start < scalars.endIndex {
            lines.append(text[start...])
            terminators.append(nil)
        }
        return (lines, terminators)
    }

    /// The lines of `text` as slices of it: ``lines(of:policy:)`` without the terminators.
    static func lineSlices(of text: String, policy: LineTerminatorPolicy) -> [Substring] {
        lines(of: text, policy: policy).lines
    }

    /// Whether `text` ends with a line terminator: its last scalar is `\r`, or under
    /// `.lenient` `\r` or `\n`.
    static func endsWithTerminator(_ text: String, policy: LineTerminatorPolicy) -> Bool {
        let last = text.unicodeScalars.last
        return last == "\r" || policy == .lenient && last == "\n"
    }

    /// The segment ID and the fields of `line`, as slices of it; nil when the line has fewer
    /// than three characters. `fields` excludes the ID. For a separator segment `fields[0]` is
    /// the line's fourth character and `fields[1]` the encoding characters, then the rest; a
    /// line with no field separator after its ID has no fields.
    static func fieldSlices(
        of line: Substring,
        encoding: EncodingCharacters,
        separatorSegment: Bool
    ) -> (id: Substring, fields: [Substring])? {
        // The fourth character's index, or the end index when the line is three characters long.
        guard let fourth = line.index(line.startIndex, offsetBy: 3, limitedBy: line.endIndex) else {
            return nil
        }

        // A segment ID is three characters (v2.5.1 section 2.5.2, p. 2-6) and the site picks the
        // delimiters (section 2.5.4, p. 2-11). A separator segment's ID is its first three. With
        // any other line the ID runs to the first field separator (the whole line when there is
        // none), so a malformed line keeps every character and the validator reports it (1014).
        // A letter or digit can stand inside an ID, so with one as the separator the ID is the
        // first three characters when the line is three long or its fourth is the separator.
        // ASCII only: Appendix A's IDs are ASCII letters and digits, so `é` cannot stand in one.
        let separator = encoding.fieldSeparator
        let alphanumericSeparator = separator.isASCII && (separator.isLetter || separator.isNumber)
        let threeCharacterID = separatorSegment
            || alphanumericSeparator && (fourth == line.endIndex || line[fourth].isDelimiter(separator))
        let idEnd = threeCharacterID ? fourth : (line.firstIndex { $0.isDelimiter(separator) } ?? line.endIndex)
        let id = line[..<idEnd]

        // No field separator after the ID ("BHS" alone, or a line without one): no fields.
        guard idEnd < line.endIndex else { return (id, []) }
        // Slices of `line`, not copies: each value is copied once, as a subcomponent's String.
        let afterSeparator = line[line.index(after: idEnd)...]
        let fields = afterSeparator.split(omittingEmptySubsequences: false) { $0.isDelimiter(separator) }
        // MSH-1 (BHS-1, FHS-1) is the separator itself, the fourth character; MSH-2 follows.
        return separatorSegment ? (id, [line[idEnd..<afterSeparator.startIndex]] + fields) : (id, fields)
    }

    /// Whether line `index` (0-based, blank lines counted) of a message is a separator segment:
    /// the first line, a BHS or FHS line, or a later line starting MSH whose fourth character is
    /// the message's field separator (MSH-1, v2.5.1 section 2.5.4); `MSHX|1|2` is an ordinary line.
    /// BHS and FHS name their own separator in theirs (BHS-1, FHS-1).
    static func isSeparatorLine(_ line: Substring, at index: Int, fieldSeparator: Character) -> Bool {
        let id = line.prefix(3)
        return index == 0 || id == "BHS" || id == "FHS"
            || id == "MSH" && line.dropFirst(3).first?.isDelimiter(fieldSeparator) == true
    }

    /// A field's repetitions, empty ones kept: an empty field is one empty repetition.
    static func repetitionSlices(of field: Substring, encoding: EncodingCharacters) -> [Substring] {
        field.split(omittingEmptySubsequences: false) { $0.isDelimiter(encoding.repetitionSeparator) }
    }

    /// A repetition's components, empty ones kept.
    static func componentSlices(of repetition: Substring, encoding: EncodingCharacters) -> [Substring] {
        repetition.split(omittingEmptySubsequences: false) { $0.isDelimiter(encoding.componentSeparator) }
    }

    /// A component's subcomponents, empty ones kept.
    static func subcomponentSlices(of component: Substring, encoding: EncodingCharacters) -> [Substring] {
        component.split(omittingEmptySubsequences: false) { $0.isDelimiter(encoding.subcomponentSeparator) }
    }

    // MARK: - Segment parsing

    /// Segments whose field 1 IS the field separator and field 2 the encoding characters
    /// (HL7 v2 §2.x: MSH-1/MSH-2, and identically BHS-1/BHS-2 and FHS-1/FHS-2 for the batch
    /// and file envelopes). Sprint 0 §3C: before this, an envelope line inside a message was
    /// numbered plainly, so every BHS/FHS field read one position off the spec.
    static func isSeparatorSegment(_ segmentID: String) -> Bool {
        segmentID == "MSH" || segmentID == "BHS" || segmentID == "FHS"
    }

    func parseSegment(
        _ line: String,
        encoding: EncodingCharacters,
        separatorSegment: Bool
    ) throws(ParseError) -> Segment {
        guard let slices = Parser.fieldSlices(of: line[...], encoding: encoding, separatorSegment: separatorSegment) else {
            throw ParseError.invalidMSH(reason: "segment too short: '\(line)'")
        }
        let segmentID = String(slices.id)

        // MSH / BHS / FHS are special: the field separator IS field 1, so the fields are
        //   rawFields[0] = "MSH"  (segment ID)
        //   rawFields[1] = fieldSeparator (single character)
        //   rawFields[2] = encoding chars
        //   rawFields[3] = sending application
        //   ...
        // A line with no field separator after its ID is written back as its ID.
        let rawFields = [slices.id] + slices.fields

        // Parse each field. Index 0 (segment ID) stays as a placeholder empty field.
        var fields: [Field] = []
        for (i, rawField) in rawFields.enumerated() {
            if i == 0 {
                // Segment ID slot — not a real field, but keep array indices 1-based.
                fields.append(Field(repetitions: []))
            } else if separatorSegment && i == 1 {
                // MSH-1 (BHS-1, FHS-1) is the message's field separator as a single character:
                // a BHS or FHS line inside a message may spell another one there.
                fields.append(.scalar(String(encoding.fieldSeparator)))
            } else if separatorSegment && i == 2 {
                // MSH-2 (BHS-2, FHS-2) is the encoding characters (four, or five with the truncation character) as one literal value (no internal split).
                fields.append(.scalar(String(rawField)))
            } else {
                fields.append(parseField(rawField, encoding: encoding))
            }
        }

        let unknown = UnknownSegment(segmentID: segmentID, fields: fields)
        return SegmentRegistry.hydrate(unknown)
    }

    private func parseField(_ raw: Substring, encoding: EncodingCharacters) -> Field {
        if raw.isEmpty {
            return .scalar("")
        }
        let reps = Parser.repetitionSlices(of: raw, encoding: encoding)
                       .map { parseRepetition($0, encoding: encoding) }
        return Field(repetitions: reps)
    }

    private func parseRepetition(_ raw: Substring, encoding: EncodingCharacters) -> Repetition {
        let comps = Parser.componentSlices(of: raw, encoding: encoding)
                        .map { parseComponent($0, encoding: encoding) }
        return Repetition(components: comps)
    }

    private func parseComponent(_ raw: Substring, encoding: EncodingCharacters) -> Component {
        let subs = Parser.subcomponentSlices(of: raw, encoding: encoding)
                       .map { part -> Subcomponent in
                           let text = String(part)
                           // #13: keep the wire text of an escaped value. One scan finds the escape
                           // character; a value without one is its own decoded form.
                           guard text.contains(where: { $0.isDelimiter(encoding.escapeCharacter) }) else {
                               return Subcomponent(text, wire: nil)
                           }
                           return Subcomponent(EscapeSequences.decode(text, encoding: encoding),
                                               wire: WireText(text: text, escape: encoding.escapeCharacter))
                       }
        return Component(subcomponents: subs)
    }

    // MARK: - Line feeds under .strict

    /// The 1-based position the segment after the first bare line feed would have: a `\n`
    /// followed by three ASCII letters or digits and the field separator (the fourth byte
    /// of the first line). Nil when no line feed stands where a terminator would.
    static func segmentAfterBareLineFeed(in lines: [String]) -> Int? {
        guard let first = lines.first, first.utf8.count > 3 else { return nil }
        let separator = first.utf8[first.utf8.index(first.utf8.startIndex, offsetBy: 3)]
        func isIDByte(_ byte: UInt8) -> Bool {
            (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x30 && byte <= 0x39)
        }
        for (index, line) in lines.enumerated() where line.utf8.contains(0x0A) {
            let bytes = Array(line.utf8)
            for at in bytes.indices where bytes[at] == 0x0A && at + 4 < bytes.count {
                if bytes[at + 4] == separator, bytes[(at + 1)...(at + 3)].allSatisfy(isIDByte) {
                    return index + 2
                }
            }
        }
        return nil
    }
}

// Batch envelopes: the FHS, BHS, BTS and FTS lines BatchParser keeps beside each batch.
extension Parser {
    /// The delimiters an FHS or BHS line declares, or nil when they cannot be read: the field
    /// separator after the ID, then four distinct encoding characters (a fifth, the v2.7+
    /// truncation character, is allowed when it repeats none of them, as in MSH-2), then the end
    /// of the line or the field separator.
    static func headerDelimiters(_ line: String) -> EncodingCharacters? {
        let chars = Array(line)
        guard chars.count >= 8 else { return nil }
        let separator = chars[3]
        let encodingEnd = chars.count > 8 && !chars[8].isDelimiter(separator) ? 9 : 8
        guard chars.count == encodingEnd || chars[encodingEnd].isDelimiter(separator) else { return nil }
        let encoding = EncodingCharacters(fieldSeparator: separator, componentSeparator: chars[4],
                                          repetitionSeparator: chars[5], escapeCharacter: chars[6],
                                          subcomponentSeparator: chars[7])
        // The truncation character (v2.7.1 section 2.5.5.2) cannot be the separator, under any
        // spelling, and must not repeat any of the four, the check MSH-2 makes.
        guard encoding.isValid,
              encodingEnd == 8 || (chars[8] != separator && !chars[4...7].contains(chars[8])) else { return nil }
        return encoding
    }

    /// One envelope line as a segment. FHS and BHS use their own delimiters when they can be
    /// read, else `inherited`; BTS and FTS use `inherited`. Never throws: the line starts with
    /// its three-character ID, and a header with no separator becomes a segment with no fields.
    static func envelopeSegment(_ line: String, inherited: EncodingCharacters) -> Segment {
        let id = String(line.prefix(3))
        let header = id == "FHS" || id == "BHS"
        let encoding = header ? headerDelimiters(line) ?? inherited : inherited
        let parsed = try? Parser().parseSegment(line, encoding: encoding, separatorSegment: header)
        return parsed ?? .unknown(UnknownSegment(segmentID: id, fields: [Field(repetitions: [])]))
    }
}
