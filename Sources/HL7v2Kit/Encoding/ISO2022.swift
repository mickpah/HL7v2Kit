// ISO2022.swift
// The ISO 2022 switching HL7 lists for alternate character sets (#73): v2.5.1 CH02 2.7.2 (2.9.2 on v2.3, 2.7.3 on
// v2.9), MSH-20 and Table 0356. A state machine over the bytes, each run read through a table built once from the
// platform's ISO-2022-JP-1 decoder or its ISO 8859 decoders. Delimiters are read only in the basic one-byte set
// (Table 0356; v2.3.1 CH01 1.6.1), so a JIS X 0208 byte equal to `|` stays inside its character.

import Foundation

/// A character set HL7 lists for switching: a 94-set designated to G0 (`ESC ( F`, `ESC $ F`, `ESC $ ( F`) or a
/// 96-set designated to G1 (`ESC - F`; JIS X 0201 katakana also as `ESC ) I`).
enum ISO2022Set: Hashable, Sendable {
    case ascii       // ISO IR6, `ESC ( B`
    case jisRoman    // ISO IR14, `ESC ( J`: ASCII but 0x5C is the yen sign and 0x7E the overline
    case katakana    // ISO IR13, `ESC ( I` (G0, 0x21-0x5F) or `ESC ) I` (G1, 0xA1-0xDF)
    case jisX0208    // ISO IR87, `ESC $ @` or `ESC $ B`
    case jisX0212    // ISO IR159, `ESC $ ( D`
    case latin(CharacterEncoding)  // an ISO 8859 part's upper half, `ESC - F`

    /// The set an escape designates, from the bytes after ESC (HL7's `\Cxxyy\` and `\Mxxyyzz\` spell the same bytes
    /// in hexadecimal), and whether it goes to G1. `nil` for a designation HL7 does not list.
    static func designated(by bytes: ArraySlice<UInt8>) -> (set: ISO2022Set, g1: Bool)? {
        switch Array(bytes) {
        case [0x28, 0x42]: return (.ascii, false)
        case [0x28, 0x4A]: return (.jisRoman, false)
        case [0x28, 0x49]: return (.katakana, false)
        case [0x29, 0x49]: return (.katakana, true)
        case [0x24, 0x40], [0x24, 0x42]: return (.jisX0208, false)
        case [0x24, 0x28, 0x44]: return (.jisX0212, false)
        case let b where b.count == 2 && b[0] == 0x2D: return latinParts[b[1]].map { (.latin($0), true) }
        default: return nil
        }
    }

    /// The nine ISO 8859 parts 2.7.2 lists, by their G1 final byte.
    static let latinParts: [UInt8: CharacterEncoding] = [
        0x41: .iso8859_1, 0x42: .iso8859_2, 0x43: .iso8859_3, 0x44: .iso8859_4, 0x4C: .iso8859_5,
        0x47: .iso8859_6, 0x46: .iso8859_7, 0x48: .iso8859_8, 0x4D: .iso8859_9,
    ]
}

/// Something the bytes do that HL7's switching rules do not allow, at a byte offset. Under `.strict` the parser
/// refuses it; under `.lenient` the reading recovers as each case says and the validator reports it.
struct ISO2022Fault: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// A delimiter, a control byte or a byte the switched set does not hold, before a return to the basic set:
        /// the switch ends there and the byte is read as ASCII.
        case notReturned
        /// A two-byte code its set does not define: read as U+FFFD.
        case undefinedPair
        /// A designation of a set MSH-18 does not name: read.
        case undeclaredSet
        /// A byte above 0x7F that neither the default set nor a G1 designation reads: read as U+FFFD.
        case eightBitByte
        /// An escape sequence HL7 does not list (ISO-2022-KR's, for one): refused under every policy.
        case unknownDesignation
        /// The bytes end outside the basic set.
        case endsSwitched
    }
    let kind: Kind
    let byteOffset: Int
}

/// The text a switched payload holds, the bytes each of its Unicode scalars occupies, and the faults met.
struct ISO2022Reading: Sendable {
    var text = ""
    /// One entry per Unicode scalar of ``text``. An escape that switches away from the basic set counts on the
    /// scalar after it; one that returns to it, on the scalar before it, so a value's bytes include both.
    var scalarWidths: [Int] = []
    var faults: [ISO2022Fault] = []
    /// Each designation of a set other than ASCII, where it starts.
    var switches: [Switch] = []

    struct Switch: Sendable, Equatable {
        let byteOffset: Int
        let set: ISO2022Set
    }
}

enum ISO2022 {
    static let escape: UInt8 = 0x1B

    /// Read `data` with `defaultSet` outside a switch. `delimiters` are the message's field separator and encoding
    /// characters; segment terminators (CR, LF) are always delimiters. `declared` limits the sets a designation may
    /// name (MSH-18's repetitions); `nil` takes any HL7 lists.
    static func read(_ data: Data, defaultSet: CharacterEncoding, delimiters: Set<UInt8>,
                     declared: Set<ISO2022Set>? = nil) -> ISO2022Reading {
        let bytes = [UInt8](data)
        let breaks = delimiters.union([0x0D, 0x0A])
        let defaultG1 = upperHalf(of: defaultSet)
        var reading = ISO2022Reading()
        var g0 = ISO2022Set.ascii
        var g1 = defaultG1
        var pending = 0  // escape bytes waiting for the next scalar
        var i = 0

        func emit(_ scalar: Unicode.Scalar, width: Int) {
            reading.text.unicodeScalars.append(scalar)
            reading.scalarWidths.append(width + pending)
            pending = 0
        }
        func fault(_ kind: ISO2022Fault.Kind, at offset: Int) {
            reading.faults.append(ISO2022Fault(kind: kind, byteOffset: offset))
        }
        // A return to the basic set (both graphic sets at their defaults) counts on the scalar before it.
        func settle(_ length: Int) {
            if g0 == .ascii, g1 == defaultG1, !reading.scalarWidths.isEmpty {
                reading.scalarWidths[reading.scalarWidths.count - 1] += length
            } else {
                pending += length
            }
        }

        while i < bytes.count {
            let byte = bytes[i]
            if byte == escape {
                let length = i + 3 < bytes.count && bytes[i + 1] == 0x24 && bytes[i + 2] == 0x28 ? 4 : 3
                guard i + length <= bytes.count, let (set, toG1) = ISO2022Set.designated(by: bytes[(i + 1)..<(i + length)]) else {
                    fault(.unknownDesignation, at: i)
                    emit(Unicode.Scalar(byte), width: 1)
                    i += 1
                    continue
                }
                if let declared, set != .ascii, set != defaultG1, !declared.contains(set) { fault(.undeclaredSet, at: i) }
                if set != .ascii { reading.switches.append(.init(byteOffset: i, set: set)) }
                // HL7 reads a switch to ASCII as the return to the default set, both graphic sets.
                if set == .ascii { g0 = .ascii; g1 = defaultG1 } else if toG1 { g1 = set } else { g0 = set }
                settle(length)
                i += length
                continue
            }
            // A space is a space in every 94-set.
            if byte == 0x20 {
                emit(" ", width: 1)
                i += 1
                continue
            }
            // In a switched G0 set a byte belongs to it, or the switch ends there (the sender's fault) and the byte is
            // read in the basic set.
            if g0 != .ascii, byte < 0x80 {
                switch g0 {
                case .jisRoman where (0x21...0x7E).contains(byte) && (!breaks.contains(byte) || byte == 0x5C || byte == 0x7E):
                    emit(byte == 0x5C ? "\u{A5}" : byte == 0x7E ? "\u{203E}" : Unicode.Scalar(byte), width: 1)
                    i += 1
                    continue
                case .katakana where (0x21...0x5F).contains(byte):
                    emit(Unicode.Scalar(0xFF61 + UInt32(byte - 0x21))!, width: 1)
                    i += 1
                    continue
                case .jisX0208, .jisX0212:
                    let rows = g0 == .jisX0208 ? jisX0208Rows : jisX0212Rows
                    let pairs = i + 1 < bytes.count && (0x21...0x7E).contains(bytes[i + 1])
                    if pairs, rows.contains(byte) || (0x21...0x7E).contains(byte) && !breaks.contains(byte) {
                        let code = UInt16(byte) << 8 | UInt16(bytes[i + 1])
                        if let scalar = (g0 == .jisX0208 ? jisX0208 : jisX0212)[code] {
                            emit(scalar, width: 2)
                        } else {
                            fault(.undefinedPair, at: i)
                            emit("\u{FFFD}", width: 2)
                        }
                        i += 2
                        continue
                    }
                default:
                    break
                }
                fault(.notReturned, at: i)
                g0 = .ascii
                g1 = defaultG1
            }
            if byte >= 0x80 {
                if let scalar = g1.flatMap({ highScalar(byte, in: $0) }) {
                    emit(scalar, width: 1)
                } else {
                    fault(.eightBitByte, at: i)
                    emit("\u{FFFD}", width: 1)
                }
                i += 1
                continue
            }
            // A G1 switch still in force at a delimiter or terminator.
            if breaks.contains(byte), g1 != defaultG1 {
                fault(.notReturned, at: i)
                g1 = defaultG1
            }
            emit(Unicode.Scalar(byte), width: 1)
            i += 1
        }
        if g0 != .ascii || g1 != defaultG1 { fault(.endsSwitched, at: bytes.count) }
        if pending > 0, !reading.scalarWidths.isEmpty { reading.scalarWidths[reading.scalarWidths.count - 1] += pending }
        return reading
    }

    /// A view of a wire payload for finding MSH-18 and MSH-20: switched runs read as their characters, so a JIS X 0208
    /// byte equal to a delimiter stays inside its value; every other byte read as Latin-1, as before (#73).
    static func probe(_ data: Data) -> String {
        read(data, defaultSet: .iso8859_1, delimiters: headerDelimiters(data)).text
    }

    /// The field separator and encoding characters of the first header (`MSH`, `FHS` or `BHS`), which are always in
    /// the basic set; HL7's defaults when the payload starts otherwise.
    static func headerDelimiters(_ data: Data) -> Set<UInt8> {
        let head = [UInt8](data.prefix(8))
        guard head.count >= 5, [Array("MSH".utf8), Array("FHS".utf8), Array("BHS".utf8)].contains(Array(head.prefix(3))) else {
            return Set("|^~\\&".utf8)
        }
        let separator = head[3]
        return Set([separator] + head[4...].prefix { $0 != separator && $0 != 0x0D })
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

    /// `text` written under `defaultSet` with the ISO 2022 escapes (#73): what the default writes as it is, anything else
    /// in the first set, in MSH-18's order, that holds it, switched to by its escape; back to the default before every
    /// character the default writes (so before every delimiter) and at the end, G1 by its own designation (`ESC - A`
    /// for an 8859/1 default, which any ISO 2022 reader takes) and G0 by `ESC ( B`. `nil` when a character no set
    /// writes.
    static func encode(_ text: String, defaultSet: CharacterEncoding, alternates: [CharacterEncoding]) -> Data? {
        let base = base(of: defaultSet)
        let defaultG1 = upperHalf(of: base)
        let sets = ([defaultSet] + alternates).flatMap(sets(declaredBy:))
        var out: [UInt8] = []
        var g0 = ISO2022Set.ascii
        var g1 = defaultG1
        func backToDefault() {
            if g1 != defaultG1, case .latin(let part)? = defaultG1, let final = latinFinal[part] {
                out += [escape, 0x2D, final]
                g1 = defaultG1
            }
            if g0 != .ascii || g1 != defaultG1 {
                out += [escape, 0x28, 0x42]
                g0 = .ascii
                g1 = defaultG1
            }
        }
        func designate(_ set: ISO2022Set, _ bytes: [UInt8], g1Set: Bool = false) {
            if g1Set ? g1 != set : g0 != set { out += [escape] + bytes }
            if g1Set { g1 = set } else { g0 = set }
        }
        for scalar in text.unicodeScalars {
            if scalar.isASCII {
                backToDefault()
                out.append(UInt8(scalar.value))
                continue
            }
            if base != .ascii, let byte = base.encode(String(scalar)), byte.count == 1 {
                backToDefault()
                out += byte
                continue
            }
            guard let set = sets.first(where: { $0 != .ascii && holds(scalar, in: $0) }) else { return nil }
            switch set {
            case .ascii:
                return nil
            case .jisRoman:
                designate(.jisRoman, [0x28, 0x4A])
                out.append(scalar == "\u{A5}" ? 0x5C : 0x7E)
            case .katakana:
                designate(.katakana, [0x28, 0x49])
                out.append(UInt8(scalar.value - 0xFF61 + 0x21))
            case .jisX0208, .jisX0212:
                guard let code = (set == .jisX0208 ? jisX0208Codes : jisX0212Codes)[scalar] else { return nil }
                designate(set, set == .jisX0208 ? [0x24, 0x42] : [0x24, 0x28, 0x44])
                out += [UInt8(code >> 8), UInt8(code & 0xFF)]
            case .latin(let part):
                guard let final = latinFinal[part], let index = latinUpperHalves[part]?.firstIndex(of: scalar) else { return nil }
                designate(set, [0x2D, final], g1Set: true)
                out.append(UInt8(0x80 + index))
            }
        }
        backToDefault()
        return Data(out)
    }

    // Each listed ISO 8859 part's G1 final byte.
    static let latinFinal: [CharacterEncoding: UInt8] = Dictionary(uniqueKeysWithValues: ISO2022Set.latinParts.map { ($1, $0) })

    /// Whether `text` can be written under `defaultSet`, or for a one-byte or ISO 2022 default, in any set it or
    /// `alternates` make available for switching.
    static func canWrite(_ text: String, defaultSet: CharacterEncoding, alternates: [CharacterEncoding]) -> Bool {
        if defaultSet.encodes(text) { return true }
        guard switches(under: defaultSet) else { return false }
        let sets = ([defaultSet] + alternates).flatMap(sets(declaredBy:))
        return text.unicodeScalars.allSatisfy { scalar in
            defaultSet.encodes(String(scalar)) || sets.contains { holds(scalar, in: $0) }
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

    /// Whether `scalar` can be written in `set` (ASCII outside a switch counts for every set but JIS-Roman's two).
    static func holds(_ scalar: Unicode.Scalar, in set: ISO2022Set) -> Bool {
        switch set {
        case .ascii: return scalar.isASCII
        case .jisRoman: return scalar.isASCII && scalar != "\\" && scalar != "~" || scalar == "\u{A5}" || scalar == "\u{203E}"
        case .katakana: return (0xFF61...0xFF9F).contains(scalar.value)
        case .jisX0208: return jisX0208Codes[scalar] != nil
        case .jisX0212: return jisX0212Codes[scalar] != nil
        case .latin(let part): return scalar.isASCII || latinUpperHalves[part]?.contains(scalar) == true
        }
    }

    // Each two-byte set's codes by character, the lowest code where a character has two.
    static let jisX0208Codes = reverse(jisX0208)
    static let jisX0212Codes = reverse(jisX0212)
    private static func reverse(_ table: [UInt16: Unicode.Scalar]) -> [Unicode.Scalar: UInt16] {
        var codes: [Unicode.Scalar: UInt16] = [:]
        for (code, scalar) in table.sorted(by: { $0.key < $1.key }) where codes[scalar] == nil { codes[scalar] = code }
        return codes
    }

    // The G1 set an 8-bit default reads its upper half with (`nil` for a 7-bit one).
    static func upperHalf(of encoding: CharacterEncoding) -> ISO2022Set? {
        switch encoding {
        case .isoIR14: return .katakana
        case let e where ISO2022Set.latinParts.values.contains(e): return .latin(e)
        default: return nil
        }
    }

    static func highScalar(_ byte: UInt8, in set: ISO2022Set) -> Unicode.Scalar? {
        switch set {
        case .katakana: return (0xA1...0xDF).contains(byte) ? Unicode.Scalar(0xFF61 + UInt32(byte - 0xA1)) : nil
        case .latin(let part): return latinUpperHalves[part]?[Int(byte) - 0x80]
        default: return nil
        }
    }

    // The upper half (0x80-0xFF) of each listed ISO 8859 part, read once through the platform.
    static let latinUpperHalves: [CharacterEncoding: [Unicode.Scalar?]] = {
        var tables: [CharacterEncoding: [Unicode.Scalar?]] = [:]
        for part in ISO2022Set.latinParts.values {
            tables[part] = (0x80...0xFF).map { part.decode(Data([UInt8($0)]))?.unicodeScalars.first }
        }
        return tables
    }()

    // Rows each two-byte set defines (JIS X 0208: 1-8 and 16-84; JIS X 0212: 2, 6, 7, 9-11 and 16-77). The platform
    // also reads vendor rows (NEC's row 13, IBM's 89-92), which ISO IR87 and ISO IR159 do not define.
    static let jisX0208Rows: Set<UInt8> = Set(0x21...0x28).union(0x30...0x74)
    static let jisX0212Rows: Set<UInt8> = Set([0x22, 0x26, 0x27, 0x29, 0x2A, 0x2B]).union(0x30...0x6D)

    static let jisX0208 = table(designation: [escape, 0x24, 0x42], rows: jisX0208Rows)
    static let jisX0212 = table(designation: [escape, 0x24, 0x28, 0x44], rows: jisX0212Rows)

    // Every defined code of a two-byte set, read once through the platform's ISO-2022-JP-1 decoder.
    private static func table(designation: [UInt8], rows: Set<UInt8>) -> [UInt16: Unicode.Scalar] {
        let jp1 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.ISO_2022_JP_1.rawValue)))
        var table: [UInt16: Unicode.Scalar] = [:]
        for row in rows.sorted() {
            for cell in UInt8(0x21)...0x7E {
                let bytes = designation + [row, cell, escape, 0x28, 0x42]
                if let text = String(data: Data(bytes), encoding: jp1), text.unicodeScalars.count == 1 {
                    table[UInt16(row) << 8 | UInt16(cell)] = text.unicodeScalars.first
                }
            }
        }
        return table
    }
}
