// ConformancePoint.swift
// #88: a localisation's conformance points as data: which the package enforces, partly enforces, leaves to the base
// model, registers as a limitation, or does not check, so a caller reads coverage from the API.

import Foundation

/// One conformance point of a localisation: its identifier, where it is printed, whom and which messages it applies
/// to, and what the package does with it (#88).
///
/// The Australian localisation's points are the rows of ADRM 2021.1 Appendix 5 (pp 416 to 474), headings left out.
/// A point carries none of the ADRM's wording: ``note`` is the package's own. An AU finding's
/// ``IssueCitation/rules`` name the points it enforces by ``id``; a rule that names a heading (`HL7au:00044.2`)
/// stands for the points numbered under it (`HL7au:00044.2.1` and so on).
///
/// ``id`` does not always name one point: Appendix 5 prints two rows under `HL7au:00044.3.4` and under
/// `HL7au:00104.1.1`, on different pages.
public struct ConformancePoint: Sendable, Equatable, Hashable {
    /// Whom a point binds. An open enum: switch over it with `@unknown default`.
    public enum Applicability: String, Sendable, Equatable, Hashable, CaseIterable {
        case senders
        case receivers
        case sendersAndReceivers
        /// Senders of pathology messages only.
        case pathologySenders
    }

    /// A class of message a point applies to, as Appendix 5's scope column names them (ADRM 2021.1 p 416). An open
    /// enum: switch over it with `@unknown default`.
    public enum MessageType: String, Sendable, Equatable, Hashable, CaseIterable {
        case orders
        case results
        case referrals
        /// Referrals at level 2 only, printed `Referrals(L2)`.
        case referralsLevel2
        case acknowledgements
        case referralResponses
    }

    /// What the package does with a point. An open enum: switch over it with `@unknown default`.
    public enum Status: String, Sendable, Equatable, Hashable, CaseIterable {
        /// The localisation's rules enforce it.
        case enforced
        /// Enforced in part; ``ConformancePoint/note`` says what is not.
        case partlyEnforced
        /// The base model already enforces it, so the localisation adds no rule.
        case enforcedByBase
        /// A known limitation: not enforced, and recorded as such.
        case registered
        /// Removed by a later revision of the localisation.
        case withdrawn
        /// Receiver behaviour, which a message does not show.
        case receiverBehaviour
        /// Outside what a message validator can decide (transport, payload content, other messages).
        case outOfScope
    }

    /// The identifier as printed, without its revision mark: `HL7au:000041`.
    public let id: String
    /// The revision printed after the identifier (`2` for `(r2)`), or `nil`.
    public let revision: Int?
    /// The printed page label of the row.
    public let page: String
    /// Whom the point binds, or `nil` where the row prints none.
    public let appliesTo: Applicability?
    /// The classes of message the point applies to, in the order of ``MessageType``'s cases.
    public let messageTypes: [MessageType]
    /// What the package does with the point.
    public let status: Status
    /// The package's own note: what a partly enforced point leaves out, how an enforced one is scoped, why a point
    /// is out of scope. `nil` where the status says it all.
    public let note: String?

    /// A point from its parts. The package's own points come from ``HL7Locale/conformancePoints``; this is for a
    /// caller's tests and previews.
    public init(id: String, revision: Int? = nil, page: String, appliesTo: Applicability? = nil,
                messageTypes: [MessageType] = [], status: Status, note: String? = nil) {
        self.id = id
        self.revision = revision
        self.page = page
        self.appliesTo = appliesTo
        self.messageTypes = messageTypes
        self.status = status
        self.note = note
    }
}

extension HL7Locale {
    /// The conformance points of this localisation, in the order it prints them; empty for ``international``,
    /// which has none (#88).
    public var conformancePoints: [ConformancePoint] {
        switch self {
        case .international: return []
        case .auLocalisation: return ConformancePoint.au_adrm_2021
        }
    }
}
