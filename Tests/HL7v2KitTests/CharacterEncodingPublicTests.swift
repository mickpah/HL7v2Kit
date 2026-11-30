// CharacterEncodingPublicTests.swift
// #66: the character-set conversions, public, called as a consumer calls them (no @testable).

import Foundation
import Testing
import HL7v2Kit

@Suite("CharacterEncoding conversions, public (#66)")
struct CharacterEncodingPublicTests {
    @Test("ISO 8859-1 reads and writes a byte above 0x7F as the scalar of its value")
    func latin1() {
        let bytes = Data([0x43, 0x61, 0x66, 0xE9])            // "Café"
        #expect(CharacterEncoding.iso8859_1.decode(bytes) == "Café")
        #expect(CharacterEncoding.iso8859_1.encode("Café") == bytes)
        #expect(CharacterEncoding.iso8859_1.encodes("Café"))
        #expect(CharacterEncoding.iso8859_1.encode("€") == nil)  // U+20AC, past 0xFF
        #expect(!CharacterEncoding.iso8859_1.encodes("€"))
    }

    @Test("ASCII refuses a character it cannot write; UTF-8 writes every character")
    func asciiAndUTF8() {
        #expect(!CharacterEncoding.ascii.encodes("é"))
        #expect(CharacterEncoding.ascii.encode("é") == nil)
        #expect(CharacterEncoding.ascii.decode(Data("PID|1".utf8)) == "PID|1")
        #expect(CharacterEncoding.utf8.encodes("é€"))
        #expect(CharacterEncoding.utf8.decode(CharacterEncoding.utf8.encode("é€") ?? Data()) == "é€")
    }

    @Test("A message's bytes read as the parser reads them, and write back as it writes them")
    func agreesWithTheParser() throws {
        let wire = "MSH|^~\\&|SND|FAC|RCV|FAC|20261130120000||ADT^A01|P07|P|2.4||||||8859/1\rPID|1||||Café^Zoë\r"
        let bytes = try #require(CharacterEncoding.iso8859_1.encode(wire))
        let message = try Parser().parse(bytes)
        #expect(message.characterEncoding == .iso8859_1)
        #expect(CharacterEncoding.iso8859_1.decode(bytes) == wire)
        #expect(message.serialize() == bytes)
    }
}
