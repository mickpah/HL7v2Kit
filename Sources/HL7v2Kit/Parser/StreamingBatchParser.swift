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
/// ``ParseError/unsupportedCharacterEncoding(declared:)``. UTF-16 and UTF-32 are not read: the
/// stream is split on single bytes, which they carry inside their characters, so a stream that
/// starts in either throws that error naming the form (use ``BatchParser`` for them).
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
    /// The fourth byte of the last MSH, BHS and FHS line read, each kept apart.
    private var separators: [UInt8: UInt8]

    /// Segment IDs that start a new run: a message or a batch / file marker.
    private static let runStarts = ["MSH", "FHS", "FTS", "BHS", "BTS"]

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
    }

    /// Feed an incremental byte chunk. Returns any messages that
    /// completed based on the bytes received so far — typically zero
    /// or one per call, but can be more if a chunk spans multiple
    /// MSH-starting runs.
    ///
    /// Throws ``ParseError/truncatedMessage(atByte:)`` if a `0x00`
    /// byte is encountered (real HL7 v2 wire never carries NUL), or the
    /// ``Parser`` error for a message that fails to parse.
    ///
    /// A failure loses only the failed message. The parser keeps the
    /// messages completed before it and the input after it, and the next
    /// call to ``feed(_:)`` or ``finish()`` returns those messages first
    /// and carries on reading. After a NUL, the message it falls in is
    /// dropped up to the next MSH or batch marker.
    public mutating func feed(_ bytes: Data) throws(ParseError) -> [Message] {
        unread.append(contentsOf: bytes)
        // UTF-16 and UTF-32 are not read here (#70): the stream is split on single bytes, which those
        // forms carry inside their characters. Twelve bytes show a byte-order mark or a header in either.
        if bytesConsumed == 0 {
            guard unread.count >= 12 else { return [] }
            if let wide = CharacterEncoding.wideForm(of: Data(unread.prefix(12))) {
                throw ParseError.unsupportedCharacterEncoding(declared: wide.encoding.wireValue)
            }
        }
        return try read(finishing: false)
    }

    /// Close the stream. Flushes any unterminated trailing segment
    /// and emits any in-flight message. Call after the last
    /// ``feed(_:)``; if it throws, call it again to collect the
    /// messages that follow the failure.
    public mutating func finish() throws(ParseError) -> [Message] {
        if bytesConsumed == 0, let wide = CharacterEncoding.wideForm(of: Data(unread)) {
            throw ParseError.unsupportedCharacterEncoding(declared: wide.encoding.wireValue)
        }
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
            while index < unread.count {
                let byte = unread[index]
                index += 1
                if let message = try step(byte) {
                    emitted.append(message)
                }
            }
            if finishing {
                // A line feed as the stream's last byte ends its last segment, as in `Parser`;
                // the `\r` added when the message closes would hide it.
                if options.lineTerminator == .strict, segmentBuffer.last == 0x0A {
                    // The line after a `\r\n` is the one that starts with the line feed.
                    let position = messageSegments.count + (segmentBuffer.count == 1 ? 1 : 2)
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

    private mutating func flushPendingSegment() throws(ParseError) -> Message? {
        guard !segmentBuffer.isEmpty else { return nil }
        let line = segmentBuffer
        segmentBuffer.removeAll(keepingCapacity: true)
        return try classify(line)
    }

    private mutating func classify(_ line: [UInt8]) throws(ParseError) -> Message? {
        if line.count > 3, ["MSH", "BHS", "FHS"].contains(where: { line.starts(with: $0.utf8) }) {
            separators[line[0]] = line[3]
        }
        if line.starts(with: "MSH".utf8) {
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
               let position = Parser.segmentAfterBareLineFeed(in: [String(decoding: line, as: UTF8.self)]) {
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
        var wire = Data()
        for segment in segments {
            wire.append(contentsOf: segment)
            wire.append(0x0D)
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
        guard let id = Self.runStarts.first(where: { bytes.starts(with: $0.utf8) }) else { return false }
        // One byte: exact for the 7-bit ASCII delimiters v2.5.1 section 2.15.9.18 asks
        // for and any single-byte set; a multi-byte UTF-8 separator matches on its lead byte only.
        let known = separators.isEmpty ? [UInt8(ascii: "|")] : Array(separators.values)
        return (id != "BTS" && id != "FTS") || bytes.count == 3 || known.contains(bytes[3])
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
