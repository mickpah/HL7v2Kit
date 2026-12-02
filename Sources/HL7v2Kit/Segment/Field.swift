// PORTABLE KERNEL — keep this file Foundation-free and byte/character-level.
// A future Rust/Go port translates this file directly. No NSRegularExpression,
// NSString, DateFormatter, CharacterSet, locale-aware ops, protocols, or
// generics in the parse path. `Data` only at the edges (to/from [UInt8]).
// See docs/design/architecture-decisions.md#adr-006-portable-core-boundary

// Field.swift
// The lossless AST node hierarchy for HL7 v2 field content.
//
// Every layer of nesting that exists on the wire is represented as a distinct
// node, even if most fields only use one layer. This is what makes round-trip
// byte-identity possible.
//
//   Field        — one or more Repetitions, separated by ~
//     Repetition — one or more Components, separated by ^
//       Component — one or more Subcomponents, separated by &
//         Subcomponent — the leaf scalar value (escape sequences decoded)

import Foundation

/// A single HL7 v2 field. May contain one or more repetitions.
public struct Field: Sendable, Equatable, Hashable {
    public let repetitions: [Repetition]

    public init(repetitions: [Repetition]) {
        self.repetitions = repetitions
    }

    /// Convenience: the first repetition (most fields are single-valued).
    public var first: Repetition? { repetitions.first }

    /// Convenience: the first repetition's scalar value (see ``Repetition/stringValue``), or `nil`
    /// for a structured value — use the typed accessors there.
    public var stringValue: String? { first?.stringValue }
}

/// One repetition of a field. Contains one or more components.
public struct Repetition: Sendable, Equatable, Hashable {
    public let components: [Component]

    public init(components: [Component]) {
        self.components = components
    }

    /// Convenience: the value when this repetition is a scalar, its first component's, or `nil`
    /// when another component holds a value. Empty components after the first are no value:
    /// `F^` reads as `F`, as HL7 v2 reads them ("components that are not present at the end of a
    /// field need not be represented by component separators", v2.3 CH02 2.10; from v2.5.1, 2.6.1
    /// and 2.6.2), while `^F` stays structured and the HL7 null `""` is a value (#71).
    public var stringValue: String? {
        guard let first = components.first, !components.dropFirst().contains(where: { !$0.isEmpty }) else { return nil }
        return first.stringValue
    }
}

/// One component. Contains one or more subcomponents.
public struct Component: Sendable, Equatable, Hashable {
    public let subcomponents: [Subcomponent]

    public init(subcomponents: [Subcomponent]) {
        self.subcomponents = subcomponents
    }

    /// Convenience: the value when this component is a scalar, its first subcomponent's, or `nil`
    /// when another subcomponent holds a value. Empty subcomponents after the first are no value:
    /// `F&` reads as `F` (#71).
    public var stringValue: String? {
        guard let first = subcomponents.first, !subcomponents.dropFirst().contains(where: { !$0.value.isEmpty }) else { return nil }
        return first.value
    }

    // Whether every subcomponent is empty: written as nothing, not the HL7 null `""`.
    var isEmpty: Bool { subcomponents.allSatisfy { $0.value.isEmpty } }
}

/// A leaf scalar value. The string is stored decoded — any escape sequences
/// (`\F\`, `\S\`, etc.) in the original wire bytes have been resolved. A parsed
/// value is written back as it was read; a value built in code is encoded
/// (see <doc:EscapeSequences>).
///
/// Equality and hashing compare the decoded ``value`` only, so two values that decode alike
/// are equal even when they were written differently (`\X41\` and `A`). Equal messages can
/// therefore serialise differently and draw different length and AU escape findings; set a
/// value again to have it written canonically.
public struct Subcomponent: Sendable, Equatable, Hashable {
    public let value: String

    /// The wire text a parsed value was read from and the escape character it was read
    /// under, kept only when the text holds that escape character, so the serialiser and
    /// the escape and length checks see escapes as they were sent (#13). Not part of
    /// equality: values that decode alike are equal.
    let wire: WireText?

    public init(_ value: String) {
        self.value = value
        self.wire = nil
    }

    init(_ value: String, wire: WireText?) {
        self.value = value
        self.wire = wire
    }

    // `wire` takes no part (see its doc).
    public static func == (lhs: Subcomponent, rhs: Subcomponent) -> Bool {
        lhs.value == rhs.value
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(value)
    }
}

/// The text a parsed subcomponent was read from, with the escape character it was read
/// under (#13). The text is trusted only under that same escape character.
struct WireText: Sendable {
    let text: String
    let escape: Character
}

// MARK: - Convenience constructors

extension Field {
    /// Build a single-value field from a plain string.
    public static func scalar(_ value: String) -> Field {
        Field(repetitions: [.scalar(value)])
    }

    /// Build a field from an array of component strings (single repetition).
    /// Example: `Field.components(["Smith", "John", "A"])` for an XPN.
    public static func components(_ values: [String]) -> Field {
        Field(repetitions: [.components(values)])
    }
}

extension Repetition {
    public static func scalar(_ value: String) -> Repetition {
        Repetition(components: [.scalar(value)])
    }

    public static func components(_ values: [String]) -> Repetition {
        Repetition(components: values.map { .scalar($0) })
    }
}

extension Component {
    public static func scalar(_ value: String) -> Component {
        Component(subcomponents: [Subcomponent(value)])
    }
}
