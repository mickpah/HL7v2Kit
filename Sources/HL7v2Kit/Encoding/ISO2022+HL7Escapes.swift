// ISO2022+HL7Escapes.swift
// #73: HL7's own switching escapes, `\Cxxyy\` and `\Mxxyyzz\` (MSH-20 `2.3`; v2.5.1 CH02 2.7.2), which spell an
// ISO 2022 escape's bytes in hexadecimal. Split from ISO2022.swift.

import Foundation

extension ISO2022 {
    /// The switch HL7's escape at `i` makes (`\C` and four hexadecimal digits, or `\M` and four or six, then the
    /// escape character), its set, whether to G1, and its length; `nil` for any other escape.
    static func hl7Designation(_ bytes: [UInt8], at i: Int, escape: UInt8) -> (set: ISO2022Set, g1: Bool, length: Int)? {
        guard i + 1 < bytes.count, bytes[i + 1] == 0x43 || bytes[i + 1] == 0x4D else { return nil }
        let multiByte = bytes[i + 1] == 0x4D
        var digits: [UInt8] = []
        var j = i + 2
        while j < bytes.count, digits.count < 6, let value = hexValue(bytes[j]) { digits.append(value); j += 1 }
        guard j < bytes.count, bytes[j] == escape, digits.count == 4 || multiByte && digits.count == 6 else { return nil }
        let designation = stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
        guard let (set, g1) = ISO2022Set.designated(by: designation[...]),
              multiByte == (set == .jisX0208 || set == .jisX0212) else { return nil }
        return (set, g1, j - i + 1)
    }

    /// Whether `bytes` hold one of HL7's switching escapes (`\M2442\` and kin) with `escape`.
    static func holdsHL7Switch(_ data: Data, escape: UInt8) -> Bool {
        // Most payloads hold no `\C` or `\M` at all: one memchr walk over the escape characters answers without copying.
        let candidate = data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard let base = raw.baseAddress else { return false }
            var offset = 0
            while offset < raw.count, let hit = memchr(base + offset, Int32(escape), raw.count - offset) {
                let at = base.distance(to: UnsafeRawPointer(hit))
                if at + 1 < raw.count, raw[at + 1] == 0x4D || raw[at + 1] == 0x43 { return true }
                offset = at + 1
            }
            return false
        }
        guard candidate else { return false }
        // Escapes pair up: the escape character that closes another escape opens none (`\E\M2442\E\` is text), and
        // an escape runs no further than a delimiter (MSH-2's own escape character closes nothing).
        let bytes = [UInt8](data)
        let breaks = headerDelimiters(data).union([0x0D, 0x0A])
        var i = 0
        while i < bytes.count {
            guard bytes[i] == escape else { i += 1; continue }
            if hl7Designation(bytes, at: i, escape: escape) != nil { return true }
            var j = i + 1
            while j < bytes.count, bytes[j] != escape, !breaks.contains(bytes[j]) { j += 1 }
            i = j < bytes.count && bytes[j] == escape ? j + 1 : j
        }
        return false
    }

    /// ``holdsHL7Switch(_:escape:)`` for text, with the escape character its header names; a scan of its bytes first.
    static func holdsHL7Switch(_ text: String) -> Bool {
        let escape = headerEscape(Data(text.utf8.prefix(8)))
        var previous: UInt8 = 0
        guard text.utf8.contains(where: { byte in defer { previous = byte }; return previous == escape && (byte == 0x4D || byte == 0x43) })
        else { return false }
        return holdsHL7Switch(Data(text.utf8), escape: escape)
    }

    static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: return byte - 0x30
        case 0x41...0x46: return byte - 0x41 + 10
        case 0x61...0x66: return byte - 0x61 + 10
        default: return nil
        }
    }

    /// The sets an MSH-18 code makes available for switching: its own, and for an ISO 2022 code the sets it names.
    /// Empty for a multi-byte or Unicode set, under which switching is not read (owner, 2 Dec).
    static func sets(declaredBy encoding: CharacterEncoding) -> [ISO2022Set] {
        switch encoding {
        case .ascii: return [.ascii]
        case .isoIR14: return [.jisRoman, .katakana]
        case .isoIR87: return [.jisX0208]
        case .isoIR159: return [.jisX0212]
        case .jisX0202: return [.jisRoman, .katakana, .jisX0208, .jisX0212]
        case let e where ISO2022Set.latinParts.values.contains(e): return [.latin(e)]
        default: return []
        }
    }

    /// Whether switching is read under `encoding` as MSH-18's first repetition: a one-byte set or an ISO 2022 set.
    static func switches(under encoding: CharacterEncoding) -> Bool {
        encoding == .ascii || encoding == .isoIR87 || encoding == .isoIR159 || encoding == .jisX0202 || !sets(declaredBy: encoding).isEmpty
    }

    /// The set a default reads outside a switch: ASCII for the ISO 2022 sets, which reach their own by escapes.
    static func base(of encoding: CharacterEncoding) -> CharacterEncoding {
        encoding == .isoIR87 || encoding == .isoIR159 || encoding == .jisX0202 ? .ascii : encoding
    }
}
