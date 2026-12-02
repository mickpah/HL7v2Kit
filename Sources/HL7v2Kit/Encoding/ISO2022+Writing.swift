// ISO2022+Writing.swift
// #73: writing text with the ISO 2022 switching HL7 lists, and what each set can write. Split from ISO2022.swift,
// which reads.

import Foundation

extension ISO2022 {
    /// `text` written under `defaultSet` with the ISO 2022 escapes (#73): what the default writes as it is, anything else
    /// in the first set, in MSH-18's order, that holds it, switched to by its escape; back to the default before every
    /// character the default writes (so before every delimiter) and at the end, G1 by its own designation (`ESC - A`
    /// for an 8859/1 default, which any ISO 2022 reader takes) and G0 by `ESC ( B`. With `hl7Escape`, each designation
    /// is written as HL7's escape instead (`\M2442\`, `\C2842\`; MSH-20 `2.3`). `nil` when a character no set writes.
    /// `lenient` (the serialiser's, for a switched message; owner, 2 Dec) writes a vendor-row character a lenient read
    /// kept under its vendor code when JIS X 0208 is declared, and `?` for any other character no declared set writes,
    /// so the rest keeps its bytes.
    static func encode(_ text: String, defaultSet: CharacterEncoding, alternates: [CharacterEncoding],
                       hl7Escape: Character? = nil, lenient: Bool = false) -> Data? {
        let base = base(of: defaultSet)
        let defaultG1 = upperHalf(of: base)
        let sets = ([defaultSet] + alternates).flatMap(sets(declaredBy:))
        var out: [UInt8] = []
        var g0 = ISO2022Set.ascii
        var g1 = defaultG1
        // A designation: ESC and its bytes, or HL7's escape spelling them in hexadecimal (C for one byte, M for two).
        func write(_ bytes: [UInt8]) {
            guard let hl7Escape, let mark = hl7Escape.asciiValue else { out += [escape] + bytes; return }
            let kind: UInt8 = bytes.first == 0x24 ? 0x4D : 0x43
            out += [mark, kind] + Array(bytes.map { String(format: "%02X", $0) }.joined().utf8) + [mark]
        }
        func backToDefault() {
            if g1 != defaultG1, case .latin(let part)? = defaultG1, let final = latinFinal[part] {
                write([0x2D, final])
                g1 = defaultG1
            }
            if g0 != .ascii || g1 != defaultG1 {
                write([0x28, 0x42])
                g0 = .ascii
                g1 = defaultG1
            }
        }
        func designate(_ set: ISO2022Set, _ bytes: [UInt8], g1Set: Bool = false) {
            if g1Set ? g1 != set : g0 != set { write(bytes) }
            if g1Set { g1 = set } else { g0 = set }
        }
        for scalar in text.unicodeScalars {
            if scalar.isASCII {
                backToDefault()
                out.append(UInt8(scalar.value))
                continue
            }
            if let byte = defaultByte(scalar, base) {
                backToDefault()
                out.append(byte)
                continue
            }
            guard let set = sets.first(where: { $0 != .ascii && holds(scalar, in: $0) }) else {
                guard lenient else { return nil }
                if sets.contains(.jisX0208), let code = jisX0208VendorCodes[scalar] {
                    designate(.jisX0208, [0x24, 0x42])
                    out += [UInt8(code >> 8), UInt8(code & 0xFF)]
                } else {
                    backToDefault()
                    out.append(0x3F)
                }
                continue
            }
            switch set {
            case .ascii:
                return nil
            case .jisRoman:
                designate(.jisRoman, [0x28, 0x4A])
                out.append(scalar == "\u{A5}" ? 0x5C : 0x7E)
            case .katakana where hl7Escape != nil:
                // HL7 lists katakana as `\C2949\`, G1 and its 8-bit bytes, so no byte of it equals the escape character.
                designate(.katakana, [0x29, 0x49], g1Set: true)
                out.append(UInt8(scalar.value - 0xFF61 + 0xA1))
            case .katakana:
                designate(.katakana, [0x28, 0x49])
                out.append(UInt8(scalar.value - 0xFF61 + 0x21))
            case .jisX0208, .jisX0212:
                guard let code = (set == .jisX0208 ? jisX0208Codes : jisX0212Codes)[scalar] else { return nil }
                designate(set, set == .jisX0208 ? [0x24, 0x42] : [0x24, 0x28, 0x44])
                out += [UInt8(code >> 8), UInt8(code & 0xFF)]
            case .latin(let part):
                guard let final = latinFinal[part], let byte = latinCodes[part]?[scalar] else { return nil }
                designate(set, [0x2D, final], g1Set: true)
                out.append(byte)
            }
        }
        backToDefault()
        return Data(out)
    }

    // The byte a one-byte default writes `scalar` as, above 0x7F: its 8859 upper half, or ISO IR14's katakana.
    static func defaultByte(_ scalar: Unicode.Scalar, _ base: CharacterEncoding) -> UInt8? {
        if base == .isoIR14 { return (0xFF61...0xFF9F).contains(scalar.value) ? UInt8(scalar.value - 0xFF61 + 0xA1) : nil }
        return latinCodes[base]?[scalar]
    }

    // Each listed ISO 8859 part's upper half by character, for writing.
    static let latinCodes: [CharacterEncoding: [Unicode.Scalar: UInt8]] = latinUpperHalves.mapValues { half in
        var codes: [Unicode.Scalar: UInt8] = [:]
        for (index, scalar) in half.enumerated() { if let scalar { codes[scalar] = UInt8(0x80 + index) } }
        return codes
    }

    // The vendor rows' codes by character, for writing back what a lenient read kept (owner, 2 Dec).
    static let jisX0208VendorCodes = reverse(jisX0208Vendor)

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

    /// Whether `scalar` can be written in `set` (ASCII outside a switch counts for every set but JIS-Roman's two).
    static func holds(_ scalar: Unicode.Scalar, in set: ISO2022Set) -> Bool {
        switch set {
        case .ascii: return scalar.isASCII
        case .jisRoman: return scalar.isASCII && scalar != "\\" && scalar != "~" || scalar == "\u{A5}" || scalar == "\u{203E}"
        case .katakana: return (0xFF61...0xFF9F).contains(scalar.value)
        case .jisX0208: return jisX0208Codes[scalar] != nil
        case .jisX0212: return jisX0212Codes[scalar] != nil
        case .latin(let part): return scalar.isASCII || latinCodes[part]?[scalar] != nil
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
}
