// CarriedTextTests.swift
// Parser.wire(fromCarried:) turns pasted or saved text into wire form (P01 R9).

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Carried text")
struct CarriedTextTests {
    static let plain = "MSH|^~\\&|SND|FAC|RCV|FAC|20260101120000||ADT^A01^ADT_A01|M1|P|2.5.1\rPID|1||MRN12345\r"
    static let lf = plain.replacingOccurrences(of: "\r", with: "\n")
    static let crlf = plain.replacingOccurrences(of: "\r", with: "\r\n")

    static let carried: [(String, String)] = [
        ("LF endings", lf),
        ("CRLF endings", crlf),
        ("a byte-order mark", "\u{FEFF}" + plain),
        ("two leading blank lines", "\n\n" + lf),
        ("trailing blank lines", crlf + "\r\n\r\n"),
        ("no final terminator", String(plain.dropLast())),
        ("an MLLP frame", "\u{0B}" + plain + "\u{1C}\r"),
        ("everything together", "\u{FEFF}\r\n\n\u{0B}" + crlf + "\u{1C}\r\n\n"),
    ]

    @Test("Each carried form normalises to the plain CR message")
    func normalises() {
        for (name, text) in Self.carried {
            #expect(Parser.wire(fromCarried: text) == Self.plain, "\(name)")
            #expect(Parser.wire(fromCarried: Data(text.utf8)) == Data(Self.plain.utf8), "\(name)")
        }
    }

    @Test("Plain CR wire form is unchanged, and the LF fixture result parses under .strict")
    func wireFormUnchanged() throws {
        let data = Data(Self.plain.utf8)
        #expect(Parser.wire(fromCarried: data) == data)
        let message = try Parser(options: .strict).parse(Parser.wire(fromCarried: Data(Self.lf.utf8)))
        #expect(message.segments.count == 2)
    }

    @Test("A line feed in a value splits, blank lines collapse, and MLLP bytes drop where present")
    func documentedBehaviour() {
        let head = "MSH|^~\\&|SND\r"
        #expect(Parser.wire(fromCarried: head + "OBX|1|TX|||line1\nline2\r")
            == head + "OBX|1|TX|||line1\rline2\r")
        #expect(Parser.wire(fromCarried: head + "\r" + "PID|1\r") == head + "PID|1\r")
        #expect(Parser.wire(fromCarried: head + "\u{1C}") == head)
        #expect(Parser.wire(fromCarried: "\u{0B}" + head) == head)
        #expect(Parser.wire(fromCarried: "\u{0B}\u{FEFF}" + head) == head)
    }

    @Test("ISO 8859-1 bytes above 0x7F pass through untouched")
    func latin1() {
        let bytes: [UInt8] = Array("PID|1||M".utf8) + [0xFC] + Array("ller\n".utf8)
        #expect(Parser.wire(fromCarried: Data(bytes)) == Data(bytes.dropLast() + [0x0D]))
    }

    @Test("Blank input gives nothing")
    func blank() {
        #expect(Parser.wire(fromCarried: "\n\n") == "")
    }

    // MARK: - The messages in carried input (P02 R14)

    static let second = "MSH|^~\\&|SND|FAC|RCV|FAC|20260101120100||ADT^A08^ADT_A01|M2|P|2.5.1\rPID|1||MRN67890\r"
    static let third = "MSH|^~\\&|SND|FAC|RCV|FAC|20260101120200||ADT^A03^ADT_A03|M3|P|2.5.1\rPID|1||MRN24680\r"

    /// The text of each message `messageRanges(inCarried:)` finds in `text`.
    static func messages(in text: String) -> [String] {
        let data = Data(text.utf8)
        return Parser.messageRanges(inCarried: data).map { String(decoding: data[$0], as: UTF8.self) }
    }

    @Test("One message is one range holding all of it")
    func oneMessage() throws {
        let data = Data(Self.plain.utf8)
        #expect(Parser.messageRanges(inCarried: data) == [0..<data.count])
        #expect(try Parser().parse(data[Parser.messageRanges(inCarried: data)[0]]) == Parser().parse(data))
        #expect(Self.messages(in: String(Self.plain.dropLast())) == [String(Self.plain.dropLast())])   // no final terminator
    }

    @Test("Three messages come back as their own bytes, line endings kept",
          arguments: ["\r", "\n", "\r\n"])
    func threeMessages(_ ending: String) {
        let each = [Self.plain, Self.second, Self.third].map { $0.replacingOccurrences(of: "\r", with: ending) }
        #expect(Self.messages(in: each.joined()) == each)
        // Blank lines between messages, before the first and after the last, fall in no range.
        #expect(Self.messages(in: ending + each.joined(separator: ending + ending) + ending + ending) == each)
    }

    @Test("A byte-order mark, MLLP framing and leading text fall in no range")
    func framingIsOutside() {
        #expect(Self.messages(in: "\u{FEFF}" + Self.plain) == [Self.plain])
        let framed = "\u{0B}" + Self.plain + "\u{1C}\r" + "\u{0B}" + Self.second + "\u{1C}\r"
        #expect(Self.messages(in: framed) == [Self.plain, Self.second])
        #expect(Self.messages(in: "2026-01-01 12:00 received:\n" + Self.lf + "-- end --\n" + Self.second)
                == [Self.lf + "-- end --\n", Self.second])   // a line after a message is that message's, as Parser reads it
        #expect(Self.messages(in: "From: someone\nSubject: sample\n\n" + Self.plain) == [Self.plain])
    }

    @Test("Only a line that starts MSH and a separator starts a message")
    func whatStartsAMessage() {
        #expect(Self.messages(in: Self.plain + "MSHX|1|2\r") == [Self.plain + "MSHX|1|2\r"])
        #expect(Self.messages(in: Self.lf + "MSH is the header segment\n") == [Self.lf + "MSH is the header segment\n"])
        #expect(Self.messages(in: Self.plain + "MSH\r") == [Self.plain + "MSH\r"])
        #expect(Self.messages(in: Self.plain + " MSH|^~\\&|X\r") == [Self.plain + " MSH|^~\\&|X\r"])   // indented: not a line start
        let hashes = "MSH#^~\\&#SND#FAC#RCV#FAC#20260101120100##ADT^A08#M2#P#2.5.1\rPID#1##MRN67890\r"
        #expect(Self.messages(in: Self.plain + hashes) == [Self.plain, hashes])   // each message names its own separator
    }

    @Test("Batch envelope lines fall in no range")
    func batchEnvelope() {
        let batch = "FHS|^~\\&|SND\rBHS|^~\\&|SND\r" + Self.plain + Self.second + "BTS|2\rFTS|1\r"
        #expect(Self.messages(in: batch) == [Self.plain, Self.second])
        #expect(Self.messages(in: Self.plain + "BTS\r") == [Self.plain])
        #expect(Self.messages(in: Self.plain + "BTSX|1\r") == [Self.plain + "BTSX|1\r"])
    }

    @Test("Input with no message gives no range")
    func noMessage() {
        #expect(Parser.messageRanges(inCarried: Data()) == [])
        #expect(Self.messages(in: "\r\n\n") == [])
        #expect(Self.messages(in: "PID|1||MRN12345\r") == [])
        #expect(Self.messages(in: "not HL7 at all") == [])
    }

    @Test("The ranges index the data given, a slice included")
    func rangesIndexTheData() {
        let whole = Data(("xxxx" + Self.plain + Self.second).utf8)
        let slice = whole[4...]
        let ranges = Parser.messageRanges(inCarried: slice)
        #expect(ranges.map { String(decoding: slice[$0], as: UTF8.self) } == [Self.plain, Self.second])
        #expect(ranges.first?.lowerBound == 4)
    }

    @Test("An MLLP start or end byte ends the message before it, wherever it stands")
    func framingEndsAMessage() {
        let framed = "\u{0B}" + Self.plain + "\u{1C}\rreceived ok\n" + "\u{0B}" + Self.second + "\u{1C}\r"
        #expect(Self.messages(in: framed) == [Self.plain, Self.second])     // text between frames is no message's
        #expect(Self.messages(in: Self.plain + "\u{0B}PID|2\r") == [Self.plain])
        #expect(Self.messages(in: Self.plain + "BTS|1\rPID|2\r") == [Self.plain])       // after an envelope line too
        let unterminated = String(Self.plain.dropLast())
        #expect(Self.messages(in: "\u{0B}" + unterminated + "\u{1C}\r") == [unterminated])
    }

    @Test("A byte-order mark at the start of any line is skipped")
    func byteOrderMarkAnywhere() {
        let bom = "\u{FEFF}"
        #expect(Self.messages(in: bom + Self.plain + bom + Self.second) == [Self.plain, Self.second])
        #expect(Self.messages(in: "\n" + bom + Self.plain) == [Self.plain])
        #expect(Self.messages(in: "\u{0B}" + bom + Self.plain + "\u{1C}\r") == [Self.plain])
        let whole = Data(("xx" + bom + Self.plain).utf8)
        let slice = whole[2...]
        #expect(Parser.messageRanges(inCarried: slice).map { String(decoding: slice[$0], as: UTF8.self) } == [Self.plain])
    }

    @Test("Mixed endings, bytes above 0x7F, a bare envelope ID and a line of spaces")
    func edgesOfALine() {
        let mixed = "MSH|^~\\&|A\rPID|1\nPV1|1\r\n"
        #expect(Self.messages(in: mixed + Self.second) == [mixed, Self.second])
        var latin1 = Data(Self.plain.utf8)
        latin1.insert(0xFC, at: latin1.count - 1)                             // u-umlaut in ISO 8859-1
        #expect(Parser.messageRanges(inCarried: latin1 + Data(Self.second.utf8))
                == [0..<latin1.count, latin1.count..<(latin1.count + Self.second.utf8.count)])
        #expect(Self.messages(in: Self.plain + "FTS\rnot a segment\r") == [Self.plain])   // an envelope line ends it
        #expect(Self.messages(in: Self.plain + "   \r") == [Self.plain + "   \r"])        // only an empty line is blank
    }

    // MARK: - A framing byte inside a value (#61)

    /// The text of each message `messageRanges(inCarried:options:)` finds in `text`.
    static func messages(in text: String, options: CarriedTextOptions) -> [String] {
        let data = Data(text.utf8)
        return Parser.messageRanges(inCarried: data, options: options).map { String(decoding: data[$0], as: UTF8.self) }
    }

    static let softBreak = "MSH|^~\\&|SYN|FAC|RCV|FAC|20260101120000||ORU^R01^ORU_R01|M1|P|2.5.1\rPID|1||SYN-0001\r"
        + "OBX|1|FT|||line one\u{0B}line two||||||F\rOBX|2|ST|||x||||||F\r"

    @Test("A start byte inside a value stays in the message, as parse reads it")
    func startByteInAValue() throws {
        let data = Data(Self.softBreak.utf8)
        let ranges = Parser.messageRanges(inCarried: data, options: .framingBytesInValues)
        #expect(ranges == [0..<data.count])
        #expect(try Parser().parse(data[ranges[0]]) == Parser().parse(data))
        #expect(Self.messages(in: Self.softBreak).count == 1 && Self.messages(in: Self.softBreak)[0] != Self.softBreak)   // 3.37.0's cut
        // Text that only looks like a header after the byte is no message start.
        let lookalike = Self.plain + "NTE|1||see \u{0B}MSH is the header\r"
        #expect(Self.messages(in: lookalike, options: .framingBytesInValues) == [lookalike])
    }

    @Test("Under the option an end byte ends a message only where a frame can end")
    func endByteWhereAFrameEnds() {
        let options: CarriedTextOptions = .framingBytesInValues
        #expect(Self.messages(in: Self.plain + "\u{1C}NTE|1\r", options: options) == [Self.plain + "\u{1C}NTE|1\r"])
        #expect(Self.messages(in: Self.plain + "NTE|1|a\u{1C}b\r", options: options) == [Self.plain + "NTE|1|a\u{1C}b\r"])
        #expect(Self.messages(in: Self.plain + "\u{1C}\rNTE|1\r", options: options) == [Self.plain])
        #expect(Self.messages(in: Self.plain + "\u{1C}\nNTE|1\r", options: options) == [Self.plain])
        #expect(Self.messages(in: Self.plain + "\u{1C}", options: options) == [Self.plain])
        let unterminated = String(Self.plain.dropLast())
        #expect(Self.messages(in: unterminated + "\u{1C}", options: options) == [unterminated])
    }

    @Test("Under the option two MLLP frames are two messages, with or without an end byte between")
    func twoFrames() {
        let options: CarriedTextOptions = .framingBytesInValues
        let start = "\u{0B}", end = "\u{1C}"
        #expect(Self.messages(in: start + Self.plain + end + "\r" + start + Self.second + end + "\r", options: options)
                == [Self.plain, Self.second])
        #expect(Self.messages(in: start + Self.plain + end + start + Self.second + end, options: options)
                == [Self.plain, Self.second])
        #expect(Self.messages(in: start + Self.plain + start + Self.second + end + "\r", options: options)
                == [Self.plain, Self.second])
        // A start byte straight before a message start ends the line it stands in.
        let unterminated = String(Self.plain.dropLast())
        #expect(Self.messages(in: start + unterminated + start + Self.second + end + "\r", options: options)
                == [unterminated, Self.second])
        // So does an end byte: a capture whose start bytes were stripped keeps its two messages.
        #expect(Self.messages(in: Self.plain + end + Self.second, options: options) == [Self.plain, Self.second])
        #expect(Self.messages(in: unterminated + end + Self.second, options: options) == [unterminated, Self.second])
        #expect(Self.messages(in: Self.plain + end + "  " + Self.second, options: [options, .indentedMessageStarts])
                == [Self.plain, Self.second])
    }

    @Test("Under the option a start byte at the start of a line is stepped over")
    func startByteAtALineStart() {
        let options: CarriedTextOptions = .framingBytesInValues
        #expect(Self.messages(in: Self.plain + "\u{0B}PID|2\r", options: options) == [Self.plain + "\u{0B}PID|2\r"])
        #expect(Self.messages(in: "\u{0B}\u{0B}" + Self.plain, options: options) == [Self.plain])
        #expect(Self.messages(in: "\u{0B}text\r" + Self.plain, options: options) == [Self.plain])   // no message open
    }

    @Test("With no framing byte inside a value, both forms give the same ranges")
    func optionAgreesWithoutFramingInAValue() {
        let bom = "\u{FEFF}", start = "\u{0B}", end = "\u{1C}"
        let unterminated = String(Self.plain.dropLast())
        let inputs = [
            Self.plain, Self.lf, Self.crlf, Self.plain + Self.second + Self.third,
            start + Self.plain + end + "\r" + start + Self.second + end + "\r",
            start + Self.plain + end + "\rreceived ok\n" + start + Self.second + end + "\r",
            start + unterminated + end + "\r", start + bom + Self.plain + end + "\r",
            "FHS|^~\\&|SND\rBHS|^~\\&|SND\r" + Self.plain + Self.second + "BTS|2\rFTS|1\r",
            "2026-01-01 12:00 received:\n" + Self.lf + "-- end --\n" + Self.second,
            Self.plain + " MSH|^~\\&|X\r", Self.plain + "   \r", "", "PID|1||MRN12345\r",
            Self.plain + end + Self.second, unterminated + end + Self.second,
        ]
        for input in inputs {
            let data = Data(input.utf8)
            #expect(Parser.messageRanges(inCarried: data, options: .framingBytesInValues)
                    == Parser.messageRanges(inCarried: data), "\(input.debugDescription)")
            #expect(Parser.messageRanges(inCarried: data, options: []) == Parser.messageRanges(inCarried: data))
        }
    }

    // MARK: - An indented message start (#56)

    @Test("Under the option an indented message start starts a message, at its M")
    func indentedStarts() {
        let options: CarriedTextOptions = .indentedMessageStarts
        let data = Data(("  " + Self.plain).utf8)
        #expect(Parser.messageRanges(inCarried: data, options: options) == [2..<data.count])
        #expect(Self.messages(in: Self.plain + "\t" + Self.second, options: options) == [Self.plain, Self.second])
        #expect(Self.messages(in: " \t" + Self.plain + "    " + Self.second + "\t \t" + Self.third, options: options)
                == [Self.plain, Self.second, Self.third])
        #expect(Self.messages(in: "  " + Self.lf + "  " + Self.second, options: options) == [Self.lf, Self.second])
        // Only spaces and tabs indent a start; a line of spaces is still a line of its message.
        #expect(Self.messages(in: Self.plain + "\u{0C}" + Self.second, options: options) == [Self.plain + "\u{0C}" + Self.second])
        #expect(Self.messages(in: Self.plain + "   \r", options: options) == [Self.plain + "   \r"])
        #expect(Self.messages(in: Self.plain + "  MSHX|1\r", options: options) == [Self.plain + "  MSHX|1\r"])
        // Without the option an indented start is a line of the message before it, as in 3.37.0.
        #expect(Self.messages(in: Self.plain + "  " + Self.second) == [Self.plain + "  " + Self.second])
    }

    @Test("Under the option indented batch envelope lines fall in no range")
    func indentedEnvelope() {
        let batch = "  FHS|^~\\&|SND\r\tBHS|^~\\&|SND\r  " + Self.plain + "  " + Self.second + "  BTS|2\r\tFTS|1\r"
        #expect(Self.messages(in: batch, options: .indentedMessageStarts) == [Self.plain, Self.second])
        #expect(Self.messages(in: Self.plain + "  BTS\rPID|2\r", options: .indentedMessageStarts) == [Self.plain])
    }

    @Test("The indentation option combines with the framing option")
    func indentedAndFramed() {
        let both: CarriedTextOptions = [.indentedMessageStarts, .framingBytesInValues]
        #expect(Self.messages(in: "\u{0B}  " + Self.plain + "\u{1C}\r", options: both) == [Self.plain])
        let unterminated = String(Self.plain.dropLast())
        #expect(Self.messages(in: unterminated + "\u{0B}  " + Self.second, options: both) == [unterminated, Self.second])
        // Under the framing option alone, a start byte before an indented header is data.
        #expect(Self.messages(in: unterminated + "\u{0B}  " + Self.second, options: .framingBytesInValues)
                == [unterminated + "\u{0B}  " + Self.second])
        #expect(Self.messages(in: Self.softBreak, options: both) == [Self.softBreak])
    }

    @Test("With no indented line, the indentation option gives the ranges of 3.37.0")
    func indentationAgreesWithoutIndent() {
        let inputs = [
            Self.plain, Self.lf, Self.crlf, Self.plain + Self.second + Self.third,
            "\u{0B}" + Self.plain + "\u{1C}\r" + "\u{0B}" + Self.second + "\u{1C}\r",
            "FHS|^~\\&|SND\rBHS|^~\\&|SND\r" + Self.plain + Self.second + "BTS|2\rFTS|1\r",
            Self.plain + "MSHX|1|2\r", Self.plain + "MSH\r", "PID|1||MRN12345\r", "",
        ]
        for input in inputs {
            let data = Data(input.utf8)
            #expect(Parser.messageRanges(inCarried: data, options: .indentedMessageStarts)
                    == Parser.messageRanges(inCarried: data), "\(input.debugDescription)")
        }
    }
}
