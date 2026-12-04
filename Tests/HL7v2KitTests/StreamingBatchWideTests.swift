// StreamingBatchWideTests.swift
// #85: the streaming batch parser reads UTF-16 and UTF-32, either byte order, with or without a byte-order mark, and
// gives the messages BatchParser gives for the same bytes. Synthetic messages, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("The streaming batch parser reads UTF-16 and UTF-32 (#85)")
struct StreamingBatchWideTests {
    struct Form: Sendable, CustomStringConvertible {
        let name: String, encoding: String.Encoding, declared: String, mark: [UInt8]
        var description: String { name }
    }
    static let forms = [
        Form(name: "UTF-16 LE", encoding: .utf16LittleEndian, declared: "UNICODE UTF-16", mark: [0xFF, 0xFE]),
        Form(name: "UTF-16 BE", encoding: .utf16BigEndian, declared: "UNICODE UTF-16", mark: [0xFE, 0xFF]),
        Form(name: "UTF-32 LE", encoding: .utf32LittleEndian, declared: "UNICODE UTF-32", mark: [0xFF, 0xFE, 0, 0]),
        Form(name: "UTF-32 BE", encoding: .utf32BigEndian, declared: "UNICODE UTF-32", mark: [0, 0, 0xFE, 0xFF]),
    ]

    // One message: Greek and a character beyond the Basic Multilingual Plane in PID-5, MSH-10 = `id`.
    static func message(_ id: Int, _ declared: String, ending: String = "\r") -> String {
        "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|\(id)|P|2.5.1||||||\(declared)\(ending)"
            + "PID|1||X^^^H^MR||\u{394}\u{3BF}\u{3BA}\u{20000}^\u{3B1}\(ending)"
    }
    static func file(_ declared: String, ending: String = "\r") -> String {
        "FHS|^~\\&|A\(ending)BHS|^~\\&|A\(ending)" + (1...3).map { message($0, declared, ending: ending) }.joined()
            + "BTS|3\(ending)FTS|1\(ending)"
    }
    static func bytes(_ text: String, _ form: Form, mark: Bool = false) throws -> Data {
        Data((mark ? form.mark : []) + [UInt8](try #require(text.data(using: form.encoding))))
    }
    // `data` fed in chunks of `size`, then finished.
    static func stream(_ data: Data, chunk size: Int, options: ParserOptions = .default) throws -> [Message] {
        var parser = StreamingBatchParser(options: options)
        var messages: [Message] = []
        for offset in stride(from: 0, to: data.count, by: size) {
            messages += try parser.feed(data.subdata(in: offset..<min(offset + size, data.count)))
        }
        return messages + (try parser.finish())
    }
    // Each MSH-10 read, or the error the stream threw.
    static func outcome(_ data: Data, options: ParserOptions = .default) -> String {
        do { return try stream(data, chunk: 7, options: options).map { $0["MSH-10"] ?? "" }.joined(separator: ",") }
        catch { return "\(error)" }
    }

    @Test("Each form, with and without a byte-order mark, in every chunk size from 1 to 13, gives BatchParser's messages",
          arguments: forms)
    func matchesBatchParser(_ form: Form) throws {
        for mark in [false, true] {
            let data = try Self.bytes(Self.file(form.declared), form, mark: mark)
            let expected = try BatchParser().parse(data).allMessages
            #expect(expected.count == 3)
            for size in 1...13 {
                let messages = try Self.stream(data, chunk: size)
                #expect(messages == expected, "\(form) mark \(mark) chunk \(size)")
                #expect(messages.map(\.characterEncoding) == expected.map(\.characterEncoding), "\(form) mark \(mark) chunk \(size)")
            }
        }
    }

    @Test("A UTF-8 byte-order mark before a wide stream is skipped first, as Parser and BatchParser skip it",
          arguments: forms)
    func utf8MarkFirst(_ form: Form) throws {
        for mark in [false, true] {
            let data = Data([0xEF, 0xBB, 0xBF]) + (try Self.bytes(Self.file(form.declared), form, mark: mark))
            let expected = try BatchParser().parse(data).allMessages
            for size in [1, 2, 5, 64] {
                #expect(try Self.stream(data, chunk: size) == expected, "\(form) mark \(mark) chunk \(size)")
            }
        }
    }

    @Test("messages(from:) reads a wide stream")
    func asyncStream() async throws {
        let data = try Self.bytes(Self.file("UNICODE UTF-16"), Self.forms[0], mark: true)
        let bytes = AsyncStream<UInt8> { continuation in
            for byte in data { continuation.yield(byte) }
            continuation.finish()
        }
        var ids: [String?] = []
        for try await message in StreamingBatchParser.messages(from: bytes) { ids.append(message["MSH-10"]) }
        #expect(ids == ["1", "2", "3"])
    }

    @Test("Under .lenient a line feed or CR LF ends a segment; under .strict a bare line feed throws as in UTF-8",
          arguments: forms)
    func lineEnds(_ form: Form) throws {
        for ending in ["\n", "\r\n"] {
            let data = try Self.bytes(Self.file(form.declared, ending: ending), form)
            #expect(try Self.stream(data, chunk: 5) == (try BatchParser().parse(data).allMessages), "\(form) \(ending.debugDescription)")
        }
        let text = Self.message(1, form.declared).replacingOccurrences(of: "\rPID", with: "\nPID")
        let strict = ParserOptions(lineTerminator: .strict)
        #expect(Self.outcome(try Self.bytes(text, form), options: strict)
                == Self.outcome(Data(text.replacingOccurrences(of: form.declared, with: "UNICODE UTF-8").utf8), options: strict))
    }

    @Test("A NUL code unit throws at its first byte in the stream and loses only its message", arguments: forms)
    func nulUnit(_ form: Form) throws {
        let text = (1...3).map { Self.message($0, form.declared) }.joined()
        var data = [UInt8](try Self.bytes(text, form))
        let width = form.name.hasPrefix("UTF-16") ? 2 : 4
        let at = [UInt8](try Self.bytes(Self.message(1, form.declared) + "MSH|^~\\&|", form)).count
        for k in 0..<width { data[at + k] = 0 }   // the component separator of message 2's MSH-2
        var parser = StreamingBatchParser()
        #expect(throws: ParseError.truncatedMessage(atByte: at)) { _ = try parser.feed(Data(data)) }
        #expect(try parser.finish().map { $0["MSH-10"] } == ["1", "3"])
    }

    @Test("maxMessageBytes counts bytes, segment terminators excluded", arguments: forms)
    func limitInBytes(_ form: Form) throws {
        let text = Self.message(1, form.declared)
        let lines = text.split(separator: "\r").map(String.init)
        let size = try lines.reduce(0) { $0 + (try Self.bytes($1, form)).count }
        let data = try Self.bytes(text, form)
        var fits = StreamingBatchParser(maxMessageBytes: size)
        #expect(try (fits.feed(data) + fits.finish()).count == 1)
        var over = StreamingBatchParser(maxMessageBytes: size - 1)
        #expect(throws: ParseError.messageTooLarge(limit: size - 1)) { _ = try over.feed(data) + over.finish() }
    }

    @Test("A partial code unit at the end throws at its first byte and drops its message, keeping those before it",
          arguments: forms)
    func partialUnit(_ form: Form) throws {
        let data = try Self.bytes((1...3).map { Self.message($0, form.declared) }.joined(), form)
        var parser = StreamingBatchParser()
        #expect(try parser.feed(data + Data([0x41])).map { $0["MSH-10"] } == ["1", "2"])
        #expect(throws: ParseError.truncatedMessage(atByte: data.count)) { _ = try parser.finish() }
        #expect(try parser.finish().isEmpty)
        #expect(!parser.hasPending)
    }

    @Test("A wide message whose MSH-18 names another form throws as Parser does")
    func otherFormNamed() throws {
        let data = try Self.bytes(Self.message(1, "UNICODE UTF-8"), Self.forms[0])
        #expect(throws: ParseError.unsupportedCharacterEncoding(declared: "UNICODE UTF-8")) { _ = try Self.stream(data, chunk: 64) }
    }
}
