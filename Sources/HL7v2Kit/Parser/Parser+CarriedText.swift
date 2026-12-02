// Parser+CarriedText.swift
// Text a person carried (pasted from an email or a log, saved by an interface engine) back
// into wire form. Not a kernel file, and never called by Parser.parse.

import Foundation

extension Parser {
    /// Wire form of a message that was pasted or saved as text: a leading byte-order mark,
    /// an MLLP start byte at the start, an MLLP end byte at the end (each dropped where present,
    /// with or without the other) and blank lines are dropped, `\r\n` and `\n` are folded to
    /// `\r`, and every segment ends with one `\r`.
    ///
    /// The result is not the original bytes, so nothing <doc:RoundTripGuarantee> promises
    /// holds from the carried text; it holds from the result. `Parser` never applies this
    /// itself. Every line break is taken as a segment boundary, as
    /// ``LineTerminatorPolicy/lenient`` takes it, so a line feed inside a value becomes a segment boundary.
    /// A message that ends every segment with `\r` and holds no line feed and no blank line
    /// comes back unchanged. A line feed inside a value does not survive: it becomes a segment
    /// break here, so a later read of the result under `.strict`, which would have kept that
    /// line feed in the value, sees two segments. Input that may hold one and is to be read
    /// under `.strict` should not be passed through this function.
    public static func wire(fromCarried data: Data) -> Data {
        var bytes = data[...]
        func isBreak(_ byte: UInt8) -> Bool { byte == 0x0D || byte == 0x0A }
        func dropLeading() {
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
            while let first = bytes.first, isBreak(first) { bytes = bytes.dropFirst() }
        }
        dropLeading()
        if bytes.first == MLLP.startByte {
            bytes = bytes.dropFirst()
            dropLeading()
        }
        while let last = bytes.last, isBreak(last) { bytes = bytes.dropLast() }
        if bytes.last == MLLP.endBodyByte { bytes = bytes.dropLast() }
        var wire = Data(capacity: bytes.count + 1)
        for line in bytes.split(whereSeparator: isBreak) {
            wire.append(contentsOf: line)
            wire.append(0x0D)
        }
        return wire
    }

    /// As ``wire(fromCarried:)-(Data)``, for text already decoded.
    public static func wire(fromCarried text: String) -> String {
        String(decoding: wire(fromCarried: Data(text.utf8)), as: UTF8.self)
    }

    /// Where each message lies in input that was pasted or saved and may hold several: a log,
    /// a capture of MLLP traffic, a file of messages one after another.
    ///
    /// The ranges index `data` itself, so `data[range]` is one message's bytes as given, line
    /// endings included, ready for ``parse(_:)-(Data)`` or ``sourceMap(of:)``. Nothing is
    /// normalised, parsed or validated.
    ///
    /// A message starts at a line that begins `MSH` followed by a punctuation character, its
    /// own field separator (MSH-1); `MSHX|1` and a line of text starting `MSH is` do not start
    /// one. It runs to the end of its last non-empty line, that line's terminator included.
    /// Only an empty line is blank: a line of spaces is a line.
    ///
    /// Three things end a message: the start of the next, an MLLP start or end byte wherever
    /// it stands, and a batch envelope line (FHS, BHS, BTS or FTS, alone on its line or
    /// followed by a punctuation character). A framing byte and an envelope line fall in no
    /// range. Nor does an empty line around a message, anything before the first message, or
    /// a byte-order mark that stands before a message start. Read a batch file with
    /// ``BatchParser``.
    ///
    /// While a message is open, any other line is taken as part of it, as `parse` would read
    /// it. So a line feed inside a value does not end a message, unless the text after it
    /// starts `MSH` and a punctuation character or is an envelope line; and a range is one
    /// run of bytes, so a byte-order mark between two lines of the same message stays inside
    /// it. Once a framing byte or an envelope line has ended a message, the lines after it
    /// fall in no range until the next message starts. Input with no message start gives no
    /// range.
    ///
    /// UTF-16 and UTF-32 input, found as ``parse(_:)-(Data)`` finds it (a byte-order mark, or
    /// `MSH`, `FHS` or `BHS` spelled in that form at its start), is read in that form, by the same
    /// rules; its ranges are bytes of the input in whole code units, and a byte-order mark before
    /// the first message falls in no range (``parse(_:)-(Data)`` reads each range by its header's
    /// bytes). Such input that does not decode in that form gives no range (#75).
    ///
    /// A framing byte inside a value (a soft line break pasted from a word processor) ends the
    /// message here, though `parse` reads it as data, and a message start indented by spaces or
    /// a tab starts nothing: it is a line of the message before it. To read either, call
    /// ``messageRanges(inCarried:options:)`` with ``CarriedTextOptions/framingBytesInValues`` or
    /// ``CarriedTextOptions/indentedMessageStarts``.
    public static func messageRanges(inCarried data: Data) -> [Range<Int>] {
        messageRanges(inCarried: data, options: [])
    }

    /// As ``messageRanges(inCarried:)``, read with `options`. With no option it gives exactly the
    /// ranges the one-argument call gives.
    ///
    /// With ``CarriedTextOptions/framingBytesInValues`` an MLLP byte ends a message only where a
    /// frame can end, so a framing byte inside a value stays in its message, as `parse` reads
    /// it. An end byte (0x1C) ends the message before it when a line break, a start byte, a
    /// message start or the end of the input follows it; anywhere else it is data. A start byte (0x0B) ends nothing:
    /// straight before a message start it ends the line it stands in, so the start is found, at
    /// the start of a line it is stepped over, and anywhere else it is data. A framing byte that
    /// ends nothing lies inside the range of the message it stands in.
    ///
    /// With ``CarriedTextOptions/indentedMessageStarts`` spaces and tabs may stand before a
    /// message start or a batch envelope line, as in text copied from an email, a ticket or a
    /// log. The indentation falls outside the range, which begins at the `M` of `MSH`, and an
    /// indented envelope line ends the message before it and falls in no range. Any other
    /// indented line is a line of the open message, as without the option.
    public static func messageRanges(inCarried data: Data, options: CarriedTextOptions) -> [Range<Int>] {
        // UTF-16 and UTF-32 input, found as `parse(_:)` finds it, is read in that form: its text in UTF-8 gives the
        // ranges, mapped back to whole code units of the input (#75).
        if let wide = CharacterEncoding.wideForm(of: data) {
            return wideRanges(data, wide.encoding, mark: wide.markLength, options: options)
        }
        let keepsFramingInValues = options.contains(.framingBytesInValues)
        let readsIndentedStarts = options.contains(.indentedMessageStarts)
        func isLineBreak(_ byte: UInt8) -> Bool { byte == 0x0D || byte == 0x0A }
        // A separator is printable ASCII that is no letter, digit or space.
        func isSeparator(_ byte: UInt8) -> Bool {
            (0x21...0x7E).contains(byte) && !(UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
                && !(UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
                && !(UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
        }
        // Past the spaces and tabs that may indent a line's segment ID, under the option.
        func pastIndent(_ j: Int, before end: Int) -> Int {
            var k = j
            while readsIndentedStarts, k < end, data[k] == 0x20 || data[k] == 0x09 { k += 1 }
            return k
        }
        func startsMessage(at j: Int) -> Bool {
            let k = pastIndent(j, before: data.endIndex)
            return k + 3 < data.endIndex && data[k...].starts(with: "MSH".utf8) && isSeparator(data[k + 3])
        }
        // Where an end byte can close an MLLP frame: before a line break, a start byte, the end,
        // or a message start (a capture whose start bytes were stripped).
        func isFrameEnd(_ j: Int) -> Bool {
            j + 1 == data.endIndex || isLineBreak(data[j + 1]) || data[j + 1] == MLLP.startByte
                || startsMessage(at: j + 1)
        }
        // Whether the byte at j ends the line it stands in.
        func endsLine(_ j: Int) -> Bool {
            let byte = data[j]
            if isLineBreak(byte) { return true }
            guard keepsFramingInValues else { return byte == MLLP.startByte || byte == MLLP.endBodyByte }
            if byte == MLLP.endBodyByte { return isFrameEnd(j) }
            return byte == MLLP.startByte && startsMessage(at: j + 1)
        }
        var ranges: [Range<Int>] = []
        var open: Range<Int>?
        func close() {
            if let range = open { ranges.append(range) }
            open = nil
        }
        var i = data.startIndex
        while i < data.endIndex {
            let byte = data[i]
            if isLineBreak(byte) { i += 1; continue }
            // A frame boundary ends the message before it; what follows is not its text. Under
            // the option a start byte is stepped over, and an end byte not at a frame end is data.
            if byte == MLLP.startByte || (byte == MLLP.endBodyByte && (!keepsFramingInValues || isFrameEnd(i))) {
                if !keepsFramingInValues || byte == MLLP.endBodyByte { close() }
                i += 1
                continue
            }
            // A byte-order mark at the start of a line: files joined end to end each bring one.
            if data[i...].starts(with: [0xEF, 0xBB, 0xBF]) { i += 3; continue }
            let start = i
            while i < data.endIndex, !endsLine(i) { i += 1 }
            let line = data[pastIndent(start, before: i)..<i]
            // The line's own terminator: CR, LF or CRLF. An MLLP byte is not one.
            if i < data.endIndex, isLineBreak(data[i]) {
                i += data[i] == 0x0D && i + 1 < data.endIndex && data[i + 1] == 0x0A ? 2 : 1
            }
            let id = line.prefix(3)
            let fourth = line.dropFirst(3).first
            if id.elementsEqual("MSH".utf8), let fourth, isSeparator(fourth) {
                close()
                open = line.startIndex..<i
            } else if ["FHS", "BHS", "BTS", "FTS"].contains(where: { id.elementsEqual($0.utf8) }),
                      fourth.map(isSeparator) ?? true {
                close()
            } else if let range = open {
                open = range.lowerBound..<i
            }
        }
        close()
        return ranges
    }
}

/// How ``Parser/messageRanges(inCarried:options:)`` reads carried input. With no option it reads
/// it as ``Parser/messageRanges(inCarried:)`` does.
extension Parser {
    // The ranges of UTF-16 or UTF-32 input: its text after the byte-order mark, in UTF-8, read as any other, each bound
    // mapped back to the input's bytes at a scalar boundary. Input that does not decode in that form gives none.
    static func wideRanges(_ data: Data, _ encoding: CharacterEncoding, mark: Int, options: CarriedTextOptions) -> [Range<Int>] {
        let body = Data(data.dropFirst(mark))
        let unit = encoding == .utf16BigEndian || encoding == .utf16LittleEndian ? 2 : 4
        guard let text = encoding.decode(Data(body.prefix(body.count - body.count % unit))) else { return [] }
        // Indices of `data` itself, as the one-byte path gives them, for a slice too.
        var byteAt: [Int] = [data.startIndex + mark]
        byteAt.reserveCapacity(text.utf8.count + 1)
        for scalar in text.unicodeScalars {
            let width = unit == 4 ? 4 : scalar.value > 0xFFFF ? 4 : 2
            let start = byteAt[byteAt.count - 1]
            for _ in 0..<UTF8.width(scalar) { byteAt.append(start + width) }
        }
        return messageRanges(inCarried: Data(text.utf8), options: options).map { byteAt[$0.lowerBound]..<byteAt[$0.upperBound] }
    }
}

public struct CarriedTextOptions: OptionSet, Sendable, Hashable {
    /// The options as bits.
    public let rawValue: Int

    /// The options whose bits `rawValue` holds.
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// An MLLP byte ends a message only where a frame can end, so a framing byte inside a value
    /// stays in its message, as `parse` reads it.
    public static let framingBytesInValues = CarriedTextOptions(rawValue: 1 << 0)

    /// Spaces and tabs may stand before a message start or a batch envelope line, and the
    /// message's range begins at the `M` of `MSH`.
    public static let indentedMessageStarts = CarriedTextOptions(rawValue: 1 << 1)
}
