// SourceMapWritingTests.swift
// #80: `SourceMap.bytes(for:)`, a message's text written in its declared sets and switching scheme, keeping the bytes
// of what is unchanged. Synthetic messages, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("A message's text written back in its declared sets (#80)")
struct SourceMapWritingTests {
    static let esc: UInt8 = 0x1B
    static func ascii(_ text: String) -> [UInt8] { Array(text.utf8) }
    static func jis(_ text: String) -> [UInt8] { Array(text.data(using: .iso2022JP)!.dropFirst(3).dropLast(3)) }
    static func run(_ text: String) -> [UInt8] { [esc, 0x24, 0x42] + jis(text) + [esc, 0x28, 0x42] }
    static func each(_ text: String) -> [UInt8] { text.flatMap { run(String($0)) } }
    static func hl7(_ text: String) -> [UInt8] { ascii("\\M2442\\") + jis(text) + ascii("\\C2842\\") }
    static func message(msh20: String = "ISO 2022-1994", pid5: [UInt8], pid8: String = "F") -> [UInt8] {
        ascii("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1||||||ASCII~ISO IR87||\(msh20)\rPID|1||X^^^H^MR||")
            + pid5 + ascii("||19800101|\(pid8)\r")
    }

    // The three ways of switching the issue names: ISO 2022 in the package's form, each character on its own, and
    // HL7's escapes under MSH-20 `2.3`.
    enum Form: String, CaseIterable, Sendable { case packageForm, eachOnItsOwn, hl7Escapes }
    static func name(_ text: String, _ form: Form) -> [UInt8] {
        switch form {
        case .packageForm: run(text)
        case .eachOnItsOwn: each(text)
        case .hl7Escapes: hl7(text)
        }
    }
    static func message(_ form: Form, family: String, given: String = "太郎", pid8: String = "F") -> [UInt8] {
        message(msh20: form == .hl7Escapes ? "2.3" : "ISO 2022-1994",
                pid5: name(family, form) + ascii("^") + name(given, form), pid8: pid8)
    }
    static func write(_ input: [UInt8], _ edit: (String) -> String) throws -> [UInt8] {
        let map = try Parser().sourceMap(of: Data(input))
        return [UInt8](try map.bytes(for: edit(map.text)))
    }

    @Test("Unchanged text gives the input bytes", arguments: Form.allCases)
    func unchanged(_ form: Form) throws {
        let input = Self.message(form, family: "山田")
        #expect(try Self.write(input) { $0 } == input)
    }

    @Test("A typed kanji changes only its own bytes", arguments: Form.allCases)
    func typedKanji(_ form: Form) throws {
        let input = Self.message(form, family: "山田")
        let written = try Self.write(input) { $0.replacingOccurrences(of: "山田", with: "山花田") }
        // In a run, the kanji joins it; between characters switched on their own, it comes with its own switch.
        #expect(written == Self.message(form, family: "山花田"))
        #expect(try Parser().parse(Data(written))["PID-5.1"] == "山花田")
    }

    @Test("A deleted kanji removes only its own bytes", arguments: Form.allCases)
    func deletedKanji(_ form: Form) throws {
        let input = Self.message(form, family: "山田")
        let written = try Self.write(input) { $0.replacingOccurrences(of: "山田", with: "田") }
        #expect(written == Self.message(form, family: "田"))
    }

    @Test("A typed ASCII character in a plain field changes only its byte; between two kanji, it adds the switches it needs")
    func typedASCII() throws {
        for form in Form.allCases {
            let input = Self.message(form, family: "山田")
            #expect(try Self.write(input) { $0.replacingOccurrences(of: "|F\r", with: "|FX\r") }
                    == Self.message(form, family: "山田", pid8: "FX"), "\(form)")
        }
        let input = Self.message(.packageForm, family: "山田")
        let written = try Self.write(input) { $0.replacingOccurrences(of: "山田", with: "山A田") }
        #expect(written == Self.message(pid5: Self.run("山") + Self.ascii("A") + Self.run("田") + Self.ascii("^") + Self.run("太郎")))
    }

    @Test("Several edits in one call in the package's form are exact")
    func severalEdits() throws {
        let input = Self.message(.packageForm, family: "山田")
        let written = try Self.write(input) {
            $0.replacingOccurrences(of: "山田", with: "田").replacingOccurrences(of: "|F\r", with: "|M\r")
        }
        #expect(written == Self.message(.packageForm, family: "田", pid8: "M"))
    }

    @Test("A character no declared set writes is refused at its UTF-16 offset")
    func notWritable() throws {
        let input = Self.message(.packageForm, family: "山田")
        let map = try Parser().sourceMap(of: Data(input))
        let text = map.text.replacingOccurrences(of: "山田", with: "山한田")
        let offset = text.utf16.distance(from: text.startIndex, to: try #require(text.range(of: "한")).lowerBound)
        #expect(throws: SourceMap.WriteError.characterNotWritable(utf16Offset: offset)) { try map.bytes(for: text) }
    }

    @Test("Text typed after the input's last character is appended, a final terminator or none")
    func typedAtTheEnd() throws {
        let input = Self.message(.packageForm, family: "山田")
        #expect(try Self.write(input) { $0 + "NTE|1\r" } == input + Self.ascii("NTE|1\r"))
        let open = Array(input.dropLast())
        #expect(try Self.write(open) { $0 + "X" } == open + Self.ascii("X"))
    }

    @Test("Text the declared scheme would read as a switch is refused at its first character", arguments: [
        (Form.packageForm, "\u{1B}$B"), (.hl7Escapes, "\\M2442\\"),
    ])
    func switchTypedAsText(_ form: Form, typed: String) throws {
        let map = try Parser().sourceMap(of: Data(Self.message(form, family: "山田")))
        let text = map.text.replacingOccurrences(of: "|F\r", with: "|F\(typed)\r")
        let offset = text.utf16.distance(from: text.startIndex, to: try #require(text.range(of: "|F\(typed)")).lowerBound) + 2
        #expect(throws: SourceMap.WriteError.characterNotWritable(utf16Offset: offset)) { try map.bytes(for: text) }
    }

    @Test("A switch formed with bytes kept beside the edit, or one the parser reads on v2.3 whatever MSH-20 says, is refused")
    func switchFormedAcrossTheEdit() throws {
        // `input` with its PID-3 replaced; then `edit` must be refused at the first character of `at`.
        func refused(_ form: Form, pid3: String, _ edit: (String) -> String, at: String) throws {
            let base = String(decoding: Self.message(form, family: "山田"), as: UTF8.self)  // seven-bit: JIS bytes are ASCII
            let map = try Parser().sourceMap(of: Data(base.replacingOccurrences(of: "X^^^H^MR", with: pid3).utf8))
            let text = edit(map.text)
            let offset = text.utf16.distance(from: text.startIndex, to: try #require(text.range(of: at)).lowerBound)
            #expect(throws: SourceMap.WriteError.characterNotWritable(utf16Offset: offset)) { try map.bytes(for: text) }
        }
        try refused(.hl7Escapes, pid3: "AM2442\\F\\B", { $0.replacingOccurrences(of: "AM2442", with: "A\\M2442") },
                    at: "\\M2442")
        try refused(.hl7Escapes, pid3: "\\M24X42\\F\\B", { $0.replacingOccurrences(of: "M24X42", with: "M2442") },
                    at: "\\M2442")
        try refused(.packageForm, pid3: "$BAB", { $0.replacingOccurrences(of: "|$BAB|", with: "|\u{1B}$BAB|") },
                    at: "\u{1B}")
        try refused(.packageForm, pid3: "Y", {
            $0.replacingOccurrences(of: "|P|2.5.1|", with: "|P|2.3|").replacingOccurrences(of: "||Y||", with: "||\\M2442\\AB||")
        }, at: "\\M2442")
    }

    @Test("A typed U+FEFF in UTF-8 is written, not taken for a byte-order mark")
    func typedZeroWidthNoBreakSpace() throws {
        func wire(_ name: String) -> [UInt8] {
            [0xEF, 0xBB, 0xBF] + Self.ascii("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1||||||UNICODE UTF-8\rPID|1||X^^^H^MR||\(name)\r")
        }
        #expect(try Self.write(wire("DOE")) { $0.replacingOccurrences(of: "DOE", with: "D\u{FEFF}OE") } == wire("D\u{FEFF}OE"))
        // The encoder writes a text that starts with one (it wrote nothing, its check taking the bytes for a mark).
        #expect(CharacterEncoding.utf8.encode("\u{FEFF}") == Data([0xEF, 0xBB, 0xBF]))
        // An emptied text keeps only the input's mark.
        #expect(try Parser().sourceMap(of: Data(wire("DOE"))).bytes(for: "") == Data([0xEF, 0xBB, 0xBF]))
    }

    @Test("A text that differs only in its scalars (a decomposed u-umlaut) is written, not taken as unchanged")
    func decomposedText() throws {
        let text = "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1||||||8859/1\rPID|1||X^^^H^MR||M\u{FC}ller\r"
        let map = try Parser().sourceMap(of: try #require(CharacterEncoding.iso8859_1.encode(text)))
        let decomposed = String(String.UnicodeScalarView(map.text.unicodeScalars.flatMap {
            $0 == "\u{FC}" ? ["u", "\u{308}"] as [Unicode.Scalar] : [$0]
        }))
        let offset = try #require(map.text.utf16.firstIndex(of: 0xFC)).utf16Offset(in: map.text)
        #expect(throws: SourceMap.WriteError.characterNotWritable(utf16Offset: offset)) { try map.bytes(for: decomposed) }
    }

    @Test("A UTF-16 or UTF-8 message written afresh keeps its byte order and byte-order mark", arguments: [
        ("UNICODE UTF-16", CharacterEncoding.utf16LittleEndian, [UInt8]([0xFF, 0xFE])),
        ("UNICODE UTF-8", .utf8, [0xEF, 0xBB, 0xBF]),
    ])
    func afreshKeepsByteOrder(declared: String, encoding: CharacterEncoding, mark: [UInt8]) throws {
        let text = "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1||||||\(declared)\rPID|1||X^^^H^MR||Δοκιμή\r"
        let map = try Parser().sourceMap(of: Data(mark + [UInt8](try #require(encoding.encode(text)))))
        let edited = map.text.replacingOccurrences(of: "\(declared)\r", with: "\(declared)||ISO 2022-1994\r")
        #expect([UInt8](try map.bytes(for: edited)) == mark + [UInt8](try #require(encoding.encode(edited))))
    }

    @Test("MSH-12 moved off v2.3 in a message switched by HL7's escapes: written afresh, read back as the text")
    func versionLeavesV23() throws {
        let input = Self.ascii("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.3||||||ASCII~ISO IR87\rPID|1||X^^^H^MR||")
            + Self.hl7("山田") + Self.ascii("||19800101|F\r")
        let map = try Parser().sourceMap(of: Data(input))
        let text = map.text.replacingOccurrences(of: "|P|2.3|", with: "|P|2.5|")
        let written = try map.bytes(for: text)
        #expect(try Parser().sourceMap(of: written).text == text)
        #expect([UInt8](written) == Self.ascii("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5||||||ASCII~ISO IR87\rPID|1||X^^^H^MR||")
                + Self.run("山田") + Self.ascii("||19800101|F\r"))
    }

    @Test("A text whose MSH-18 now declares other sets is written afresh in them")
    func newDeclaration() throws {
        let input = Self.message(.eachOnItsOwn, family: "山田")
        let map = try Parser().sourceMap(of: Data(input))
        let text = map.text.replacingOccurrences(of: "ASCII~ISO IR87", with: "UNICODE UTF-8")
        #expect(try map.bytes(for: text) == Data(text.utf8))
        let unknown = map.text.replacingOccurrences(of: "ASCII~ISO IR87", with: "NO SUCH SET")
        #expect(throws: SourceMap.WriteError.unsupportedCharacterEncoding(declared: "NO SUCH SET")) { try map.bytes(for: unknown) }
    }

    @Test("Text that does not parse is written, its other bytes kept")
    func doesNotParse() throws {
        let input = Self.message(.eachOnItsOwn, family: "山田")
        let written = try Self.write(input) { $0.replacingOccurrences(of: "\rPID|", with: "\rPI") }
        let cut = Self.ascii("\rPID|")
        let start = try #require(input.indices.first { Array(input[$0..<min(input.count, $0 + cut.count)]) == cut })
        #expect(written == Array(input[..<start]) + Self.ascii("\rPI") + Array(input[(start + cut.count)...]))
    }

    @Test("One-byte, UTF-8 and UTF-16 messages: an edit changes only its own bytes, a byte-order mark kept", arguments: [
        ("8859/1", CharacterEncoding.iso8859_1, [UInt8]()), ("UNICODE UTF-8", .utf8, [0xEF, 0xBB, 0xBF]),
        ("UNICODE UTF-16", .utf16LittleEndian, [0xFF, 0xFE]),
    ])
    func otherSets(declared: String, encoding: CharacterEncoding, mark: [UInt8]) throws {
        func wire(_ name: String) throws -> [UInt8] {
            let text = "MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1||||||\(declared)\rPID|1||X^^^H^MR||\(name)\t||19800101|F\r"
            return mark + [UInt8](try #require(encoding.encode(text)))
        }
        let input = try wire("Müller")
        #expect(try Self.write(input) { $0 } == input)
        #expect(try Self.write(input) { $0.replacingOccurrences(of: "Müller", with: "Möller") } == (try wire("Möller")))
        #expect(try Self.write(input) { $0.replacingOccurrences(of: "Müller", with: "Mü") } == (try wire("Mü")))
    }
}
