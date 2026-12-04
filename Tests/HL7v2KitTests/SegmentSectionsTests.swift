// SegmentSectionsTests.swift
// #87, P17-2: where each version prints a segment's attribute table (the section heading's number and the
// page label of the table's caption), extracted from the prints into Resources/sections and generated.

import Foundation
import Testing
@testable import HL7v2Kit

@Suite("Where each version prints a segment's attribute table (#87)")
struct SegmentSectionsTests {
    static let modelled: [Version] = [.v2_3, .v2_3_1, .v2_4, .v2_5_1, .v2_6, .v2_7_1, .v2_8_2, .v2_9, .v2_9_1]
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/sections")

    @Test("Every segment of every modelled version has a section and a page", arguments: modelled)
    func everySegment(_ version: Version) {
        let table = SegmentGrammarTable.table(for: version)
        #expect(!table.isEmpty)
        for segmentID in table.keys.sorted() {
            let printed = SegmentSections.printed(segmentID, in: version)
            #expect(printed?.section.isEmpty == false && printed?.page.isEmpty == false, "\(version.rawValue) \(segmentID)")
        }
    }

    // The values the prints give, read from the PDFs (P17-0 ledger).
    @Test("Spot values against the prints", arguments: [
        (Version.v2_3_1, "NCK", "C.2.1", "C-2"),
        (.v2_4, "MSH", "2.16.9", "2-113"), (.v2_4, "PID", "3.4.2", "3-63"),
        (.v2_4, "OBR", "4.5.3", "4-44"), (.v2_4, "OBX", "7.4.2", "7-38"), (.v2_4, "QPD", "5.5.4", "5-48"),
        (.v2_5_1, "MSH", "2.15.9", "2-74"), (.v2_5_1, "PID", "3.4.2", "3-72"),
        (.v2_5_1, "OBR", "4.5.3", "4-52"), (.v2_5_1, "OBX", "7.4.2", "7-42"), (.v2_5_1, "ADD", "2.15.1", "2-62"),
        (.v2_7_1, "MSH", "2.14.9", "57"), (.v2_7_1, "RXA", "4A.4.7", "88"),
        (.v2_8_2, "TQ2", "4.5.5", "88"),
        (.v2_9, "ARV", "3.4.14", "199"),
        (.v2_9_1, "MSH", "2.13.9", "68"),
    ])
    func spot(_ version: Version, _ segmentID: String, _ section: String, _ page: String) {
        let printed = SegmentSections.printed(segmentID, in: version)
        #expect(printed?.section == section && printed?.page == page, "\(version.rawValue) \(segmentID) \(String(describing: printed))")
    }

    @Test("A 2.7 or 2.8 message reads the version it is validated against; an unknown segment has none")
    func aliasesAndUnknown() {
        #expect(SegmentSections.printed("MSH", in: .v2_7)?.section == SegmentSections.printed("MSH", in: .v2_7_1)?.section)
        #expect(SegmentSections.printed("MSH", in: .v2_8)?.page == SegmentSections.printed("MSH", in: .v2_8_2)?.page)
        #expect(SegmentSections.printed("ZZZ", in: .v2_5_1) == nil)
    }

    private struct Resource: Decodable {
        struct Entry: Decodable { let section: String; let page: String }
        let version: String
        let segments: [String: Entry]
    }

    @Test("The generated lookup is the resource, segment for segment", arguments: modelled)
    func matchesResource(_ version: Version) throws {
        let url = Self.root.appendingPathComponent("v\(version.rawValue).json")
        let resource = try JSONDecoder().decode(Resource.self, from: Data(contentsOf: url))
        #expect(resource.version == version.rawValue)
        #expect(Set(resource.segments.keys) == Set(SegmentGrammarTable.table(for: version).keys))
        for (segmentID, entry) in resource.segments {
            let printed = SegmentSections.printed(segmentID, in: version)
            #expect(printed?.section == entry.section && printed?.page == entry.page, "\(version.rawValue) \(segmentID)")
        }
    }

    @Test("Every override names a version and segment that exist, and gives its reason")
    func overrides() throws {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("overrides.json"))
        let overrides = try JSONDecoder().decode([String: [String: [String: String]]].self, from: data)
        for (version, segments) in overrides {
            let known = try #require(Version(rawValue: String(version.dropFirst())))
            for (segmentID, fix) in segments {
                #expect(SegmentGrammarTable.grammar(segmentID, version: known) != nil, "\(version) \(segmentID)")
                #expect((fix["reason"] ?? "").count >= 40, "\(version) \(segmentID)")
            }
        }
    }
}
