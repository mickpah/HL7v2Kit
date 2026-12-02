// PORTABLE KERNEL — keep this file Foundation-free and byte/character-level.
// A future Rust/Go port translates this file directly. No NSRegularExpression,
// NSString, DateFormatter, CharacterSet, locale-aware ops, protocols, or
// generics in the parse path. `Data` only at the edges (to/from [UInt8]).
// See docs/design/architecture-decisions.md#adr-006-portable-core-boundary

// ParseError.swift
// Public error type for the parser.

import Foundation

/// Errors thrown while parsing an HL7 v2 message.
///
/// - Note: **Open** enum per ADR-014 — may gain cases in a minor release as
///   new failure modes are surfaced; switch with `@unknown default`.
public enum ParseError: Error, Equatable, Sendable, CustomStringConvertible {
    case emptyInput
    case missingMSH
    case invalidMSH(reason: String)
    case unsupportedVersion(found: String)
    case unknownSegment(id: String, position: Int)
    case unsupportedCharacterEncoding(declared: String)
    case truncatedMessage(atByte: Int)
    /// A streamed message passed the byte limit it was read under.
    case messageTooLarge(limit: Int)
    /// Under ``LineTerminatorPolicy/strict``, a line feed stands where a segment terminator
    /// would be: segment `position` (1-based) starts with a line feed (`\r\n` endings), follows
    /// a bare one (`\n` endings, a line feed followed by a segment ID and the field separator),
    /// or would follow a line feed that is the last byte of the input. Only
    /// ``LineTerminatorPolicy/lenient`` reads any of these as a terminator. The
    /// check reads bytes, not meaning: a value that holds a line feed directly before text
    /// shaped like a segment ID and the field separator is rejected too.
    case lineFeedAfterSegmentTerminator(position: Int)
    /// Under ``ParserOptions/rejectCharacterSetFaults`` (set by ``ParserOptions/strict``), the bytes break HL7's
    /// character-set switching rules at byte `atByte` of the payload (after a byte-order mark): see
    /// ``CharacterSetFault`` (#73).
    case characterSetFault(CharacterSetFault, atByte: Int)

    public var description: String {
        switch self {
        case .emptyInput:
            return "Input is empty"
        case .missingMSH:
            return "Message does not start with MSH segment"
        case .invalidMSH(let reason):
            return "Invalid MSH segment: \(reason)"
        case .unsupportedVersion(let v):
            return "Unsupported HL7 version: '\(v)'"
        case .unknownSegment(let id, let position):
            return "Unknown segment '\(id)' at position \(position) (allowUnknownSegments=false)"
        case .unsupportedCharacterEncoding(let enc):
            return "Unsupported declared character encoding: '\(enc)'"
        case .truncatedMessage(let byte):
            return "Message truncated at byte \(byte)"
        case .messageTooLarge(let limit):
            return "Message larger than the \(limit)-byte limit"
        case .lineFeedAfterSegmentTerminator(let position):
            return "Segment \(position) starts with a line feed; under the strict line-terminator policy only \\r ends a segment"
        case .characterSetFault(let fault, let byte):
            return "Character-set switching fault (\(fault)) at byte \(byte)"
        }
    }
}

/// Tunable parser behaviour.
public struct ParserOptions: Sendable {
    /// If true (default), segments not in the codegen-emitted typed-segment
    /// registry parse as `UnknownSegment` (Z-segment tolerance — see
    /// architecture invariant 5). If false, an unrecognised segment ID
    /// raises `ParseError.unknownSegment(id:position:)`.
    public var allowUnknownSegments: Bool

    /// HL7 version to use for typed segment hydration. If `nil`, taken from MSH-12.
    public var versionOverride: Version?

    /// Whitespace tolerance at segment boundaries.
    public var lineTerminator: LineTerminatorPolicy

    /// If true, a populated MSH-12 from which no known `Version` resolves
    /// raises `ParseError.unsupportedVersion(found:)`, with VID.1 as
    /// rendered (trimmed; empty when VID.1 is empty). That covers an
    /// unmodelled version ID and a VID.1 that is empty, whitespace only or
    /// subdivided (`^AUS...`, `2.4&X`). If false (default), the parser falls
    /// back to v2.5.1 and the ``Validator`` reports
    /// ``IssueCode/versionNotRecognised(wireValue:)`` (warning) naming the
    /// fallback (ADR-018). An empty MSH-12 falls back to v2.5.1 regardless of
    /// this flag: MSH-12 is required, so the Validator's required-field check
    /// reports it.
    ///
    /// `.strict` sets this to `true`; `.default` keeps it `false`. v0.2-P3.
    public var rejectUnknownVersion: Bool

    public init(
        allowUnknownSegments: Bool = true,
        versionOverride: Version? = nil,
        lineTerminator: LineTerminatorPolicy = .lenient,
        rejectUnknownVersion: Bool = false
    ) {
        self.allowUnknownSegments = allowUnknownSegments
        self.versionOverride = versionOverride
        self.lineTerminator = lineTerminator
        self.rejectUnknownVersion = rejectUnknownVersion
    }

    public static let `default` = ParserOptions()
    /// If true, a message whose bytes break HL7's character-set switching rules is refused with
    /// ``ParseError/characterSetFault(_:atByte:)``. If false (default), it is read as ``CharacterSetFault``
    /// says and ``Validator`` reports ``IssueCode/characterSetFault(_:)``. `.strict` sets it (#73).
    public var rejectCharacterSetFaults = false

    public static let strict: ParserOptions = {
        var options = ParserOptions(
            allowUnknownSegments: false,
            lineTerminator: .strict,
            rejectUnknownVersion: true
        )
        options.rejectCharacterSetFaults = true
        return options
    }()
}

/// How the parser reads the line endings between segments.
public enum LineTerminatorPolicy: Sendable, Equatable, Hashable {
    /// Only `\r` ends a segment, as HL7 v2 specifies. A segment that starts with `\n` (a
    /// `\r\n` line ending) is rejected with ``ParseError/lineFeedAfterSegmentTerminator(position:)``;
    /// an `\n` elsewhere is data. ``BatchParser`` and ``StreamingBatchParser`` read a file the
    /// same way.
    case strict
    /// `\r`, `\n` and `\r\n` each end a segment. ``Message/serialize()`` writes `\r`, and
    /// ``Message/serialize(keepingSegmentTerminators:)`` the terminator each segment had. A blank
    /// line is skipped and not written back by either; `\n\r` is a line feed and a blank line.
    case lenient
}
