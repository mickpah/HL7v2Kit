// HL7v2KitAnonymise: strip PHI from a v2 message file per spec section 10.
//
// Usage:
//   swift run HL7v2KitAnonymise <input.hl7> [output.hl7]
//
// If output is omitted, writes to stdout. The tool parses the input, replaces the PHI-bearing
// fields with deterministic synthetic values through the library's Anonymiser, and
// re-serialises. A salt derived from MSH-10 and each original value choose its replacement (every
// date of the file moves by the salt's one shift), so the same input always gives byte-identical
// output, which keeps the step reproducible for CI gates.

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
            let salt = deriveSalt(from: message)
            let scrubbed = scrub(message, salt: salt)
            let outputData = scrubbed.serialize()

            if let outputURL {
                try outputData.write(to: outputURL)
                standardError("anonymised \(inputURL.lastPathComponent) → \(outputURL.lastPathComponent) (salt=\(salt))\n")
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

/// Derive a per-file salt from MSH-10 (the message control ID). Same input
/// MSH-10 → same salt → same scrubbed output. If MSH-10 is missing or
/// empty, falls back to a hash of the entire message bytes.
func deriveSalt(from message: Message) -> Int {
    let mshControlID = message["MSH-10"] ?? ""
    let seed = mshControlID.isEmpty ? String(describing: message.segments.count) : mshControlID
    var hash = 5381
    for byte in seed.utf8 {
        hash = ((hash << 5) &+ hash) &+ Int(byte)   // djb2
    }
    return hash & 0x7FFFFFFF   // mask to non-negative
}

/// The tool's rule: every synthetic value chosen from `salt` and the value it replaces.
func scrub(_ message: Message, salt: Int) -> Message {
    Anonymiser(legacySalt: salt).anonymise(message)
}
