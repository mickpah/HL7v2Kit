// PerformanceTests.swift
// v0.2-X1: nightly latency assertions per spec § 9.5.
//
// Skipped by default. To run:
//
//   RUN_PERF_TESTS=1 \
//   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
//   xcrun swift test --filter PerformanceTests
//
// Budgets are the spec § 9.5 targets on Apple Silicon M1+. They carry
// generous headroom because:
//   1. Test machines (CI, local dev) aren't dedicated benchmark rigs.
//   2. We want failures to flag *real* regressions, not noise.
//   3. The spec also reserves a 20% regression threshold on top of these
//      numbers — i.e. drift up to but not exceeding the budget here is
//      tracked, not failed; failures are reserved for blown budgets.

import Testing
import Foundation
@testable import HL7v2Kit

/// Performance budget suite. Disabled unless `RUN_PERF_TESTS` is set in
/// the environment so the default `swift test` run stays fast.
@Suite(
    "Performance budget (spec § 9.5)",
    .disabled(if: ProcessInfo.processInfo.environment["RUN_PERF_TESTS"] == nil,
              "Set RUN_PERF_TESTS=1 to run the perf suite")
)
struct PerformanceTests {

    /// A representative ~600-byte ADT^A01 — synthesised from the gold-corpus
    /// `adt_a01_minimal.hl7` fixture. Carries the segments most real-world
    /// AU traffic populates (MSH + PID + PV1) without the larger order /
    /// result bodies. Hand-tuned to land near the spec's "1KB" target while
    /// still exercising composite parsing (PID-3 CX, PID-5 XPN, PID-10 CE,
    /// PID-11 XAD, PID-13 XTN, PV1-3 PL, PV1-7 XCN).
    private static let wireString = """
    MSH|^~\\&|SYNTH_HIS|SYNTH_FAC|SYNTH_HIS|SYNTH_FAC|20240101120000||ADT^A01|MSG00001|P|2.5.1\r\
    PID|1||SYN-0001^^^SYNTH_FAC^MR||Anderson^Alex^A||19800101|M||2106-3^White^HL70005|45 Banksia St^^Surry Hills^NSW^2010^AU||61-2-1234-5678\r\
    PV1|1|I|WARD1^ROOM2^BED3^SYNTH_HOSP|R|||DR12345678^Carter^Sam|||MED\r
    """

    private static let wireData = Data(wireString.utf8)
    private static let parser = Parser()
    private static let validator = Validator()

    /// Time the given block; return elapsed seconds. Uses `Date` (precision
    /// ≈ µs) rather than `ContinuousClock` so the tests compile on macOS
    /// 12+. For ms-and-up budgets the precision is plenty.
    private static func elapsed(_ block: () throws -> Void) rethrows -> TimeInterval {
        let start = Date()
        try block()
        return -start.timeIntervalSinceNow
    }

    // MARK: - Parse

    @Test("Parse 1 message (~600 bytes) under 1ms warm")
    func parseOneMessageWarm() throws {
        // Warmup — 100 iterations so caches and JIT are hot.
        for _ in 0..<100 {
            _ = try Self.parser.parse(Self.wireData)
        }
        // An average, so one scheduler pause on a busy runner does not read as a regression.
        let runs = 200
        let total = try Self.elapsed {
            for _ in 0..<runs { _ = try Self.parser.parse(Self.wireData) }
        }
        let each = total / Double(runs)
        #expect(each < 0.001,
                "Parse took \(each * 1000)ms; budget 1ms (spec § 9.5)")
    }

    @Test("Parse 1,000 messages under 5s")
    func parse1000Messages() throws {
        let elapsed = try Self.elapsed {
            for _ in 0..<1000 {
                _ = try Self.parser.parse(Self.wireData)
            }
        }
        #expect(elapsed < 5.0,
                "1000 parses took \(elapsed)s; budget 5s (spec § 9.5)")
    }

    // MARK: - Round-trip

    @Test("Round-trip 1,000 messages under 10s")
    func roundTrip1000Messages() throws {
        let elapsed = try Self.elapsed {
            for _ in 0..<1000 {
                let message = try Self.parser.parse(Self.wireData)
                _ = message.serialize()
            }
        }
        #expect(elapsed < 10.0,
                "1000 round-trips took \(elapsed)s; budget 10s (spec § 9.5)")
    }

    // MARK: - Validate

    @Test("Validate 1 message (default options) under 2ms warm")
    func validateOneMessageWarm() throws {
        let message = try Self.parser.parse(Self.wireData)
        // Warmup.
        for _ in 0..<100 {
            _ = Self.validator.validate(message)
        }
        // An average, as in parseOneMessageWarm.
        let runs = 200
        let total = Self.elapsed {
            for _ in 0..<runs { _ = Self.validator.validate(message) }
        }
        let each = total / Double(runs)
        #expect(each < 0.002,
                "Validate took \(each * 1000)ms; budget 2ms (spec § 9.5)")
    }

    @Test("Validate 1,000 messages under 10s")
    func validate1000Messages() throws {
        let message = try Self.parser.parse(Self.wireData)
        let elapsed = Self.elapsed {
            for _ in 0..<1000 {
                _ = Self.validator.validate(message)
            }
        }
        #expect(elapsed < 10.0,
                "1000 validations took \(elapsed)s; budget 10s (spec § 9.5)")
    }

    // MARK: - Large messages and long streams (X1 task 1)

    /// A ~2 MB ORU^R01: the PID of `au_oru_r01_pathology.hl7`, one OBR, and 400 TX OBX
    /// segments of 5,002 characters each. Built here so no large fixture is committed.
    static func largeORU() throws -> Data {
        let fixture = try String(contentsOf: FixtureCorpus.fixtureURL(named: "au_oru_r01_pathology.hl7"), encoding: .utf8)
        let pid = try #require(fixture.split(whereSeparator: \.isNewline).first { $0.hasPrefix("PID|") })
        let text = String(repeating: "Synthetic narrative line of report text. ", count: 122)
        var lines = [
            "MSH|^~\\&|SYNTH_LIS|SYNTH_LAB|SYNTH_EMR|SYNTH_FAC|20240101120000+1000||ORU^R01^ORU_R01|PERF0001|P|2.4",
            String(pid),
            "OBR|1||PERF0001^SYNTH_LAB|11502-2^Laboratory report^LN|||20240101110000+1000",
        ]
        for n in 1...400 {
            lines.append("OBX|\(n)|TX|11502-2^Laboratory report^LN||\(text)||||||F")
        }
        return Data((lines.joined(separator: "\r") + "\r").utf8)
    }

    @Test("Parse a 2 MB ORU^R01 (400 TX OBX) under 0.5 s")
    func parseLargeORU() throws {
        let data = try Self.largeORU()
        #expect(data.count > 2_000_000)
        _ = try Self.parser.parse(data)   // warm-up
        let elapsed = try Self.elapsed { _ = try Self.parser.parse(data) }
        print("perf parseLargeORU \(elapsed)")
        #expect(elapsed < 0.5, "Parse took \(elapsed)s; budget 0.5 s (X1 task 1)")
    }

    @Test("Map a 2 MB ORU^R01 (400 TX OBX) under 0.5 s; the time is reported")
    func sourceMapLargeORU() throws {
        let data = try Self.largeORU()
        let elapsed = try Self.median { _ = try Self.parser.sourceMap(of: data) }
        print("perf sourceMapLargeORU \(elapsed)")
        // The map alone, without the parse `sourceMap(of:)` runs first: reported, not a budget.
        let encoding = try Self.parser.parse(data).encodingCharacters
        let mapOnly = try Self.median {
            _ = try SourceMap(mapping: data, encoding: encoding, policy: Self.parser.options.lineTerminator)
        }
        print("perf sourceMapOnly \(mapOnly)")
        #expect(elapsed < 0.5, "Source map took \(elapsed)s; budget 0.5 s (R4)")
    }

    @Test("Each of 10,003 repetitions read with .omitted within three times .kept and under 0.5 s (#81)")
    func omittedRepetitionsLinear() throws {
        let written = (0..<10_003).map { $0 % 3 == 0 ? "R\($0)^" : "R\($0)" }.joined(separator: "~")
        let message = try Self.parser.parse("MSH|^~\\&|A|B|C|D|20260101||ADT^A01|1|P|2.5.1\rPID|1||\(written)\r")
        let pid = try #require(message.segments.last)
        let encoding = message.encodingCharacters
        func readAll(_ form: TrailingEmptyParts) {
            for r in 1...10_003 { _ = pid.wireText(field: 3, repetition: r, encoding: encoding, trailingEmptyParts: form) }
        }
        let kept = Self.median { readAll(.kept) }
        let omitted = Self.median { readAll(.omitted) }
        print("perf omittedRepetitions kept \(kept) omitted \(omitted)")
        #expect(omitted < max(3 * kept, 0.01), "omitted \(omitted)s against kept \(kept)s")
        #expect(omitted < 0.5, "omitted took \(omitted)s; budget 0.5 s")
    }

    @Test("One edit of a 2 MB ORU^R01 written over its map under 0.1 s (#82, #84)")
    func keepingBytesLargeORU() throws {
        let data = try Self.largeORU()
        let (message, map) = try Self.parser.parseWithSourceMap(data)
        var edited = message
        try edited.set("Edited", at: Path("OBX[200]-5"))
        var written = Data()
        let elapsed = Self.median { written = edited.serialize(keepingBytesOf: map) }
        print("perf keepingBytesLargeORU \(elapsed)")
        #expect(written.count == data.count - 5_002 + 6)
        #expect(elapsed < 0.1, "The write took \(elapsed)s; budget 0.1 s")
    }

    @Test("One edit of a 2 MB ORU^R01's text written back under 0.5 s; the written bytes are read back whole (#80)")
    func bytesForLargeORU() throws {
        let data = try Self.largeORU()
        let map = try Self.parser.sourceMap(of: data)
        let text = map.text.replacingOccurrences(of: "|P|2.", with: "|T|2.")
        var written = Data()
        let elapsed = try Self.median { written = try map.bytes(for: text) }
        print("perf bytesForLargeORU \(elapsed)")
        #expect(written.count == data.count)
        #expect(elapsed < 0.5, "The write took \(elapsed)s; budget 0.5 s")
    }

    /// The median of five timed runs of `block`, after one warm-up run.
    private static func median(_ block: () throws -> Void) rethrows -> TimeInterval {
        try block()
        var runs: [TimeInterval] = []
        for _ in 0..<5 { runs.append(try elapsed(block)) }
        return runs.sorted()[2]
    }

    @Test("Parse a 2 MB ORU^R01 by phase: the median of five runs under 0.5 s")
    func parseLargeORUByPhase() throws {
        let data = try Self.largeORU()
        let encoding = EncodingCharacters.default
        // The lines as `parse` splits them: the message has no line feed and no blank line.
        let lines = try Parser.decodeWirePayload(data).decoded.split(separator: "\r").map(String.init)
        let parsed = try lines.enumerated().map { n, line in
            try Self.parser.parseSegment(line, encoding: encoding, separatorSegment: n == 0)
        }
        let unknowns = parsed.map { UnknownSegment(segmentID: $0.segmentID, fields: $0.fields) }
        #expect(parsed.map(\.segmentID) == ["MSH", "PID", "OBR"] + Array(repeating: "OBX", count: 400))

        let total = try Self.median { _ = try Self.parser.parse(data) }
        let decode = try Self.median { _ = try Parser.decodeWirePayload(data) }
        let segments = try Self.median {
            for (n, line) in lines.enumerated() {
                _ = try Self.parser.parseSegment(line, encoding: encoding, separatorSegment: n == 0)
            }
        }
        let hydrate = Self.median { for unknown in unknowns { _ = SegmentRegistry.hydrate(unknown) } }
        let text = { (seconds: TimeInterval) in String(format: "%.4f", seconds) }
        print("PERF parse-2mb-phases median of 5: total \(text(total)) s, decode \(text(decode)) s, "
              + "segments \(text(segments)) s (hydrate \(text(hydrate)) s), "
              + "lines and message \(text(total - decode - segments)) s, \(data.count) bytes")
        #expect(total < 0.5, "Parse took \(text(total)) s (median of five); budget 0.5 s (X1 task 1)")
    }

    @Test("Validate a 2 MB ORU^R01 under .strict with the AU profile under 1 s")
    func validateLargeORU() throws {
        let message = try Self.parser.parse(try Self.largeORU())
        let validator = Validator(options: .strict, locale: .auLocalisation)
        _ = validator.validate(message)   // warm-up
        let elapsed = Self.elapsed { _ = validator.validate(message) }
        print("perf validateLargeORU \(elapsed)")
        #expect(elapsed < 1.0, "Validation took \(elapsed)s; budget 1 s (X1 task 1)")
    }

    @Test("Stream 10,000 messages in 64 KiB chunks: first 100 within 0.2 s, all within 20 s")
    func streamTenThousand() throws {
        try Self.streamTenThousand(label: "streamTenThousand") { Data($0.utf8) }
    }

    @Test("Stream 10,000 UTF-16 messages in 64 KiB chunks within the same budgets (#85)")
    func streamTenThousandUTF16() throws {
        try Self.streamTenThousand(label: "streamTenThousandUTF16", msh18: "UNICODE UTF-16") { $0.data(using: .utf16LittleEndian)! }
    }

    /// 10,000 copies of the minimal ADT^A01, each with its own MSH-10 (and `msh18` when given), written by `encode`.
    private static func streamTenThousand(label: String, msh18: String? = nil, encode: (String) -> Data) throws {
        let fixture = try String(contentsOf: FixtureCorpus.fixtureURL(named: "adt_a01_minimal.hl7"), encoding: .utf8)
        let segments = fixture.split(whereSeparator: \.isNewline).map(String.init)
        var msh = try #require(segments.first).split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        if let msh18 {
            while msh.count < 18 { msh.append("") }
            msh[17] = msh18   // MSH-18: split index 17
        }
        var wire = ""
        for n in 0..<10_000 {
            msh[9] = "PERF\(n)"   // MSH-10: split index 9, since MSH-1 is the separator itself
            wire += ([msh.joined(separator: "|")] + segments.dropFirst()).joined(separator: "\r") + "\r"
        }
        let data = encode(wire)
        var parser = StreamingBatchParser()
        var count = 0
        var firstHundred: TimeInterval?
        let start = Date()
        for offset in stride(from: 0, to: data.count, by: 65_536) {
            count += try parser.feed(data.subdata(in: offset..<min(offset + 65_536, data.count))).count
            if firstHundred == nil, count >= 100 { firstHundred = -start.timeIntervalSinceNow }
        }
        count += try parser.finish().count
        let total = -start.timeIntervalSinceNow
        print("perf \(label) first100 \(firstHundred ?? -1) total \(total)")
        #expect(count == 10_000)
        #expect((firstHundred ?? .infinity) < 0.2, "First 100 took \(firstHundred ?? -1)s; budget 0.2 s")
        #expect(total < 20, "10,000 took \(total)s; budget 20 s")
    }
}
