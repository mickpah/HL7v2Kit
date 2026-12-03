// HL7v2KitAnonymise: strip PHI from a v2 message file per spec section 10.
//
// Usage:
//   swift run HL7v2KitAnonymise <input.hl7> [output.hl7]
//
// If output is omitted, writes to stdout. The tool parses the input, replaces the PHI-bearing
// fields with deterministic synthetic values through the library's Anonymiser, and
// re-serialises. A salt hashed from the whole input and each original value choose its replacement
// (every date of the file moves by the salt's one shift), so the same input always gives
// byte-identical output, which keeps the step reproducible for CI gates. The salt is never written
// out: the output does not hold what it is computed from, so the values cannot be worked back (#83).

import Foundation
import HL7v2Kit

// MARK: - Entry point

@main
struct Anonymise {
    static func main() {
        exit(run(CommandLine.arguments))
    }

    /// The tool's work. Returns 0 on success; on any failure writes one line to standard error
    /// and returns 1. An error thrown out of `main` would trap (exit 133) instead (#18).
    /// `standardError` receives every line meant for standard error, so a test can read them.
    static func run(
        _ args: [String],
        standardError: (String) -> Void = { FileHandle.standardError.write(Data($0.utf8)) }
    ) -> Int32 {
        guard args.count >= 2 else {
            standardError("usage: HL7v2KitAnonymise <input.hl7> [output.hl7]\n")
            return 1
        }
        let inputURL = URL(fileURLWithPath: args[1])
        let outputURL = args.count >= 3 ? URL(fileURLWithPath: args[2]) : nil
        do {
            let inputData = try Data(contentsOf: inputURL)
            let message = try Parser().parse(inputData)
            // An ID that is not three characters names no segment the anonymiser covers, so its
            // values would pass through unscrubbed; refuse the file instead (fail closed).
            if let odd = message.segments.first(where: { $0.segmentID.count != 3 }) {
                standardError(
                    "HL7v2KitAnonymise: segment ID '\(odd.segmentID)' is not three characters; not anonymised\n")
                return 1
            }
            let salt = deriveSalt(from: inputData)
            let scrubbed = scrub(message, salt: salt)
            let outputData = scrubbed.serialize()

            if let outputURL {
                try outputData.write(to: outputURL)
                standardError("anonymised \(inputURL.lastPathComponent) → \(outputURL.lastPathComponent)\n")
            } else {
                FileHandle.standardOutput.write(outputData)
            }
            return 0
        } catch {
            standardError("HL7v2KitAnonymise: \(error)\n")
            return 1
        }
    }
}

// MARK: - Salt

/// The per-file salt: FNV-1a over every byte of the input, through SplitMix64's step, as a
/// non-negative 63-bit value. The same input gives the same salt and so the same output; any
/// change to the input gives another. It was MSH-10's djb2 hash, which the output keeps, so
/// anyone could recompute it and, from it, the date shift and every value (#83, the review).
func deriveSalt(from data: Data) -> Int {
    var hash: UInt64 = 0xCBF2_9CE4_8422_2325
    for byte in data { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3 }
    var z = hash &+ 0x9E37_79B9_7F4A_7C15
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return Int(truncatingIfNeeded: (z ^ (z >> 31)) & 0x7FFF_FFFF_FFFF_FFFF)
}

/// The tool's rule: every synthetic value chosen from `salt` and the value it replaces.
func scrub(_ message: Message, salt: Int) -> Message {
    Anonymiser(legacySalt: salt).anonymise(message)
}
