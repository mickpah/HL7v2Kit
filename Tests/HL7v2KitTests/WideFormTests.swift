// WideFormTests.swift
// #78: `CharacterEncoding.wideForm(of:)` is public: the code-unit form `parse(_:)` and `messageRanges(inCarried:)`
// read input in. With it and `decode(_:)` a caller reads wide input that does not parse, maps a byte offset to a
// line, and tells content that starts with a message from content with text before it. Synthetic text.

import Foundation
import Testing
import HL7v2Kit

@Suite("The code-unit form of input, public (#78)")
struct WideFormTests {
    static let forms: [(CharacterEncoding, mark: [UInt8])] = [
        (.utf16BigEndian, []), (.utf16LittleEndian, [0xFF, 0xFE]), (.utf32BigEndian, []),
    ]

    static func bytes(_ text: String, _ encoding: CharacterEncoding, mark: [UInt8]) -> Data {
        Data(mark) + encoding.encode(text)!
    }

    @Test("Each form and its mark, as the parser reads them", arguments: 0..<3)
    func form(_ which: Int) throws {
        let (encoding, mark) = Self.forms[which]
        let wire = "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1||||||UNICODE\rPID|1\r"
        let data = Self.bytes(wire, encoding, mark: mark)
        let read = try #require(CharacterEncoding.wideForm(of: data))
        #expect(read.encoding == encoding && read.markLength == mark.count)
        #expect(try Parser().parse(data).characterEncoding == encoding)
    }

    @Test("A message that does not parse decodes without NULs", arguments: 0..<3)
    func unparsed(_ which: Int) throws {
        let (encoding, mark) = Self.forms[which]
        // MSH-18 names a one-byte set, which wide bytes are not: the parser refuses the message.
        let wire = "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1||||||8859/1\rPID|1\r"
        let data = Self.bytes(wire, encoding, mark: mark)
        #expect(throws: ParseError.self) { try Parser().parse(data) }
        let read = try #require(CharacterEncoding.wideForm(of: data))
        let text = try #require(read.encoding.decode(data.dropFirst(read.markLength)))
        #expect(text == wire)
        #expect(!text.contains("\0"))
    }

    @Test("A byte offset maps to its line: CRLF once, and a code unit holding 0x0D is no break", arguments: 0..<3)
    func lineOfOffset(_ which: Int) throws {
        let (encoding, mark) = Self.forms[which]
        let text = "MSH|^~\\&|A\r\nNTE|1||\u{010D}\r\nPV1|1"
        let data = Self.bytes(text, encoding, mark: mark)
        let offset = mark.count + encoding.encode("MSH|^~\\&|A\r\nNTE|1||\u{010D}\r\n")!.count
        let read = try #require(CharacterEncoding.wideForm(of: data))
        let before = try #require(read.encoding.decode(data[read.markLength..<offset]))
        #expect(before.filter { $0 == "\r\n" || $0 == "\r" || $0 == "\n" }.count + 1 == 3)
    }

    @Test("Content that starts with a message is told from content with text before it", arguments: 0..<3)
    func startsWithMessage(_ which: Int) throws {
        let (encoding, mark) = Self.forms[which]
        func starts(_ text: String) throws -> Bool {
            let data = Self.bytes(text, encoding, mark: mark)
            guard let read = CharacterEncoding.wideForm(of: data) else { return false }
            let decoded = try #require(read.encoding.decode(data.dropFirst(read.markLength)))
            return decoded.drop { $0.isWhitespace }.hasPrefix("MSH")
        }
        #expect(try starts("MSH|^~\\&|A\r"))
        #expect(try !starts("Notes\rMSH|^~\\&|A\r"))
    }

    @Test("One-byte input has no wide form")
    func oneByte() {
        #expect(CharacterEncoding.wideForm(of: Data("MSH|^~\\&|A\r".utf8)) == nil)
        #expect(CharacterEncoding.wideForm(of: Data([0xEF, 0xBB, 0xBF]) + Data("MSH|^~\\&|A\r".utf8)) == nil)
    }
}
