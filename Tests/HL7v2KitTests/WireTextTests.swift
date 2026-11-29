// WireTextTests.swift
// Message.wireText(at:): the text of a value as the serialiser writes it (P01 R13).

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Wire text of a value")
struct WireTextTests {
    static let msh = "MSH|^~\\&|APP|FAC|||||ORU^R01|MSG1|P|2.5.1\r"

    @Test("A composite comes back as written, escapes kept; the decoded read is unchanged")
    func compositeAsWritten() throws {
        let message = try Parser().parse(Self.msh + "OBX|1|ST|X||A\\S\\B^C~D&E^F\r")
        #expect(try message.wireText(at: Path("OBX-5")) == "A\\S\\B^C~D&E^F")      // the whole field
        #expect(try message.wireText(at: Path("OBX-5~1")) == "A\\S\\B^C")
        #expect(try message.wireText(at: Path("OBX-5~2")) == "D&E^F")
        #expect(try message.wireText(at: Path("OBX-5.1")) == "A\\S\\B")            // first repetition, as the subscript reads
        #expect(try message.wireText(at: Path("OBX-5~2.1")) == "D&E")
        #expect(try message.wireText(at: Path("OBX-5~2.1.2")) == "E")
        #expect(message["OBX-5.1"] == "A^B")                                        // decoded, not re-parseable
    }

    @Test("MSH-1 and MSH-2 are their literal characters")
    func delimiterFields() throws {
        let message = try Parser().parse(Self.msh)
        #expect(try message.wireText(at: Path("MSH-1")) == "|")
        #expect(try message.wireText(at: Path("MSH-2")) == "^~\\&")
        #expect(try message.wireText(at: Path("MSH-2.1")) == "^~\\&")
        #expect(try message.wireText(at: Path("MSH-2.2")) == nil)
        #expect(try message.wireText(at: Path("MSH-9")) == "ORU^R01")
    }

    @Test("A value set in code is encoded")
    func valueSetInCode() throws {
        var message = try Parser().parse(Self.msh + "NTE|1||x\r")
        try message.set("a|b^c", at: Path("NTE-3"))
        #expect(try message.wireText(at: Path("NTE-3")) == "a\\F\\b\\S\\c")
        #expect(message["NTE-3"] == "a|b^c")
    }

    @Test("Nothing for a wildcard, a segment alone, or a place the message does not have")
    func nothingThere() throws {
        let message = try Parser().parse(Self.msh + "OBX|1|ST|X||A^B\r")
        for text in ["OBX[*]-5", "OBX-5[*]", "OBX", "OBX[2]-5", "OBX-9", "OBX-5~2", "OBX-5.3", "OBX-5.1.2", "ZZZ-1"] {
            #expect(try message.wireText(at: Path(text)) == nil, "\(text)")
        }
        // A subcomponent without a component names no place.
        #expect(message.wireText(at: Path(segmentID: "OBX", field: 5, subcomponent: 1)) == nil)
    }

    @Test("Agreement: every value's wire text is its bytes in the serialised message")
    func agreesWithTheSourceMap() throws {
        for url in try FixtureCorpus.validFixtureURLs() {
            let name = url.lastPathComponent
            let message = try Parser().parse(Data(contentsOf: url))
            let written = message.serialize()
            let map = try Parser().sourceMap(of: written)
            var checked = 0
            func check(_ id: String, _ n: Int, _ indices: [Int]) {
                let place = SourceMapTests.place(id, n, indices)
                guard let path = place.path, let range = map.range(of: place),
                      let expected = SourceMapTests.text(written, range, message.characterEncoding) else {
                    Issue.record("\(name) \(place): no path, range or text")
                    return
                }
                checked += 1
                if !SourceMapTests.same(message.wireText(at: path), expected) {
                    Issue.record("\(name) \(path): wireText \(String(describing: message.wireText(at: path))), written \(expected)")
                }
            }
            var occurrence: [String: Int] = [:]
            for segment in message.segments {
                let id = segment.segmentID
                occurrence[id, default: 0] += 1
                let n = occurrence[id] ?? 1
                for (f, field) in segment.fields.enumerated() where f >= 1 {
                    check(id, n, [f])
                    for (r, repetition) in field.repetitions.enumerated() {
                        check(id, n, [f, r + 1])
                        for (c, component) in repetition.components.enumerated() {
                            check(id, n, [f, r + 1, c + 1])
                            for s in component.subcomponents.indices { check(id, n, [f, r + 1, c + 1, s + 1]) }
                        }
                    }
                }
            }
            #expect(checked > 0, "\(name)")
        }
    }

    // MARK: - The wire text of a segment in hand (#62)

    @Test("A segment in hand gives its own wire text, a field's and a repetition's")
    func segmentInHand() throws {
        let message = try Parser().parse(Self.msh + "OBX|1|ST|X||A\\S\\B^C~D&E^F\r")
        let obx = try #require(message.segment(at: Path("OBX")))
        let encoding = message.encodingCharacters
        #expect(obx.wireText(encoding: encoding) == "OBX|1|ST|X||A\\S\\B^C~D&E^F")
        #expect(obx.wireText(field: 5, encoding: encoding) == "A\\S\\B^C~D&E^F")
        #expect(obx.wireText(field: 5, repetition: 2, encoding: encoding) == "D&E^F")
        for (field, repetition) in [(0, nil), (9, nil), (5, 0), (5, 3)] as [(Int, Int?)] {
            #expect(obx.wireText(field: field, repetition: repetition, encoding: encoding) == nil, "\(field) \(String(describing: repetition))")
        }
        let msh = message.segments[0]
        #expect(msh.wireText(encoding: encoding) == String(Self.msh.dropLast()))
        #expect(msh.wireText(field: 1, encoding: encoding) == "|")
        #expect(msh.wireText(field: 2, encoding: encoding) == "^~\\&")
        #expect(msh.wireText(field: 2, repetition: 1, encoding: encoding) == "^~\\&")
        #expect(msh.wireText(field: 2, repetition: 2, encoding: encoding) == nil)
    }

    @Test("A segment is encoded under the encoding characters given, apart from its message")
    func segmentUnderGivenEncoding() throws {
        let message = try Parser().parse("MSH#$%*@#APP#FAC\rNTE#1##a$b%c#x^y\r")
        let nte = message.segments[1]
        let own = message.encodingCharacters
        #expect(nte.wireText(encoding: own) == "NTE#1##a$b%c#x^y")
        #expect(nte.wireText(field: 3, encoding: own) == "a$b%c")
        #expect(nte.wireText(field: 3, encoding: .default) == "a^b~c")
        #expect(nte.wireText(field: 4, encoding: .default) == "x\\S\\y")     // a delimiter there is escaped
        let msh = message.segments[0]
        #expect(msh.wireText(encoding: own) == "MSH#$%*@#APP#FAC")
        // The header declares the delimiters the line is written in, not the ones it was read in.
        #expect(msh.wireText(encoding: .default) == "MSH|^~\\&|APP|FAC")
        #expect(msh.wireText(field: 1, encoding: .default) == "|")
        #expect(msh.wireText(field: 2, encoding: .default) == "^~\\&")
        // A truncation character after the four (v2.7) is kept under the delimiters it goes with.
        let truncating = try Parser().parse("MSH|^~\\&#|APP|FAC|||||ORU^R01|1|P|2.7.1\r").segments[0]
        #expect(truncating.wireText(field: 2, encoding: .default) == "^~\\&#")
        // A stored MSH-2 short of the four declares fewer delimiters than the line is written in,
        // and the parser rejects it, so the four are written.
        for short in ["^~", ""] {
            var fields = msh.fields
            fields[2] = .scalar(short)
            let built = Segment.unknown(UnknownSegment(segmentID: "MSH", fields: fields))
            #expect(built.wireText(field: 2, encoding: .default) == "^~\\&", "\(short)")
            #expect(built.wireText(encoding: .default) == "MSH|^~\\&|APP|FAC", "\(short)")
        }
    }

    @Test("A message's MSH-2 reads as it holds it, as serialize writes it, under its own encoding characters")
    func messageMSH2AsHeld() throws {
        let read = try Parser().parse("MSH#$%*@#APP#FAC\rNTE#1##a\r")
        let message = Message(version: read.version, encodingCharacters: .default, segments: read.segments)
        #expect(message.wireText(at: try Path("MSH-2")) == "$%*@")
        #expect(message.wireText(at: try Path("MSH-2.1")) == "$%*@")
        #expect(message.wireText(at: try Path("MSH-1")) == "|")
        #expect(String(decoding: message.serialize(), as: UTF8.self).hasPrefix("MSH|$%*@|APP"))
    }

    @Test("Agreement: a segment's wire text is what the message gives for its paths and writes for its line")
    func segmentAgreesWithTheMessage() throws {
        for url in try FixtureCorpus.validFixtureURLs() {
            let name = url.lastPathComponent
            let message = try Parser().parse(Data(contentsOf: url))
            let encoding = message.encodingCharacters
            var occurrence: [String: Int] = [:]
            for segment in message.segments {
                let id = segment.segmentID
                occurrence[id, default: 0] += 1
                let n = occurrence[id] ?? 1
                for (f, field) in segment.fields.enumerated() where f >= 1 {
                    let whole = Path(segmentID: id, segmentIndex: n, field: f)
                    #expect(segment.wireText(field: f, encoding: encoding) == message.wireText(at: whole), "\(name) \(whole)")
                    for r in 1...(field.repetitions.count + 1) {
                        let one = Path(segmentID: id, segmentIndex: n, field: f, repetition: r)
                        #expect(segment.wireText(field: f, repetition: r, encoding: encoding) == message.wireText(at: one),
                                "\(name) \(one)")
                    }
                }
            }
            let body = message.segments.map { $0.wireText(encoding: encoding) }.joined(separator: "\r")
                + (message.trailingSegmentTerminator ? "\r" : "")
            #expect(message.characterEncoding.encode(body) == message.serialize(), "\(name)")
        }
    }
}
