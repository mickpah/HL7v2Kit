// StreamingBatchParser.swift
// Incremental, memory-bounded variant of `BatchParser`. Consumes bytes
// in arbitrary chunks via `feed(_:)` and yields complete `Message`
// values as soon as each MSH-starting run closes. Designed for
// very-large historical-extract files that don't fit comfortably in
// memory. v0.3-S1.

import Foundation

/// Streaming parser for HL7 v2 batch files. Operates on incremental
/// byte chunks via ``StreamingBatchParser/feed(_:)`` / ``finish()``
/// and emits ``Message`` values as soon as the next MSH (or batch
/// marker, or EOF) closes the current message run. Memory footprint
/// stays bounded by ``maxMessageBytes`` per in-flight message —
/// previously-emitted messages don't accumulate on the parser.
///
/// **Scope note**. Streaming mode flattens the batch grammar — FHS /
/// FTS / BHS / BTS markers are recognised (so they correctly close
/// any open message) but their wire strings are NOT preserved.
/// Callers that need the batch / file structure should use the
/// non-streaming ``BatchParser`` instead.
///
/// **Charset**. Each message is decoded by its own MSH-18, as
/// ``Parser/parse(_:)-(Data)`` decodes it: UTF-8 when MSH-18 is absent, empty or `""`, and
/// otherwise the ASCII-compatible set MSH-18 names; an unrecognised value throws
/// ``ParseError/unsupportedCharacterEncoding(declared:)``. A stream in UTF-16 or UTF-32, either
/// byte order, is found from its first bytes as ``BatchParser`` finds it (a byte-order mark, or
/// `MSH`, `FHS` or `BHS` spelt in that form) and is split on its code units: each message keeps
/// the form, and its MSH-18 must name it, `UNICODE`, or nothing. One form per stream.
public struct StreamingBatchParser: Sendable {
    public let options: ParserOptions
    /// The most bytes one message may hold, segment terminators excluded.
    /// A longer message is dropped and reported as
    /// ``ParseError/messageTooLarge(limit:)``.
    public let maxMessageBytes: Int

    /// Byte-level buffer for the in-progress segment. Drained on every
    /// CR, and on every LF under `.lenient`.
    private var segmentBuffer: [UInt8]
    /// Raw bytes of the terminated segment lines of the open message,
    /// decoded by its MSH-18 when an MSH / batch marker closes the run.
    private var messageSegments: [[UInt8]]
    /// Running byte offset, used for ``ParseError/truncatedMessage(atByte:)``
    /// reporting when a NUL is encountered mid-stream.
    private var bytesConsumed: Int
    /// Bytes in `messageSegments`, checked against `maxMessageBytes`.
    private var messageBytes: Int
    /// Input not yet read: the rest of a chunk after a failure.
    private var unread: [UInt8]
    /// Messages completed before a failure, returned first by the next call.
    private var ready: [Message]
    /// After a failure inside a message, its remaining lines are dropped
    /// until the next MSH or batch marker.
    private var skippingMessage: Bool
    /// The fourth character of the last MSH, BHS and FHS line read, keyed by the ID's first, each kept apart.
    private var separators: [UInt32: UInt32]
    /// The UTF-16 or UTF-32 form the stream is read in, or nil for any other set (#85).
    private var wide: WideForm?
    /// Whether the stream's first bytes have been read for its form.
    private var formDecided: Bool

    /// Segment IDs that start a new run: a message or a batch / file marker.
    private static let runStarts = ["MSH", "FHS", "FTS", "BHS", "BTS"].map(codePoints)
    private static let headers = ["MSH", "BHS", "FHS"].map(codePoints)
    private static let msh = codePoints("MSH"), bts = codePoints("BTS"), fts = codePoints("FTS")
    private static func codePoints(_ id: String) -> [UInt32] { id.unicodeScalars.map(\.value) }
    private static let utf8Mark: [UInt8] = [0xEF, 0xBB, 0xBF]

    /// - Parameters:
    ///   - options: parser options applied to each message.
    ///   - maxMessageBytes: the most bytes one message may hold; 64 MiB
    ///     by default. Pass `.max` for no limit.
    public init(options: ParserOptions = .default, maxMessageBytes: Int = 64 << 20) {
        self.options = options
        self.maxMessageBytes = maxMessageBytes
        self.messageBytes = 0
        self.segmentBuffer = []
        self.messageSegments = []
        self.bytesConsumed = 0
        self.unread = []
        self.ready = []
        self.skippingMessage = false
        self.separators = [:]
        self.wide = nil
        self.formDecided = false
    }

    /// Feed an incremental byte chunk. Returns any messages that
    /// completed based on the bytes received so far — typically zero
    /// or one per call, but can be more if a chunk spans multiple
    /// MSH-starting runs.
    ///
    /// Throws ``ParseError/truncatedMessage(atByte:)`` if a `0x00`
    /// byte is encountered (real HL7 v2 wire never carries NUL; in UTF-16
    /// or UTF-32, a code unit of 0, at its first byte), counting from the
    /// stream's first byte, a byte-order mark included; or the
    /// ``Parser`` error for a message that fails to parse, whose offsets
    /// count within that message.
    ///
    /// A failure loses only the failed message. The parser keeps the
    /// messages completed before it and the input after it, and the next
    /// call to ``feed(_:)`` or ``finish()`` returns those messages first
    /// and carries on reading. After a NUL, the message it falls in is
    /// dropped up to the next MSH or batch marker.
    public mutating func feed(_ bytes: Data) throws(ParseError) -> [Message] {
        unread.append(contentsOf: bytes)
        // Twelve bytes show a byte-order mark or a header in UTF-16 or UTF-32, fifteen after a UTF-8 mark.
        if !formDecided {
            guard unread.count >= (unread.starts(with: Self.utf8Mark) ? 15 : 12) else { return [] }
            decideForm()
        }
        return try read(finishing: false)
    }

    /// Close the stream. Flushes any unterminated trailing segment
    /// and emits any in-flight message. Call after the last
    /// ``feed(_:)``; if it throws, call it again to collect the
    /// messages that follow the failure. A UTF-16 or UTF-32 stream that
    /// ends inside a code unit throws ``ParseError/truncatedMessage(atByte:)``
    /// at the unit's first byte, and its message is dropped.
    public mutating func finish() throws(ParseError) -> [Message] {
        if !formDecided { decideForm() }
        return try read(finishing: true)
    }

    /// True if the parser holds input or messages not yet returned: a
    /// partial segment, an open MSH run, or what a failure kept for the
    /// next call. Useful for half-frame timeout detection.
    public var hasPending: Bool {
        !segmentBuffer.isEmpty || !messageSegments.isEmpty || !unread.isEmpty || !ready.isEmpty
    }

    // MARK: - Internals

    /// Reads `unread` and, at the end of the stream, closes the open
    /// message. On a failure, keeps the messages completed so far and
    /// the input after the failing byte for the next call.
    private mutating func read(finishing: Bool) throws(ParseError) -> [Message] {
        var emitted = ready
        ready = []
        var index = 0
        defer { unread.removeFirst(index) }
        do throws(ParseError) {
            if let wide {
                // Whole code units only: a unit split across chunks waits for its other bytes.
                while index + wide.width <= unread.count {
                    let start = index
                    index += wide.width
                    if let message = try step(unit: wide.unit(unread, at: start), from: start, in: wide) {
                        emitted.append(message)
                    }
                }
            } else {
                while index < unread.count {
                    let byte = unread[index]
                    index += 1
                    if let message = try step(byte) {
                        emitted.append(message)
                    }
                }
            }
            if finishing {
                if index < unread.count {
                    // The stream ends inside a code unit: its message is truncated, as at a NUL.
                    let at = bytesConsumed
                    index = unread.count
                    dropFailingMessage()
                    throw ParseError.truncatedMessage(atByte: at)
                }
                // A line feed as the stream's last character ends its last segment, as in `Parser`;
                // the `\r` added when the message closes would hide it.
                if options.lineTerminator == .strict, lastUnit(of: segmentBuffer) == 0x0A {
                    // The line after a `\r\n` is the one that starts with the line feed.
                    let position = messageSegments.count + (segmentBuffer.count == (wide?.width ?? 1) ? 1 : 2)
                    // A body line takes its message with it; a line that starts a run does
                    // not, and the open message is returned by the next call.
                    if !startsMessageRun(segmentBuffer) {
                        messageSegments.removeAll(keepingCapacity: true)
                        messageBytes = 0
                    }
                    segmentBuffer.removeAll(keepingCapacity: true)
                    throw ParseError.lineFeedAfterSegmentTerminator(position: position)
                }
                if let message = try flushPendingSegment() {
                    emitted.append(message)
                }
                if let message = try drainOpenMessage() {
                    emitted.append(message)
                }
            }
        } catch {
            ready = emitted + ready   // `classify` may have closed a message before throwing
            throw error
        }
        return emitted
    }

    private mutating func step(_ byte: UInt8) throws(ParseError) -> Message? {
        defer { bytesConsumed += 1 }
        switch byte {
        case 0x00:
            dropFailingMessage()
            throw ParseError.truncatedMessage(atByte: bytesConsumed)
        case 0x0D:
            return try flushPendingSegment()
        // Under `.strict` a line feed is not a terminator: it stays in its line, where
        // `Parser` or `classify` rejects one that stands as a terminator (#43).
        case 0x0A where options.lineTerminator == .lenient:
            return try flushPendingSegment()
        default:
            // While skipping, a segment ID is enough to spot the next run.
            if skippingMessage && segmentBuffer.count >= 3 && !startsMessageRun(segmentBuffer) {
                return nil
            }
            segmentBuffer.append(byte)
            if messageBytes + segmentBuffer.count > maxMessageBytes && overLimit() {
                dropFailingMessage()
                throw ParseError.messageTooLarge(limit: maxMessageBytes)
            }
            return nil
        }
    }

    /// ``step(_:)`` for one code unit of a UTF-16 or UTF-32 stream, whose bytes start at `start`
    /// in `unread`: a unit of 0 is a NUL, and 0x0D and 0x0A end a line as the bytes do (#85). No
    /// surrogate half is either, so no character is split.
    private mutating func step(unit: UInt32, from start: Int, in wide: WideForm) throws(ParseError) -> Message? {
        defer { bytesConsumed += wide.width }
        switch unit {
        case 0:
            dropFailingMessage()
            throw ParseError.truncatedMessage(atByte: bytesConsumed)
        case 0x0D:
            return try flushPendingSegment()
        case 0x0A where options.lineTerminator == .lenient:
            return try flushPendingSegment()
        default:
            if skippingMessage && segmentBuffer.count >= 3 * wide.width && !startsMessageRun(segmentBuffer) {
                return nil
            }
            segmentBuffer.append(contentsOf: unread[start..<(start + wide.width)])
            if messageBytes + segmentBuffer.count > maxMessageBytes && overLimit() {
                dropFailingMessage()
                throw ParseError.messageTooLarge(limit: maxMessageBytes)
            }
            return nil
        }
    }

    private mutating func flushPendingSegment() throws(ParseError) -> Message? {
        guard !segmentBuffer.isEmpty else { return nil }
        let line = segmentBuffer
        segmentBuffer.removeAll(keepingCapacity: true)
        return try classify(line)
    }

    private mutating func classify(_ line: [UInt8]) throws(ParseError) -> Message? {
        let id = head(of: line)
        if id.count > 3, Self.headers.contains(where: { id.starts(with: $0) }) {
            separators[id[0]] = id[3]
        }
        if id.starts(with: Self.msh) {
            // Start the new message before parsing the one it closes, so
            // a failure in the old message cannot lose this line.
            skippingMessage = false
            let closed = messageSegments
            messageSegments = [line]
            messageBytes = line.count
            return try parse(closed)
        }
        if startsMessageRun(line) {
            // Batch / file marker. Close any in-flight message; the
            // marker line itself is intentionally discarded — streaming
            // mode flattens to messages only.
            skippingMessage = false
            // Under `.strict` a marker line holding the lines after it (line feed endings) is
            // rejected, not discarded with them; `Parser` checks a message's own lines. The
            // open message is not the marker's: it closes first and the next call returns it.
            if options.lineTerminator == .strict,
               let position = Parser.segmentAfterBareLineFeed(in: [text(of: line)]) {
                if let message = try drainOpenMessage() { ready.append(message) }
                throw ParseError.lineFeedAfterSegmentTerminator(position: position)
            }
            return try drainOpenMessage()
        }
        if !skippingMessage {
            messageSegments.append(line)
            messageBytes += line.count
        }
        return nil
    }

    private mutating func drainOpenMessage() throws(ParseError) -> Message? {
        let closed = messageSegments
        messageSegments.removeAll(keepingCapacity: true)
        messageBytes = 0
        return try parse(closed)
    }

    /// Parses one message's raw lines through ``Parser/parse(_:)-(Data)``,
    /// which decodes them by the message's own MSH-18.
    private func parse(_ segments: [[UInt8]]) throws(ParseError) -> Message? {
        guard !segments.isEmpty else { return nil }
        // A wide message carries the form's byte-order mark, so `Parser` reads it in the stream's form
        // whatever its first line holds.
        var wire = Data(wide?.bytes(of: 0xFEFF) ?? [])
        let terminator = wide?.bytes(of: 0x0D) ?? [0x0D]
        for segment in segments {
            wire.append(contentsOf: segment)
            wire.append(contentsOf: terminator)
        }
        return try Parser(options: options).parse(wire)
    }

    /// Drops the message a failing byte belongs to and skips its
    /// remaining lines up to the next MSH or batch marker. A segment
    /// that has already started a new run belongs to the next message,
    /// so the open message is kept and parses when that run closes.
    private mutating func dropFailingMessage() {
        if !startsMessageRun(segmentBuffer) {
            messageSegments.removeAll(keepingCapacity: true)
            messageBytes = 0
        }
        segmentBuffer.removeAll(keepingCapacity: true)
        skippingMessage = true
    }

    /// True when the message the buffered segment belongs to passes
    /// `maxMessageBytes`. A segment that starts a new run counts on its
    /// own; while skipping, the open message is not growing.
    private func overLimit() -> Bool {
        if skippingMessage || startsMessageRun(segmentBuffer) {
            return segmentBuffer.count > maxMessageBytes
        }
        return messageBytes + segmentBuffer.count > maxMessageBytes
    }

    /// True when `bytes` begins with MSH or a batch / file marker. BTS and FTS name no
    /// separator of their own (the attribute tables, v2.5.1 sections 2.15.3 and 2.15.7), so one
    /// is a marker only when it is that ID alone or its fourth byte is the separator of the last
    /// MSH, BHS or FHS read (`|` before any); `BTSX|1` is a body line.
    private func startsMessageRun(_ bytes: [UInt8]) -> Bool {
        let head = head(of: bytes)
        guard let id = Self.runStarts.first(where: { head.starts(with: $0) }) else { return false }
        // One byte: exact for the 7-bit ASCII delimiters v2.5.1 section 2.15.9.18 asks
        // for and any single-byte set; a multi-byte UTF-8 separator matches on its lead byte only.
        // In UTF-16 or UTF-32 a code unit: exact.
        let known = separators.isEmpty ? [UInt32(UInt8(ascii: "|"))] : Array(separators.values)
        return (id != Self.bts && id != Self.fts) || head.count == 3 || known.contains(head[3])
    }

    /// Reads the stream's form from its first bytes, in `Parser`'s order: a UTF-8 byte-order mark
    /// is skipped (left in the first line, it hid an FHS or BHS there), then a UTF-16 or UTF-32 form
    /// is looked for and its mark skipped (#85). Skipped bytes are counted in offsets.
    private mutating func decideForm() {
        formDecided = true
        if unread.starts(with: Self.utf8Mark) {
            unread.removeFirst(3)
            bytesConsumed += 3
        }
        guard let found = CharacterEncoding.wideForm(of: Data(unread.prefix(12))),
              let form = WideForm(found.encoding) else { return }
        wide = form
        unread.removeFirst(found.markLength)
        bytesConsumed += found.markLength
    }

    /// The first four characters of `line` as numbers (its bytes in a narrow stream, its code
    /// units in UTF-16 or UTF-32): an ID and the separator after it.
    private func head(of line: [UInt8]) -> [UInt32] {
        guard let wide else { return line.prefix(4).map(UInt32.init) }
        return stride(from: 0, to: min(line.count, 4 * wide.width) - wide.width + 1, by: wide.width)
            .map { wide.unit(line, at: $0) }
    }

    /// The last character of `line` as a number, or nil when it is empty.
    private func lastUnit(of line: [UInt8]) -> UInt32? {
        guard let wide else { return line.last.map(UInt32.init) }
        return line.count >= wide.width ? wide.unit(line, at: line.count - wide.width) : nil
    }

    /// `line` as text, for the checks `Parser` makes on text.
    private func text(of line: [UInt8]) -> String {
        guard let wide else { return String(decoding: line, as: UTF8.self) }
        return wide.encoding.decode(Data(line)) ?? ""
    }

    /// A UTF-16 or UTF-32 form: its code units' width and byte order (#85).
    private struct WideForm: Sendable {
        let encoding: CharacterEncoding
        let width: Int
        let bigEndian: Bool

        init?(_ encoding: CharacterEncoding) {
            switch encoding {
            case .utf16LittleEndian: (width, bigEndian) = (2, false)
            case .utf16BigEndian: (width, bigEndian) = (2, true)
            case .utf32LittleEndian: (width, bigEndian) = (4, false)
            case .utf32BigEndian: (width, bigEndian) = (4, true)
            default: return nil
            }
            self.encoding = encoding
        }

        /// The code unit whose bytes start at `index` in `bytes`.
        func unit(_ bytes: [UInt8], at index: Int) -> UInt32 {
            var value: UInt32 = 0
            for k in 0..<width { value = value << 8 | UInt32(bytes[index + (bigEndian ? k : width - 1 - k)]) }
            return value
        }

        /// The bytes of the code unit `value`.
        func bytes(of value: UInt32) -> [UInt8] {
            (0..<width).map { UInt8(truncatingIfNeeded: value >> (8 * (bigEndian ? width - 1 - $0 : $0))) }
        }
    }
}

// MARK: - AsyncStream wrapper

extension StreamingBatchParser {
    /// Stream messages from an async byte sequence (e.g. a
    /// `FileHandle.AsyncBytes` or a network read loop). Yields each
    /// ``Message`` as soon as the parser identifies it and finishes
    /// the stream when the upstream sequence ends.
    ///
    /// The stream throws on the first parser error (NUL byte, malformed
    /// MSH, etc.), after yielding every message that completed before it.
    public static func messages<S: AsyncSequence & Sendable>(
        from bytes: S,
        options: ParserOptions = .default,
        maxMessageBytes: Int = 64 << 20
    ) -> AsyncThrowingStream<Message, any Error> where S.Element == UInt8 {
        AsyncThrowingStream { continuation in
            let task = Task {
                var parser = StreamingBatchParser(options: options, maxMessageBytes: maxMessageBytes)
                do {
                    var chunk = Data()
                    for try await byte in bytes {
                        chunk.append(byte)
                        if chunk.count >= 4096 {
                            for message in try parser.feed(chunk) {
                                continuation.yield(message)
                            }
                            chunk.removeAll(keepingCapacity: true)
                        }
                    }
                    if !chunk.isEmpty {
                        for message in try parser.feed(chunk) {
                            continuation.yield(message)
                        }
                    }
                    for message in try parser.finish() {
                        continuation.yield(message)
                    }
                    continuation.finish()
                } catch {
                    // Messages completed before the failure are still on
                    // the parser; deliver them before the error.
                    for message in parser.ready {
                        continuation.yield(message)
                    }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
