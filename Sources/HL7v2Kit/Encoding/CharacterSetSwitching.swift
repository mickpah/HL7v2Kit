// CharacterSetSwitching.swift
// #73: switching to MSH-18's alternate character sets (v2.5.1 CH02 2.7.2, 2.15.9.18 and 2.15.9.20, Table 0356).

/// The scheme MSH-20 names for switching to the alternate character sets MSH-18's later repetitions list
/// (HL7 Table 0356).
///
/// - Note: **Open** enum per ADR-014: switch with `@unknown default`.
public enum CharacterSetSwitching: Sendable, Equatable, Hashable {
    /// `ISO 2022-1994`: the ISO 2022 escape sequences themselves, the ESC byte included. HL7's delimiters stay in the
    /// basic one-byte set, so a value returns to it before each delimiter.
    case iso2022
    /// `2.3`: HL7's own escapes, `\Cxxyy\` and `\Mxxyyzz\` (v2.5.1 section 2.7.2), which spell the ISO 2022 escape's
    /// bytes in hexadecimal.
    case hl7Escapes

    /// The Table 0356 code.
    public var wireValue: String {
        switch self {
        case .iso2022: return "ISO 2022-1994"
        case .hl7Escapes: return "2.3"
        }
    }

    /// The scheme MSH-20 names, read case-insensitively; `nil` for an empty MSH-20, the HL7 null or another value.
    public init?(mshField20 raw: String) {
        switch raw.trimmingCharacters(in: .whitespaces).uppercased() {
        case "ISO 2022-1994": self = .iso2022
        case "2.3": self = .hl7Escapes
        default: return nil
        }
    }
}

/// A way the bytes of a message break HL7's character-set switching rules. ``ParserOptions/rejectCharacterSetFaults``
/// (set by ``ParserOptions/strict``) makes the parser refuse it as ``ParseError/characterSetFault(_:atByte:)``;
/// otherwise the message is read as each case says and ``Validator`` reports
/// ``IssueCode/characterSetFault(_:)``, an error.
///
/// - Note: **Open** enum per ADR-014: switch with `@unknown default`.
public enum CharacterSetFault: Sendable, Equatable, Hashable {
    /// A delimiter, segment terminator or other byte the switched set does not hold, before the value returned to the
    /// basic set (Table 0356: "just before and just after delimiters, character encoding status should be the basic
    /// one byte set"). The switch ends there and the byte is read in the basic set. A missing return before a
    /// delimiter that is also a byte of the switched set (`^`, `\`, `&` inside JIS X 0208) cannot be seen.
    case notReturned
    /// A two-byte code its set does not define. A vendor row the platform reads (NEC's row 13, IBM's rows 89 to 91, as
    /// Windows-encoded ISO-2022-JP writes them) is read as its character and written back under its code; any other
    /// code is read as U+FFFD.
    case undefinedCode
    /// A switch to a set no MSH-18 repetition names.
    case undeclaredSet
    /// A switch to an alternate set while MSH-20 does not name the scheme (`ISO 2022-1994`) and MSH-18's first
    /// repetition is not itself an ISO 2022 set.
    case undeclaredScheme
    /// A byte above 0x7F that neither the default set nor a switched set reads (under a 7-bit default such as
    /// `ISO IR87`), read as U+FFFD.
    case eightBitByte
    /// The message ends before returning to the basic set.
    case endsSwitched
    /// A character only an alternate set writes, in a value whose data type is not FT, ST or TX (v2.5.1 section 2.7.2;
    /// v2.9 section 2.14.9.18: alternates apply "only to fields of the FT, ST and TX data types"), or on v2.3 and
    /// v2.3.1 in a field that is not PN or XPN (section 2.9.2). Reported by ``Validator`` only.
    case outsideTextType
}
