// PORTABLE KERNEL — keep this file Foundation-free and byte/character-level.
// A future Rust/Go port translates this file directly. No NSRegularExpression,
// NSString, DateFormatter, CharacterSet, locale-aware ops, protocols, or
// generics in the parse path. `Data` only at the edges (to/from [UInt8]).
// See docs/design/architecture-decisions.md#adr-006-portable-core-boundary

// Path.swift
// Parses HL7 v2 path strings into a structural representation.
//
// Grammar (P00 S2-1 adds the bracketed repetition and the wildcard; P01 R12 the segment alone):
//
//   path        := segment-ref ( "-" field-spec )?
//   segment-ref := SEGMENT-ID ( "[" index "]" )?
//   field-spec  := INT ( "[" index "]" | "~" INT )? ( "." INT ( "." INT )? )?
//   index       := INT (1 or more) | "*"
//   SEGMENT-ID  := 2 to 4 letters/digits (uppercase by convention)
//
// "~" INT is the native repetition; "[" index "]" after the field is the alternative
// syntax. A path uses one or the other. "*" means every occurrence or every repetition.
//
// Examples:
//   "PID-5"            → segment=PID, field=5
//   "PID-5.1"          → segment=PID, field=5, component=1
//   "PID-5.1.2"        → segment=PID, field=5, component=1, subcomponent=2
//   "PID-3~2"          → segment=PID, field=3, repetition=2
//   "PID-3~2.4"        → segment=PID, field=3, repetition=2, component=4
//   "PID-3[2].1"       → segment=PID, field=3, repetition=2, component=1
//   "OBX[*]-5[*]"      → every OBX, field 5, every repetition
//   "OBX[2]-5"         → segment=OBX (2nd), field=5
//   "ZAU-3"            → segment=ZAU, field=3
//   "OBX[3]"           → segment=OBX (3rd), no field (field=0)

import Foundation

/// A parsed, structurally validated HL7 v2 path.
///
/// A path names a segment, a field and, optionally, a repetition, a component and a
/// subcomponent, all 1-based. A path may also name a segment alone (`PID`, `OBX[3]`): see
/// ``isSegmentOnly`` and ``Message/segment(at:)``. Two spellings parse to the same value: the native one
/// (`PID-3~2.1`, `OBX[2]-5`) and the alternative path syntax, which puts the repetition in
/// brackets after the field (`PID-3[2].1`). A path spells its repetition one way or the
/// other; `PID-3[2]~1` is malformed. `[*]` names every segment occurrence (`OBX[*]-5`) or,
/// in the alternative syntax only, every repetition (`PID-3[*].1`); read such a path with
/// ``Message/values(at:)``.
///
/// The segment ID is read for its shape alone: two to four letters or digits, of any case.
/// It is not checked against the segments the package knows or against a message, so `ZAU-3`
/// parses, and so do `pid-5`, `PI` and, as a segment alone, a plain word such as `Help`. This
/// is deliberate: a path must name local segments and whatever a lenient parse kept. A caller
/// that takes a path beside free text tests the shape it wants, or asks
/// ``Message/segment(at:)`` whether the message holds the segment.
///
/// ```
/// path        := segment-ref ( "-" field-spec )?
/// segment-ref := SEGMENT-ID ( "[" index "]" )?
/// field-spec  := INT ( "[" index "]" | "~" INT )? ( "." INT ( "." INT )? )?
/// index       := INT (1 or more) | "*"
/// SEGMENT-ID  := 2 to 4 letters or digits
/// ```
public struct Path: Sendable, Equatable, Hashable {
    /// The segment identifier (e.g. "PID"): 2 to 4 letters or digits, three by HL7 convention.
    public let segmentID: String

    /// 1-based index when multiple segments of the same type exist. `nil` means "the first
    /// occurrence", unless ``segmentWildcard`` is true, when the path names every occurrence.
    public let segmentIndex: Int?

    /// 1-based field index, or 0 for a path that names a segment alone (``isSegmentOnly``).
    public let field: Int

    /// 1-based repetition. `nil` means "the first repetition", unless ``repetitionWildcard`` is
    /// true, when the path names every repetition.
    public let repetition: Int?

    /// 1-based component. `nil` means "the whole field/repetition".
    public let component: Int?

    /// 1-based subcomponent. `nil` means "the whole component".
    public let subcomponent: Int?

    /// True when the path names every occurrence of the segment (`OBX[*]-5`). Read such a
    /// path with ``Message/values(at:)``; the path subscript returns `nil` for it.
    public let segmentWildcard: Bool

    /// True when the path names every repetition of the field (`PID-3[*].1`), written in
    /// the alternative syntax only. Read it with ``Message/values(at:)``.
    public let repetitionWildcard: Bool

    public init(
        segmentID: String,
        segmentIndex: Int? = nil,
        field: Int,
        repetition: Int? = nil,
        component: Int? = nil,
        subcomponent: Int? = nil
    ) {
        self.init(segmentID: segmentID, segmentIndex: segmentIndex, segmentWildcard: false,
                  field: field, repetition: repetition, repetitionWildcard: false,
                  component: component, subcomponent: subcomponent)
    }

    /// A path that names a segment alone: `PID`, or `OBX[3]` with an occurrence.
    public init(segmentID: String, segmentIndex: Int? = nil) {
        self.init(segmentID: segmentID, segmentIndex: segmentIndex, field: 0)
    }

    /// This path naming every segment occurrence (`segment`), every repetition (`repetition`),
    /// or both, as ``init(_:)`` reads `[*]` (#72): `PID[2]-3[1].1` with both is `PID[*]-3[*].1`,
    /// for ``Message/values(at:)``. A segment wildcard replaces the occurrence and a repetition
    /// wildcard the repetition; `false` keeps the path's own, a wildcard included. Throws
    /// ``PathError/invalidIndex(_:)`` where the string parser would refuse the result's parts:
    /// an index below 1, a negative field, a segment alone (field 0) with a repetition, a
    /// repetition wildcard, a component or a subcomponent, or a subcomponent without a component.
    /// The segment ID is kept as the path holds it and not checked: a lenient parse can keep an
    /// ID the string form refuses, and a path from ``Message/populatedPaths()`` carries it.
    public func withWildcards(segment: Bool = false, repetition: Bool = false) throws(PathError) -> Path {
        let result = Path(segmentID: segmentID,
                    segmentIndex: segment ? nil : segmentIndex,
                    segmentWildcard: segment || segmentWildcard,
                    field: field,
                    repetition: repetition ? nil : self.repetition,
                    repetitionWildcard: repetition || repetitionWildcard,
                    component: component,
                    subcomponent: subcomponent)
        let indices = [result.segmentIndex, result.repetition, result.component, result.subcomponent].compactMap { $0 }
        let segmentAlone = result.repetition == nil && !result.repetitionWildcard && result.component == nil
            && result.subcomponent == nil
        guard result.field >= 0, indices.allSatisfy({ $0 >= 1 }), result.subcomponent == nil || result.component != nil,
              !result.isSegmentOnly || segmentAlone else {
            throw PathError.invalidIndex(result.description)
        }
        return result
    }

    /// True when the path names a segment and no field (`PID`, `OBX[3]`). Such a path holds no
    /// value: the path subscript gives nil for it and an edit throws. Resolve it with
    /// ``Message/segment(at:)``.
    public var isSegmentOnly: Bool { field == 0 }

    private init(
        segmentID: String,
        segmentIndex: Int?,
        segmentWildcard: Bool,
        field: Int,
        repetition: Int?,
        repetitionWildcard: Bool,
        component: Int?,
        subcomponent: Int?
    ) {
        self.segmentID = segmentID
        self.segmentIndex = segmentIndex
        self.segmentWildcard = segmentWildcard
        self.field = field
        self.repetition = repetition
        self.repetitionWildcard = repetitionWildcard
        self.component = component
        self.subcomponent = subcomponent
    }

    /// Parses a path string in either spelling (see ``Path``). Throws ``PathError`` on malformed input.
    public init(_ string: String) throws(PathError) {
        let parsed = try Path.parse(string)
        self = parsed
    }

    // MARK: - Parser

    private static func parse(_ input: String) throws(PathError) -> Path {
        guard !input.isEmpty else {
            throw PathError.malformed(input: input, position: 0)
        }

        var scanner = Scanner(input: input)

        // Segment ID: 2 to 4 letters or digits.
        guard let segID = scanner.takeWhile({ $0.isLetter || $0.isNumber }),
              segID.count >= 2, segID.count <= 4
        else {
            throw PathError.invalidSegmentID(String(input.prefix(4)))
        }

        // Optional [N] or [*] segment occurrence (the same in both syntaxes).
        var segIndex: Int? = nil
        var segWildcard = false
        if scanner.peek() == "[" {
            scanner.advance()
            segIndex = try bracketIndex(&scanner, input: input)
            segWildcard = segIndex == nil
        }

        // A segment alone: no field (R12).
        if scanner.isAtEnd {
            return Path(segmentID: segID, segmentIndex: segIndex, segmentWildcard: segWildcard, field: 0,
                        repetition: nil, repetitionWildcard: false, component: nil, subcomponent: nil)
        }

        // "-" separator.
        guard scanner.peek() == "-" else {
            throw PathError.malformed(input: input, position: scanner.position)
        }
        scanner.advance()

        // Field number.
        guard let fieldStr = scanner.takeWhile({ $0.isNumber }),
              let field = Int(fieldStr), field >= 1
        else {
            throw PathError.invalidIndex(input)
        }

        // Optional repetition: "[N]" or "[*]" (the alternative syntax) or "~N" (native).
        var repetition: Int? = nil
        var repWildcard = false
        if scanner.peek() == "[" {
            scanner.advance()
            repetition = try bracketIndex(&scanner, input: input)
            repWildcard = repetition == nil
        } else if scanner.peek() == "~" {
            scanner.advance()
            guard let repStr = scanner.takeWhile({ $0.isNumber }),
                  let r = Int(repStr), r >= 1
            else {
                throw PathError.malformed(input: input, position: scanner.position)
            }
            repetition = r
        }

        // Optional .component.
        var component: Int? = nil
        if scanner.peek() == "." {
            scanner.advance()
            guard let compStr = scanner.takeWhile({ $0.isNumber }),
                  let c = Int(compStr), c >= 1
            else {
                throw PathError.malformed(input: input, position: scanner.position)
            }
            component = c
        }

        // Optional .subcomponent.
        var subcomponent: Int? = nil
        if scanner.peek() == "." {
            scanner.advance()
            guard let subStr = scanner.takeWhile({ $0.isNumber }),
                  let s = Int(subStr), s >= 1
            else {
                throw PathError.malformed(input: input, position: scanner.position)
            }
            subcomponent = s
        }

        guard scanner.isAtEnd else {
            throw PathError.malformed(input: input, position: scanner.position)
        }

        return Path(
            segmentID: segID,
            segmentIndex: segIndex,
            segmentWildcard: segWildcard,
            field: field,
            repetition: repetition,
            repetitionWildcard: repWildcard,
            component: component,
            subcomponent: subcomponent
        )
    }

    /// Reads `N]` or `*]` after a consumed `[`. Returns the index, or `nil` for `*`.
    private static func bracketIndex(_ scanner: inout Scanner, input: String) throws(PathError) -> Int? {
        var index: Int? = nil
        if scanner.peek() == "*" {
            scanner.advance()
        } else {
            guard let digits = scanner.takeWhile({ $0.isNumber }), let n = Int(digits), n >= 1 else {
                throw PathError.malformed(input: input, position: scanner.position)
            }
            index = n
        }
        guard scanner.peek() == "]" else {
            throw PathError.malformed(input: input, position: scanner.position)
        }
        scanner.advance()
        return index
    }
}

// MARK: - PathError

/// Errors thrown while parsing an HL7 path expression.
///
/// - Note: **Open** enum per ADR-014 — may gain cases in a minor release;
///   switch with `@unknown default`.
public enum PathError: Error, Equatable, Sendable, CustomStringConvertible {
    case malformed(input: String, position: Int)
    case invalidSegmentID(String)
    case invalidIndex(String)

    public var description: String {
        switch self {
        case .malformed(let input, let pos):
            return "Malformed path '\(input)' at position \(pos)"
        case .invalidSegmentID(let id):
            return "Invalid segment ID '\(id)'"
        case .invalidIndex(let s):
            return "Invalid index in path '\(s)'"
        }
    }
}

// MARK: - Internal scanner

private struct Scanner {
    let chars: [Character]
    var position: Int = 0

    init(input: String) {
        self.chars = Array(input)
    }

    var isAtEnd: Bool { position >= chars.count }

    func peek() -> Character? {
        guard position < chars.count else { return nil }
        return chars[position]
    }

    mutating func advance() {
        position += 1
    }

    mutating func takeWhile(_ predicate: (Character) -> Bool) -> String? {
        let start = position
        while position < chars.count, predicate(chars[position]) {
            position += 1
        }
        guard position > start else { return nil }
        return String(chars[start..<position])
    }
}
