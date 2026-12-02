// NullInConditionsTests.swift
// #76 (P13-2): the HL7 null `""` is present for a condition on every version (owner, 3 Dec): CH02B's presence rule,
// "A required element can have a null value, since this still clearly means there is a data value encoded for the
// element" (v2.7.1 2.B.7.1, v2.8.2 2.B.7.1, v2.9 2B.8.1), and "HL7 data fields may take on the null value" (v2.3 to
// v2.5.1). Synthetic messages, no patient data.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("The HL7 null in conditions (#76)")
struct NullInConditionsTests {
    // AIS-6 is required if AIS-5 is valued (`AIS-5 populated`), and AIS-4 if it is not (`AIS-5 empty`), on each of
    // these versions.
    static func conditionalMissing(version: String, ais5: String, field: Int = 6) throws -> [ValidationIssue] {
        let wire = "MSH|^~\\&|A|B|C|D|20260101||SIU^S12|1|P|\(version)\rAIS|1||X^Y^L||\(ais5)\r"
        return Validator().validate(try Parser().parse(wire)).issues.filter {
            $0.code == .conditionalFieldMissing && $0.location.segmentID == "AIS" && $0.location.fieldIndex == field
        }
    }

    @Test("`\"\"` makes a `populated` condition true, so the dependent field is required", arguments: ["2.5.1", "2.6", "2.9"])
    func nullIsPopulated(version: String) throws {
        #expect(try Self.conditionalMissing(version: version, ais5: "\"\"").count == 1, "\(version)")
        #expect(try Self.conditionalMissing(version: version, ais5: "15").count == 1, "\(version)")
        #expect(try Self.conditionalMissing(version: version, ais5: "").isEmpty, "\(version)")
    }

    @Test("`\"\"` makes an `empty` condition false, so the dependent field is not required", arguments: ["2.5.1", "2.6", "2.9"])
    func nullIsNotEmpty(version: String) throws {
        #expect(try Self.conditionalMissing(version: version, ais5: "\"\"", field: 4).isEmpty, "\(version)")
        #expect(try Self.conditionalMissing(version: version, ais5: "15", field: 4).isEmpty, "\(version)")
        #expect(try Self.conditionalMissing(version: version, ais5: "", field: 4).count == 1, "\(version)")
    }
}
