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
    /// in a single batch file are expected to share the same charset.
    public func parse(_ data: Data) throws(ParseError) -> BatchFile {
        var faults: [(fault: CharacterSetFault, scalar: Int)] = []
        let (decoded, detected) = try Parser.decodeWirePayload(data, rejectFaults: options.rejectCharacterSetFaults) { faults = $0 }
        return try parseString(decoded, wide: detected.isWide ? detected : nil, faults: faults)
    }

    /// Parse a batch from an already-decoded string.
    public func parse(_ raw: String) throws(ParseError) -> BatchFile {
        try parseString(raw)
    }

    /// `wide`: the UTF-16 or UTF-32 form the bytes were read in, which each message keeps where its
    /// MSH-18 names that form, bare `UNICODE`, or nothing: from text alone it would take big-endian
    /// or UTF-8 (#70).
    private func parseString(_ raw: String, wide: CharacterEncoding? = nil,
                             faults: [(fault: CharacterSetFault, scalar: Int)] = []) throws(ParseError) -> BatchFile {
        // The lines as `Parser` ends them under the same policy (#43): `\r\n`, `\n` and `\r`
        // under `.lenient`, `\r` alone under `.strict`.
        let slices = Parser.lineSlices(of: raw, policy: options.lineTerminator).filter { !$0.isEmpty }
        let lines = slices.map(String.init)
        // Each switching fault a lenient read passed, by line and scalar within it (#73).
        let faultsByLine = Self.faultsByLine(faults, in: raw, lines: slices)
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
        var currentMessageLines: [Int] = []
        let parser = Parser(options: options)

        func closeMessage() throws(ParseError) {
            guard !currentMessageSegments.isEmpty else { return }
            let wire = currentMessageSegments.joined(separator: "\r") + "\r"
            var message = try parser.parse(wire)
            // A fault's place in the message: the scalars of the lines before its own, each with its `\r`.
            var before = 0
            for (line, position) in zip(currentMessageSegments, currentMessageLines) {
                for (fault, offset) in faultsByLine[position] ?? [] {
                    message.characterSetFaults.append(CharacterSetFaultRecord(
                        fault: fault, location: Parser.location(ofScalar: before + offset, in: wire,
                                                                fieldSeparator: message.encodingCharacters.fieldSeparator)))
                }
                before += line.unicodeScalars.count + 1
            }
            currentMessageLines.removeAll(keepingCapacity: true)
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
                currentMessageLines.append(position)
            default:
                currentMessageSegments.append(line)
                currentMessageLines.append(position)
            }
        }
        try closeBatch()

        return BatchFile(fileHeader: fileHeader, batches: batches, fileTrailer: fileTrailer,
                         envelopeOrderFindings: findings)
    }

    /// Each fault, keyed by the index (among `lines`, slices of `raw`) of the line holding its scalar, with the
    /// scalar's offset in that line. A fault on a line terminator goes to the line it ends (#73).
    static func faultsByLine(_ faults: [(fault: CharacterSetFault, scalar: Int)], in raw: String,
                             lines: [Substring]) -> [Int: [(CharacterSetFault, Int)]] {
        guard !faults.isEmpty else { return [:] }
        var starts: [Int] = []
        var position = 0
        var previous = raw.startIndex
        for line in lines {
            position += raw.unicodeScalars.distance(from: previous, to: line.startIndex)
            starts.append(position)
            previous = line.startIndex
        }
        var byLine: [Int: [(CharacterSetFault, Int)]] = [:]
        for (fault, scalar) in faults {
            guard let line = starts.lastIndex(where: { $0 <= scalar }) else { continue }
            let length = lines[line].unicodeScalars.count
            byLine[line, default: []].append((fault, min(scalar - starts[line], length)))
        }
        return byLine
    }
}
