// BatchParser.swift
// HL7 v2 batch / file grammar — recognise FHS / BHS / BTS / FTS framing
// and split into individual `Message` values. The bare `Parser` treats
// a stream with multiple MSH segments as one `Message` with multiple
// MSH segments inside; `BatchParser` is the explicit-batch alternative
// for callers that want each message returned separately. v0.3-T2.

import Foundation

/// A parsed HL7 v2 batch / file. The HL7 v2 batch grammar is
/// optionally-nested: a file may contain zero or more batches, each
/// batch contains zero or more messages. `FHS` / `FTS` mark the file
/// boundary; `BHS` / `BTS` mark each batch boundary. All four markers
/// are optional — a batch file may carry only MSH segments, or only
/// BHS+MSH+BTS, or the full FHS+BHS+...+BTS+FTS envelope.
///
/// Each envelope line is also parsed into a typed segment
/// (``fileHeaderSegment`` and its siblings); an envelope line out of the
/// grammar's order is kept, not dropped, and ``BatchValidator`` reports it.
public struct BatchFile: Sendable, Equatable, Hashable {
    /// The `FHS` segment as a raw wire string (without the trailing
    /// segment terminator), or `nil` if the file had no FHS.
    public let fileHeader: String?

    /// Batch groups in document order. A bare-MSH stream with no BHS
    /// markers produces a single ``BatchGroup`` with `header == nil`,
    /// `trailer == nil`, and one or more messages.
    public let batches: [BatchGroup]

    /// The `FTS` segment as a raw wire string, or `nil` if absent.
    public let fileTrailer: String?

    /// ``fileHeader`` parsed into a segment (a typed `FHS`), with FHS-1 and FHS-2 numbered as
    /// MSH-1 and MSH-2 are; `nil` when the file has no FHS.
    public let fileHeaderSegment: Segment?

    /// ``fileTrailer`` parsed into a segment (a typed `FTS`), read with the FHS delimiters,
    /// else the first message's, else the defaults; `nil` when the file has no FTS.
    public let fileTrailerSegment: Segment?

    /// Envelope lines out of the order `[FHS] { [BHS] { [MSH ...] } [BTS] } [FTS]` prints, in
    /// wire order. Only ``BatchParser`` records them; ``BatchValidator`` reports them.
    let envelopeOrderFindings: [EnvelopeOrderFinding]

    public init(fileHeader: String?, batches: [BatchGroup], fileTrailer: String?) {
        self.init(fileHeader: fileHeader, batches: batches, fileTrailer: fileTrailer, envelopeOrderFindings: [])
    }

    init(fileHeader: String?, batches: [BatchGroup], fileTrailer: String?, envelopeOrderFindings: [EnvelopeOrderFinding]) {
        self.fileHeader = fileHeader
        self.batches = batches
        self.fileTrailer = fileTrailer
        self.envelopeOrderFindings = envelopeOrderFindings
        let inherited = batches.lazy.flatMap(\.messages).first?.encodingCharacters ?? .default
        fileHeaderSegment = fileHeader.map { Parser.envelopeSegment($0, inherited: inherited) }
        let trailerDelimiters = fileHeader.flatMap(Parser.headerDelimiters) ?? inherited
        fileTrailerSegment = fileTrailer.map { Parser.envelopeSegment($0, inherited: trailerDelimiters) }
    }

    /// The delimiters ``fileHeaderSegment`` and ``fileTrailerSegment`` are read with: the FHS's own,
    /// else the first message's, else the defaults (#86).
    var envelopeEncoding: EncodingCharacters {
        fileHeader.flatMap(Parser.headerDelimiters) ?? batches.lazy.flatMap(\.messages).first?.encodingCharacters ?? .default
    }

    /// Convenience: flat list of every message across every batch
    /// group, in document order.
    public var allMessages: [Message] {
        batches.flatMap(\.messages)
    }
}

/// A single batch within a ``BatchFile``. May carry zero or more
/// messages between an optional `BHS` and an optional `BTS`.
public struct BatchGroup: Sendable, Equatable, Hashable {
    /// The `BHS` segment as a raw wire string, or `nil` if absent.
    public let header: String?
    /// Parsed messages between this batch's header and trailer, in
    /// document order.
    public let messages: [Message]
    /// The `BTS` segment as a raw wire string, or `nil` if absent.
    public let trailer: String?

    /// ``header`` parsed into a segment (a typed `BHS`), with BHS-1 and BHS-2 numbered as
    /// MSH-1 and MSH-2 are; `nil` when the batch has no BHS.
    public let headerSegment: Segment?

    /// ``trailer`` parsed into a segment (a typed `BTS`), read with the BHS delimiters, else
    /// the first message's, else the defaults; `nil` when the batch has no BTS.
    public let trailerSegment: Segment?

    public init(header: String?, messages: [Message], trailer: String?) {
        self.header = header
        self.messages = messages
        self.trailer = trailer
        let inherited = messages.first?.encodingCharacters ?? .default
        headerSegment = header.map { Parser.envelopeSegment($0, inherited: inherited) }
        let trailerDelimiters = header.flatMap(Parser.headerDelimiters) ?? inherited
        trailerSegment = trailer.map { Parser.envelopeSegment($0, inherited: trailerDelimiters) }
    }

    /// The delimiters ``headerSegment`` and ``trailerSegment`` are read with: the BHS's own, else
    /// the first message's, else the defaults (#86).
    var envelopeEncoding: EncodingCharacters {
        header.flatMap(Parser.headerDelimiters) ?? messages.first?.encodingCharacters ?? .default
    }
}

/// An envelope line out of the batch file grammar's order, as ``BatchParser`` met it.
struct EnvelopeOrderFinding: Sendable, Equatable, Hashable {
    enum Reason: Sendable, Equatable, Hashable {
        /// An FHS that is not the first line of the file (a second FHS included).
        case fileHeaderNotFirst
        /// An FTS after the file's first FTS.
        case secondFileTrailer
        /// The first line after the file's first FTS that is not itself an FTS.
        case afterFileTrailer
    }
    let segmentID: String
    /// Its occurrence among the file's lines with this segment ID, from 1.
    let occurrence: Int
    /// The line as it came, so nothing is lost.
    let line: String
    let reason: Reason
}

/// Parses an HL7 v2 batch / file stream into a structured ``BatchFile``.
///
/// `BatchParser` walks the input segment-by-segment, recognising the
/// FHS / BHS / BTS / FTS framing markers and grouping the message
/// segments between them. Each message run is passed through ``Parser``
/// for the per-message structural parse (so character-encoding detection,
/// composite parsing, escape-sequence decoding, etc. all behave
/// identically to `Parser.parse(_:)`).
///
/// The bare ``Parser`` keeps its v0.1.0 behaviour of treating a stream
/// with multiple MSH segments as one ``Message`` with multiple MSH
/// segments inside (pinned by `ParseErrorTests.multipleMSHSegmentsAcceptedAsIs`).
/// `BatchParser` is the opt-in alternative when the caller wants those
/// MSH-starting runs split into separate messages.
///
/// Each envelope line is also parsed into a typed segment
/// (``BatchFile/fileHeaderSegment`` and its siblings); an envelope line out
/// of the grammar's order is kept, not dropped, and ``BatchValidator``
/// reports it.
public struct BatchParser: Sendable {
    public let options: ParserOptions

    public init(options: ParserOptions = .default) {
        self.options = options
    }

    /// Parse a batch from raw bytes. Encoding handling mirrors
    /// ``Parser/parse(_:)-(Data)``: BOM stripping, NUL rejection, MSH-18
    /// detection. The MSH-18 detection probes the *first* message in
    /// the stream (the first MSH after any FHS / BHS) — all messages
    /// in a single batch file are expected to share the same charset. A
    /// file that switches character sets (ISO 2022 or HL7's switching
    /// escapes, or a first message naming an ISO 2022 set) is read message
    /// by message instead, each under its own MSH-18, MSH-20 and MSH-12, as
    /// ``Parser/parse(_:)-(Data)`` reads it alone; a switching fault in an
    /// envelope line is not kept, and a strict error's byte offset counts
    /// from after a byte-order mark, as the parser's does (#73).
    public func parse(_ data: Data) throws(ParseError) -> BatchFile {
        // A file that switches character sets is read message by message, each under its own MSH-18, MSH-20 and
        // MSH-12, as `Parser.parse(_:)` reads it alone (#73).
        if let switched = try Self.switchedMessages(data, options: options) {
            return try parseString(switched.text, readings: switched.readings)
        }
        let (decoded, detected) = try Parser.decodeWirePayload(data)
        return try parseString(decoded, wide: detected.isWide ? detected : nil)
    }

    /// Parse a batch from an already-decoded string.
    public func parse(_ raw: String) throws(ParseError) -> BatchFile {
        try parseString(raw)
    }

    /// `wide`: the UTF-16 or UTF-32 form the bytes were read in, which each message keeps where its
    /// MSH-18 names that form, bare `UNICODE`, or nothing: from text alone it would take big-endian
    /// or UTF-8 (#70).
    private func parseString(_ raw: String, wide: CharacterEncoding? = nil,
                             readings: [MessageReading]? = nil) throws(ParseError) -> BatchFile {
        // The lines as `Parser` ends them under the same policy (#43): `\r\n`, `\n` and `\r`
        // under `.lenient`, `\r` alone under `.strict`.
        let lines = Parser.lineSlices(of: raw, policy: options.lineTerminator)
            .filter { !$0.isEmpty }
            .map(String.init)
        var nextReading = 0
        guard !lines.isEmpty else { throw ParseError.emptyInput }
        // Under `.strict` a line feed standing as a terminator is rejected as `Parser` rejects
        // it. `Parser` checks each message's lines against the message's own separator; here,
        // a line starting with one, an envelope line (against its own fourth character) and
        // the file's last byte, which the `\r` added to each message would hide.
        if options.lineTerminator == .strict {
            let envelope = ["FHS", "BHS", "BTS", "FTS"]
            let line = lines.firstIndex { line in
                line.unicodeScalars.first == "\n"
                    || envelope.contains { line.hasPrefix($0) } && Parser.segmentAfterBareLineFeed(in: [line]) != nil
            }
            if let position = line ?? (raw.unicodeScalars.last == "\n" ? lines.count : nil) {
                throw ParseError.lineFeedAfterSegmentTerminator(position: position + 1)
            }
        }

        var fileHeader: String? = nil
        var fileTrailer: String? = nil
        var batches: [BatchGroup] = []
        var currentBHS: String? = nil
        var currentMessages: [Message] = []
        var currentMessageSegments: [String] = []
        let parser = Parser(options: options)

        func closeMessage() throws(ParseError) {
            guard !currentMessageSegments.isEmpty else { return }
            let wire = currentMessageSegments.joined(separator: "\r") + "\r"
            var message: Message
            if let readings, wire.hasPrefix("MSH"), nextReading < readings.count {
                // Read already, in the set it was decoded in: a lenient fault's U+FFFD is no reason to refuse it.
                let reading = readings[nextReading]
                nextReading += 1
                message = try parser.parse(wire, characterEncoding: reading.characterEncoding)
                message.characterSetFaults = reading.faults
                message.switchingRead = reading.scheme
            } else {
                message = try parser.parse(wire)
            }
            if let wide {
                // Every message of a UTF-16 or UTF-32 batch is in that form, as `Parser.parse(_:)`
                // would refuse its bytes alone if its MSH-18 named another set.
                let declared = CharacterEncoding.declaredName(in: wire) ?? ""
                guard wide.isNamed(by: declared) else { throw ParseError.unsupportedCharacterEncoding(declared: declared) }
                message.characterEncoding = wide
            }
            currentMessages.append(message)
            currentMessageSegments.removeAll(keepingCapacity: true)
        }

        func closeBatch(trailer: String? = nil) throws(ParseError) {
            try closeMessage()
            let hasContent = currentBHS != nil || !currentMessages.isEmpty || trailer != nil
            if hasContent {
                batches.append(BatchGroup(
                    header: currentBHS,
                    messages: currentMessages,
                    trailer: trailer
                ))
            }
            currentBHS = nil
            currentMessages.removeAll(keepingCapacity: true)
        }

        var findings: [EnvelopeOrderFinding] = []
        var occurrences: [String: Int] = [:]
        var afterTrailerReported = false
        // The field separator of the last MSH, BHS and FHS read, each kept apart.
        var separators: [String: Character] = [:]

        for (position, line) in lines.enumerated() {
            // Segment IDs are 3 ASCII characters; anything shorter is
            // malformed — treat it as a body segment so `Parser` can
            // raise the appropriate error when the message closes.
            let prefix = line.prefix(3)
            let fourth = line.dropFirst(3).first
            // BTS and FTS name no separator of their own (the attribute tables, v2.5.1 sections
            // 2.15.3 and 2.15.7, print no separator field). A line starting with one is a trailer
            // when it is that ID alone or its fourth character is the separator of the last MSH,
            // BHS or FHS read, `|` before any. Otherwise (`BTSX|1`) it is a body line, under the ID
            // the parser reads: split on the last MSH's separator.
            let known = separators.isEmpty ? ["|"] : Array(separators.values)
            let bodyLine = (prefix == "BTS" || prefix == "FTS")
                && fourth.map { fourth in !known.contains { fourth.isDelimiter($0) } } == true
            let id = bodyLine ? line.prefix { !$0.isDelimiter(separators["MSH"] ?? "|") } : prefix
            if id == "MSH" || id == "BHS" || id == "FHS", let fourth { separators[String(id)] = fourth }
            let occurrence = (occurrences[String(id)] ?? 0) + 1
            occurrences[String(id)] = occurrence
            let reason: EnvelopeOrderFinding.Reason? =
                id == "FHS" && position > 0 ? .fileHeaderNotFirst
                : id == "FTS" && fileTrailer != nil ? .secondFileTrailer
                : fileTrailer != nil && !afterTrailerReported ? .afterFileTrailer
                : nil
            if let reason {
                findings.append(EnvelopeOrderFinding(segmentID: String(id), occurrence: occurrence, line: line, reason: reason))
                if reason == .afterFileTrailer { afterTrailerReported = true }
            }
            switch id {
            case "FHS":
                if fileHeader == nil { fileHeader = line }
            case "FTS":
                try closeBatch()
                if fileTrailer == nil { fileTrailer = line }
            case "BHS":
                try closeBatch()
                currentBHS = line
            case "BTS":
                try closeBatch(trailer: line)
            case "MSH":
                try closeMessage()
                currentMessageSegments.append(line)
            default:
                currentMessageSegments.append(line)
            }
        }
        try closeBatch()

        return BatchFile(fileHeader: fileHeader, batches: batches, fileTrailer: fileTrailer,
                         envelopeOrderFindings: findings)
    }

    /// How one message of a switched file was read: its character set, its faults where they lie, and its scheme (#73).
    struct MessageReading: Sendable {
        let characterEncoding: CharacterEncoding
        let faults: [CharacterSetFaultRecord]
        let scheme: CharacterSetSwitching?
    }

    /// A file holding ISO 2022 or HL7 switching escapes, or whose first message names an ISO 2022 set, read message by
    /// message: its decoded text, and each message's reading in order. `nil` for any other file, read as one. Lines are
    /// split on bytes (a switched run holds no CR or LF); an MSH line starts a message running to the next MSH or
    /// envelope line, and an envelope line is read alone, in the first message's set or with its escapes. A switching
    /// fault in an envelope line is not kept: a batch header is no ``Message``.
    static func switchedMessages(_ data: Data, options: ParserOptions) throws(ParseError)
        -> (text: String, readings: [MessageReading])? {
        let payload = data.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(data.dropFirst(3)) : data
        guard !payload.isEmpty, CharacterEncoding.wideForm(of: payload) == nil else { return nil }
        let head = CharacterEncoding.iso8859_1.decode(payload.prefix(8192)) ?? ""
        let isoDefault = (try? CharacterEncoding.declaredSet(in: head)).map { ISO2022.base(of: $0) != $0 } ?? false
        guard isoDefault || CharacterEncoding.holdsISO2022Designation(payload)
            || ISO2022.holdsHL7Switch(payload, escape: ISO2022.headerEscape(payload)) else { return nil }
        let bytes = [UInt8](payload)
        func starts(_ at: Int, with id: String) -> Bool { bytes[at...].starts(with: Array(id.utf8)) }
        // Chunks: (range, whether a message).
        var chunks: [(range: Range<Int>, message: Bool)] = []
        var current: (start: Int, message: Bool)?
        var line = 0
        while line < bytes.count {
            var end = line
            while end < bytes.count, bytes[end] != 0x0D, bytes[end] != 0x0A { end += 1 }
            let message = starts(line, with: "MSH")
            if message || ["FHS", "BHS", "BTS", "FTS"].contains(where: { starts(line, with: $0) }) {
                if let current { chunks.append((current.start..<line, current.message)) }
                current = (line, message)
            } else if current == nil {
                current = (line, false)
            }
            line = end
            while line < bytes.count, bytes[line] == 0x0D || bytes[line] == 0x0A { line += 1 }
        }
        if let current { chunks.append((current.start..<bytes.count, current.message)) }
        var text = ""
        var readings: [MessageReading] = []
        var firstSet: CharacterEncoding?
        if let first = chunks.first(where: \.message) {
            firstSet = (try? Parser.readWirePayload(Data(bytes[first.range]), rejectFaults: false))?.characterEncoding
        }
        for chunk in chunks {
            let part = Data(bytes[chunk.range])
            guard chunk.message else {
                text += CharacterEncoding.holdsISO2022Designation(part) ? ISO2022.probe(part, hl7: false)
                    : (firstSet ?? .utf8).decode(part) ?? ISO2022.probe(part, hl7: false)
                continue
            }
            let read: (decoded: String, characterEncoding: CharacterEncoding, switched: SwitchedRead?)
            do {
                read = try Parser.readWirePayload(part, rejectFaults: options.rejectCharacterSetFaults)
            } catch .characterSetFault(let fault, let byte) {
                throw ParseError.characterSetFault(fault, atByte: chunk.range.lowerBound + byte)
            } catch .truncatedMessage(let byte) {
                throw ParseError.truncatedMessage(atByte: chunk.range.lowerBound + byte)
            } catch {
                throw error
            }
            let separator = read.decoded.dropFirst(3).first ?? "|"
            let faults = read.switched.map { Parser.records($0.faults, in: read.decoded, fieldSeparator: separator) } ?? []
            readings.append(MessageReading(characterEncoding: read.characterEncoding, faults: faults, scheme: read.switched?.scheme))
            text += read.decoded
        }
        return (text, readings)
    }
}
