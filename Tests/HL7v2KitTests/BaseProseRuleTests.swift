// BaseProseRuleTests.swift
// P09 (#69): rules the prose states on fields printed O, read from each version's print.
// Synthetic messages, no patient data.

import Testing
@testable import HL7v2Kit

@Suite("Prose rules on fields printed O (P09, #69)")
struct BaseProseRuleTests {
    static func segment(_ id: String, _ values: [Int: String]) -> String {
        id + "|" + (1...(values.keys.max() ?? 1)).map { values[$0] ?? "" }.joined(separator: "|")
    }

    /// The findings of `code` at `segmentID`-`field` once `lines` follow an MSH of `type` and `version`.
    static func findings(_ code: IssueCode, at segmentID: String, _ field: Int, in lines: [String],
                         type: String, version: String) throws -> [ValidationIssue] {
        let wire = (["MSH|^~\\&|SND|FAC|RCV|FAC|20261201120000||\(type)|P09|P|\(version)"] + lines)
            .joined(separator: "\r") + "\r"
        return Validator().validate(try Parser().parse(wire)).issues.filter {
            $0.code == code && $0.location.segmentID == segmentID && $0.location.fieldIndex == field
        }
    }

    // MARK: - CON-20 (CH09: "must be populated when CON-11 - Consent Status is B – Bypassed")

    @Test("CON-20 is required when CON-11 is B (bypassed)", arguments: ["2.5.1", "2.6", "2.7.1", "2.8.2", "2.9", "2.9.1"])
    func consentBypassReason(version: String) throws {
        func missing(_ status: String, _ reason: String) throws -> Int {
            try Self.findings(.conditionalFieldMissing, at: "CON", 20,
                              in: [Self.segment("CON", [1: "1", 11: status, 20: reason])],
                              type: "MDM^T02^MDM_T02", version: version).count
        }
        #expect(try missing("B", "") == 1)
        #expect(try missing("A", "") == 0)
        #expect(try missing("B", "E^Emergency^HL70499") == 0)
    }

    // MARK: - OMC-11 to OMC-13 (CH08 8.8.16: "valued only if OMC-9 is valued ...")

    static let omcVersions = ["2.8.2", "2.9", "2.9.1"]

    /// Findings of `code` at OMC-`field` for an OMC whose OMC-9 is `answerType` and OMC-`field` is `value`.
    static func omc(_ code: IssueCode, _ field: Int, answerType: String, value: String, version: String) throws -> Int {
        let values: [Int: String] = [1: "1", 4: "Q1^Question^L", 9: answerType, field: value]
        return try findings(code, at: "OMC", field, in: [segment("OMC", values)], type: "MFN^M15^MFN_M15", version: version).count
    }

    @Test("OMC-11 is valued only if OMC-9 is CWE or CNE", arguments: omcVersions)
    func answerChoices(version: String) throws {
        let choice = "Y^Yes^HL70136"
        for answerType in ["CWE", "CNE"] {
            #expect(try Self.omc(.conditionalFieldProhibited, 11, answerType: answerType, value: choice, version: version) == 0)
        }
        for answerType in ["NM", "ST", ""] {
            #expect(try Self.omc(.conditionalFieldProhibited, 11, answerType: answerType, value: choice, version: version) == 1,
                    "OMC-9 '\(answerType)'")
        }
        #expect(try Self.omc(.conditionalFieldProhibited, 11, answerType: "NM", value: "", version: version) == 0)
    }

    @Test("OMC-12 is required for NM, SN, TX and FT, allowed for ST, and valued only for those five", arguments: omcVersions)
    func characterLimit(version: String) throws {
        for answerType in ["NM", "SN", "TX", "FT"] {
            #expect(try Self.omc(.conditionalFieldMissing, 12, answerType: answerType, value: "", version: version) == 1,
                    "OMC-9 '\(answerType)'")
            #expect(try Self.omc(.conditionalFieldProhibited, 12, answerType: answerType, value: "80", version: version) == 0)
        }
        #expect(try Self.omc(.conditionalFieldMissing, 12, answerType: "ST", value: "", version: version) == 0)
        #expect(try Self.omc(.conditionalFieldProhibited, 12, answerType: "ST", value: "80", version: version) == 0)
        for answerType in ["CWE", ""] {
            #expect(try Self.omc(.conditionalFieldMissing, 12, answerType: answerType, value: "", version: version) == 0)
            #expect(try Self.omc(.conditionalFieldProhibited, 12, answerType: answerType, value: "80", version: version) == 1,
                    "OMC-9 '\(answerType)'")
        }
    }

    @Test("OMC-13 is valued only if OMC-9 is NM or SN", arguments: omcVersions)
    func numberOfDecimals(version: String) throws {
        for answerType in ["NM", "SN"] {
            #expect(try Self.omc(.conditionalFieldProhibited, 13, answerType: answerType, value: "2", version: version) == 0)
        }
        for answerType in ["TX", ""] {
            #expect(try Self.omc(.conditionalFieldProhibited, 13, answerType: answerType, value: "2", version: version) == 1,
                    "OMC-9 '\(answerType)'")
        }
        #expect(try Self.omc(.conditionalFieldProhibited, 13, answerType: "TX", value: "", version: version) == 0)
    }
}
