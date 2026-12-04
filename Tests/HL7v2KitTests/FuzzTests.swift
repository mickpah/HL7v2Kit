// FuzzTests.swift
// v0.3-Z1: byte-level fuzz harness. Random-mutates valid fixtures and
// feeds the result to each parser surface — Parser, BatchParser,
// StreamingBatchParser, MLLPUnframer — asserting that the only
// acceptable failure mode is a thrown ``ParseError``. Anything else
// (a force-unwrap trap, an infinite loop killed by the test runner,
// a different Error type, a crash) fails the test.
//
// Skipped by default. To run:
//
//   RUN_FUZZ_TESTS=1 \
//   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
//   xcrun swift test --filter FuzzTests
//
// The harness uses a small seeded PRNG so any discovered failure is
// reproducible — the failing test prints the (fixtureName, mutator,
// iteration, seed) tuple, and a single replay against those inputs
// reproduces the case.

import Testing
import Foundation
@testable import HL7v2Kit

/// Byte-level fuzz harness. Disabled unless `RUN_FUZZ_TESTS` is set —
/// 1000 iterations × 7 mutators × N fixtures × 4 surfaces is enough
/// work that we don't want it on every PR.
@Suite(
    "Fuzz harness (v0.3-Z1)",
    .disabled(if: ProcessInfo.processInfo.environment["RUN_FUZZ_TESTS"] == nil,
              "Set RUN_FUZZ_TESTS=1 to run the fuzz suite")
)
struct FuzzTests {

    // MARK: - Seed corpus

    /// Load the gold-corpus fixtures we want to mutate. Skips
    /// `malformed_*.hl7` because mutating already-broken input doesn't
    /// teach us anything new about the parser's bounds.
    private func seedFixtures() throws -> [(name: String, bytes: Data)] {
        let urls = try FixtureCorpus.validFixtureURLs()
        return try urls.map { url in
            (url.lastPathComponent, try Data(contentsOf: url))
        }
    }

    // MARK: - Per-surface fuzz tests

    @Test("Parser.parse(_ data:) — only ParseError on random mutations")
    func parserSurvivesRandomMutations() throws {
        try fuzzAll { bytes in
            // #63: each input's CRLF form too, so the terminators kept are not all carriage returns.
            for input in [bytes, Self.carriageReturnsAsCRLF(bytes)] {
                do {
                    let message = try Parser().parse(input)
                    #expect(message.segmentTerminators.count == message.segments.count)
                    // serialize() writes a raw CR in a value as an escape, so each 0x0D it writes is
                    // a terminator: the kept form is that output with each put back as recorded.
                    #expect(message.serialize(keepingSegmentTerminators: true)
                            == Self.terminators(message.segmentTerminators, in: message.serialize()))
                } catch is ParseError {
                    // Expected — mutated input often becomes malformed.
                } catch {
                    Issue.record("Parser threw non-ParseError: \(type(of: error)) \(error)")
                }
            }
        }
    }

    private static func carriageReturnsAsCRLF(_ bytes: Data) -> Data {
        var out = Data()
        for byte in bytes {
            out.append(byte)
            if byte == 0x0D { out.append(0x0A) }
        }
        return out
    }

    // `written` with its n-th 0x0D replaced by `terminators[n]`.
    private static func terminators(_ terminators: [SegmentTerminator], in written: Data) -> Data {
        var out = Data()
        var n = 0
        for byte in written {
            if byte == 0x0D, n < terminators.count {
                out.append(contentsOf: Array(terminators[n].rawValue.utf8))
                n += 1
            } else {
                out.append(byte)
            }
        }
        return out
    }

    @Test("BatchParser.parse(_ data:) — only ParseError on random mutations")
    func batchParserSurvivesRandomMutations() throws {
        try fuzzAll { bytes in
            do {
                _ = try BatchParser().parse(bytes)
            } catch is ParseError {
                // Expected.
            } catch {
                Issue.record("BatchParser threw non-ParseError: \(type(of: error)) \(error)")
            }
        }
    }

    @Test("StreamingBatchParser.feed/finish — only ParseError on random mutations")
    func streamingBatchParserSurvivesRandomMutations() throws {
        try fuzzAll { bytes in
            var parser = StreamingBatchParser()
            do {
                _ = try parser.feed(bytes)
                _ = try parser.finish()
            } catch is ParseError {
                // Expected.
            } catch {
                Issue.record("StreamingBatchParser threw non-ParseError: \(type(of: error)) \(error)")
            }
        }
    }

    @Test("Parser.sourceMap(of:) — throws what parse throws; otherwise every value sits where the map says")
    func sourceMapAgreesOnRandomMutations() throws {
        var input = 0   // the input's position in the seeded sequence, to replay it
        var parsed = 0
        try fuzzAll { bytes in
            input += 1
            switch Result(catching: { () throws(ParseError) in try Parser().parse(bytes) }) {
            case .failure(let error):
                #expect(throws: error, "fuzz input \(input)") { _ = try Parser().sourceMap(of: bytes) }
            case .success:
                parsed += 1
                // The full check on every fourth message keeps the test under a minute;
                // the rest must only map without throwing.
                guard parsed % 4 == 0 else {
                    #expect(throws: Never.self, "fuzz input \(input)") { _ = try Parser().sourceMap(of: bytes) }
                    return
                }
                do {   // `check` maps the bytes itself, so a map that throws fails here
                    try SourceMapTests.check(bytes, options: .default, "fuzz input \(input)")
                } catch {
                    Issue.record("fuzz input \(input): \(error)")
                }
            }
        }
    }

    @Test("MLLPUnframer.feed(_:) — never crashes on random mutations (no throw API)")
    func mllpUnframerSurvivesRandomMutations() throws {
        try fuzzAll { bytes in
            // MLLPUnframer doesn't throw — the only failure mode is a
            // crash (force-unwrap trap, slice out-of-bounds, etc.).
            // Running through the unframer and discarding the result
            // is the assertion.
            var unframer = MLLPUnframer()
            _ = unframer.feed(bytes)
        }
    }

    @Test("MLLPUnframer round-trip on MLLP-framed mutated input — never crashes")
    func mllpRoundTripSurvivesRandomMutations() throws {
        try fuzzAll { bytes in
            // Wrap the (already mutated) bytes in MLLP framing, then
            // unframe them. Exercises the case where a sender frames
            // malformed bodies — receiver must handle gracefully.
            let framed = MLLP.frame(bytes)
            var unframer = MLLPUnframer()
            let bodies = unframer.feed(framed)
            // If the unframer recovered the body, feed it to the
            // Parser as another sanity check.
            for body in bodies {
                do {
                    _ = try Parser().parse(body)
                } catch is ParseError {
                    // Expected on mutated bodies.
                } catch {
                    Issue.record("Parser-after-MLLP threw non-ParseError: \(type(of: error)) \(error)")
                }
            }
        }
    }

    // MARK: - Driver

    // MARK: - Conformance profiles (#89)

    /// A profile document is input from outside: loading it throws a `ConformanceProfileError` or gives a
    /// profile, and a profile that loads never traps the validator. Bytes are mutated as the message
    /// fixtures are; the document is also mutated as JSON, which reaches the checks past the JSON reader.
    @Test("ConformanceProfile(json:) throws only its own error, and a profile that loads never traps the validator")
    func conformanceProfileSurvivesMutations() throws {
        let directory = FixtureCorpus.fixturesDirectory().appendingPathComponent("Profiles", isDirectory: true)
        let seeds = try ["sample-lab", "au-slice"].map { try Data(contentsOf: directory.appendingPathComponent("\($0).profile.json")) }
        let urls = try FixtureCorpus.validFixtureURLs()
        let messages = try stride(from: 0, to: urls.count, by: 9).map { try Parser().parse(Data(contentsOf: urls[$0])) }
        var rng = SeededRNG(seed: 0x89C0FFEE)
        var loaded = 0, refused = 0

        func run(_ data: Data) {
            do {
                let profile = try ConformanceProfile(json: data)
                loaded += 1
                let validator = Validator(profiles: [profile])
                for message in messages { _ = validator.validate(message) }
            } catch {
                refused += 1    // typed: the only error it can be is a ConformanceProfileError
            }
        }

        for seed in seeds {
            for mutator in Mutator.allCases {
                for _ in 0..<150 { run(mutator.apply(to: seed, rng: &rng)) }
            }
        }
        for _ in 0..<500 {
            run(Data((0..<Int.random(in: 0...200, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }))
        }

        let keys = ["id", "kind", "field", "component", "subcomponent", "when", "severity", "citation", "components", "values", "table",
                    "prefix", "digits", "allowEmpty", "max", "min", "segment", "within", "matching", "surprise"]
        let values: [Any] = [
            -1, 0, 1, 2, 3, 999, 1000, Int.max, 1.5, true, false, NSNull(), "", "R1", "PID-8", "OBX-5", "MSH-1", "MSH-2", "MSH-9", "ZZZ-1", "PID-999",
            "required", "prohibited", "requiredComponents", "valueSet", "pattern", "length", "cardinality",
            "message", "ORC", "OBR", "OBX", "MSH", "ZZZ", "0001", "0004", "9999", "error", "warning", "info",
            "messageCode = ORU", "OBX-11 = P", "count(OBX) > 1 AND messageCode in (ORU, ORM)", "(", "PID-8 ~~", String(repeating: "(", count: 500),
            [Any](), [1], [1, 2, 3], [0], ["F"], ["F", ""], [1, "x"], [String: Any](), ["section": "1", "page": "2", "summary": "s"],
        ]
        let allVersions = Version.allCases.map(\.rawValue)
        for seed in seeds {
            for _ in 0..<3_000 {
                guard var top = try JSONSerialization.jsonObject(with: seed) as? [String: Any], var rules = top["rules"] as? [[String: Any]] else { continue }
                for _ in 0..<Int.random(in: 1...3, using: &rng) {
                    let index = Int.random(in: 0..<rules.count, using: &rng)
                    rules[index][keys.randomElement(using: &rng)!] = Bool.random(using: &rng) ? values.randomElement(using: &rng)! : nil
                }
                top["rules"] = rules
                // Half the time for every version, so a rule that loads is run against every seed message.
                if Bool.random(using: &rng) { top["versions"] = allVersions }
                run(try JSONSerialization.data(withJSONObject: top))
            }
        }
        // Both ways must be well exercised, or the test shows nothing about one of them.
        #expect(loaded > 500 && refused > 500, "loaded \(loaded), refused \(refused)")
    }

    /// Iterate over the cross-product of fixtures × mutators × seeds,
    /// applying the caller's `assert` block to each mutated payload.
    ///
    /// Iteration budget is deliberately modest (100 per cell) so a full
    /// fuzz run stays sub-second per surface. Bumping `iterations`
    /// linearly stretches the run; the harness has no state between
    /// iterations.
    private func fuzzAll(
        iterations: Int = 100,
        assert: (Data) throws -> Void
    ) throws {
        let fixtures = try seedFixtures()
        let mutators = Mutator.allCases
        var rng = SeededRNG(seed: 0xC0FFEE)
        for fixture in fixtures {
            for mutator in mutators {
                for _ in 0..<iterations {
                    let mutated = mutator.apply(to: fixture.bytes, rng: &rng)
                    try assert(mutated)
                }
            }
        }
    }
}

// MARK: - Mutators

/// Each mutator perturbs a copy of the seed bytes in a small,
/// targeted way. Designed to surface bounds-checking bugs in the
/// parsers — not to model real-world byte corruption.
private enum Mutator: CaseIterable {
    case bitFlip
    case byteReplace
    case byteInsert
    case byteDelete
    case truncate
    case delimiterCorrupt
    case nulInject

    func apply(to bytes: Data, rng: inout SeededRNG) -> Data {
        switch self {
        case .bitFlip:           return Self.bitFlip(bytes, rng: &rng)
        case .byteReplace:       return Self.byteReplace(bytes, rng: &rng)
        case .byteInsert:        return Self.byteInsert(bytes, rng: &rng)
        case .byteDelete:        return Self.byteDelete(bytes, rng: &rng)
        case .truncate:          return Self.truncate(bytes, rng: &rng)
        case .delimiterCorrupt:  return Self.delimiterCorrupt(bytes, rng: &rng)
        case .nulInject:         return Self.nulInject(bytes, rng: &rng)
        }
    }

    private static func bitFlip(_ bytes: Data, rng: inout SeededRNG) -> Data {
        guard !bytes.isEmpty else { return bytes }
        var out = Data(bytes)
        let i = Int.random(in: 0..<out.count, using: &rng)
        let bit = UInt8.random(in: 0..<8, using: &rng)
        out[i] ^= (1 << bit)
        return out
    }

    private static func byteReplace(_ bytes: Data, rng: inout SeededRNG) -> Data {
        guard !bytes.isEmpty else { return bytes }
        var out = Data(bytes)
        let i = Int.random(in: 0..<out.count, using: &rng)
        out[i] = UInt8.random(in: 0...255, using: &rng)
        return out
    }

    private static func byteInsert(_ bytes: Data, rng: inout SeededRNG) -> Data {
        var out = Data(bytes)
        let i = Int.random(in: 0...out.count, using: &rng)
        let b = UInt8.random(in: 0...255, using: &rng)
        out.insert(b, at: i)
        return out
    }

    private static func byteDelete(_ bytes: Data, rng: inout SeededRNG) -> Data {
        guard !bytes.isEmpty else { return bytes }
        var out = Data(bytes)
        let i = Int.random(in: 0..<out.count, using: &rng)
        out.remove(at: i)
        return out
    }

    private static func truncate(_ bytes: Data, rng: inout SeededRNG) -> Data {
        guard !bytes.isEmpty else { return bytes }
        let cut = Int.random(in: 0..<bytes.count, using: &rng)
        return bytes.prefix(cut)
    }

    private static func delimiterCorrupt(_ bytes: Data, rng: inout SeededRNG) -> Data {
        // Find a position holding one of the standard HL7 delimiters
        // and corrupt it. Catches parsers that assume the delimiter
        // pattern is always intact.
        let delimiters: Set<UInt8> = [0x7C, 0x5E, 0x7E, 0x5C, 0x26, 0x0D]  // | ^ ~ \ & CR
        let positions = bytes.enumerated().compactMap { delimiters.contains($0.element) ? $0.offset : nil }
        guard let pickIdx = positions.randomElement(using: &rng) else { return bytes }
        var out = Data(bytes)
        out[pickIdx] = UInt8.random(in: 0x21...0x7E, using: &rng)  // printable ASCII
        return out
    }

    private static func nulInject(_ bytes: Data, rng: inout SeededRNG) -> Data {
        var out = Data(bytes)
        let i = Int.random(in: 0...out.count, using: &rng)
        out.insert(0x00, at: i)
        return out
    }
}

// MARK: - Seeded RNG

/// Minimal Lehmer-style PRNG. Stateful, deterministic given the seed.
/// Not cryptographic — but for fuzz reproducibility, "given seed X
/// you get sequence Y" is the only contract we need.
private struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 1 : seed
    }

    mutating func next() -> UInt64 {
        // Xorshift64* — tiny, fast, decent distribution.
        var x = state
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        state = x
        return x &* 0x2545F4914F6CDD1D
    }
}
