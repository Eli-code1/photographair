import XCTest
import simd
@testable import IndoorAirMapperCore

final class SamplerPlacementTextTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    private let roomID = UUID(uuidString: "0B7E57A1-0000-4000-8000-000000000002") ?? UUID()
    private let forbidden = ["%", "m/s", "CFM", "ACH", "\u{2014}"]

    private func advise(_ geometry: RoomGeometry?, hvac: [HVACAnnotation] = [], kind: String? = "AerosolSense") -> SamplerPlacementAdvice {
        SamplerPlacementAdvisor.advise(
            roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID, hvac: hvac),
            airflow: nil, samplerKind: kind, now: date
        )
    }

    private func demoAdvice() -> (SamplerPlacementAdvice, RoomGeometry) {
        let bundle = DemoClassroom.make(now: date)
        let advice = SamplerPlacementAdvisor.advise(
            roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations,
            airflow: nil, samplerKind: "AerosolSense", now: date
        )
        return (advice, bundle.geometry)
    }

    private func assertClean(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(text.isEmpty, file: file, line: line)
        for token in forbidden {
            XCTAssertFalse(text.contains(token), "\"\(token)\" in: \(text)", file: file, line: line)
        }
    }

    func testDisclaimerIsExact() {
        XCTAssertEqual(
            SamplerPlacementText.disclaimer,
            "Suggested placements are estimates based on the scanned room and the vents you marked. They are not a sampling protocol. Check them against your lab's guidelines."
        )
    }

    func testExplanationPromptHeadlineAndDetailsAreCleanAndDeterministic() {
        let (advice, geometry) = demoAdvice()
        let (again, _) = demoAdvice()
        XCTAssertFalse(advice.suggestions.isEmpty)
        for (suggestion, repeated) in zip(advice.suggestions, again.suggestions) {
            let explanation = SamplerPlacementText.explanation(for: suggestion)
            let prompt = SamplerPlacementText.promptDescription(for: suggestion, advice: advice, geometry: geometry)
            assertClean(explanation)
            assertClean(prompt)
            assertClean(suggestion.headline)
            suggestion.details.forEach { assertClean($0) }
            XCTAssertEqual(explanation, SamplerPlacementText.explanation(for: repeated))
            XCTAssertEqual(prompt, SamplerPlacementText.promptDescription(for: repeated, advice: again, geometry: geometry))
            XCTAssertFalse(prompt.contains(suggestion.id.uuidString))
            XCTAssertFalse(prompt.contains("AE-104"))
        }
        assertClean(advice.summary)
        advice.notes.forEach { assertClean($0) }
    }

    func testPromptDescriptionLeavesOutUserNotes() throws {
        let bundle = DemoClassroom.make(now: date)
        var annotations = bundle.annotations
        annotations.samplers[0].notes = "secret note text"
        annotations.hvac[0].notes = "another secret"
        let advice = SamplerPlacementAdvisor.advise(
            roomID: bundle.room.id, geometry: bundle.geometry, annotations: annotations, airflow: nil, samplerKind: "AerosolSense", now: date
        )
        let suggestion = try XCTUnwrap(advice.suggestions.first)
        let prompt = SamplerPlacementText.promptDescription(for: suggestion, advice: advice, geometry: bundle.geometry)
        XCTAssertFalse(prompt.contains("secret"))
    }

    func testHeadlinesAreShortSingleSentences() throws {
        let rooms: [RoomGeometry] = [
            DemoClassroom.make(now: date).geometry,
            try AirflowTestRooms.standardRoom(),
            try AirflowTestRooms.standardRoom(objects: [try AirflowTestRooms.object("storage", center: SIMD3(1, 0.45, 1), size: SIMD3(1, 0.9, 0.5))]),
        ]
        for geometry in rooms {
            for suggestion in advise(geometry).suggestions {
                XCTAssertLessThanOrEqual(suggestion.headline.count, 90, suggestion.headline)
                XCTAssertTrue(suggestion.headline.hasSuffix("."))
                XCTAssertEqual(suggestion.headline.filter { $0 == "." }.count, 1, suggestion.headline)
                assertClean(suggestion.headline)
            }
        }
    }

    func testRankLabels() {
        XCTAssertEqual(SamplerPlacementText.rankLabel(forIndex: 0), "Best spot")
        XCTAssertEqual(SamplerPlacementText.rankLabel(forIndex: 1), "Also good")
        XCTAssertEqual(SamplerPlacementText.rankLabel(forIndex: 2), "Also good")
    }

    func testSummaryCoversEachHonestCase() throws {
        XCTAssertEqual(advise(nil).summary, "Scan the room first to get suggested placements.")

        let noVents = advise(try AirflowTestRooms.standardRoom(objects: [try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.6, 0.75, 0.8))]))
        XCTAssertTrue(noVents.summary.contains("Mark the room's vents for better suggestions."), noVents.summary)

        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .downward)
        let tableUnderSupply = advise(
            try AirflowTestRooms.standardRoom(objects: [try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.6, 0.75, 0.8))]),
            hvac: [supply]
        )
        XCTAssertTrue(tableUnderSupply.suggestions.allSatisfy(\.requiresStand))
        XCTAssertTrue(tableUnderSupply.summary.hasPrefix("No good spot was found on the furniture. A stand in the open area is suggested."), tableUnderSupply.summary)

        let emptyRoom = advise(try AirflowTestRooms.standardRoom(), hvac: [supply])
        XCTAssertTrue(emptyRoom.summary.hasPrefix("No usable furniture was scanned, so a stand in the open area is suggested."), emptyRoom.summary)

        let tinyRoom = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 0.8, length: 0.8, height: 2.5), capturedAt: date)
        let nothing = advise(tinyRoom, hvac: [supply])
        XCTAssertTrue(nothing.suggestions.isEmpty)
        XCTAssertTrue(nothing.summary.hasPrefix("No spot in this room passed every check"), nothing.summary)
        XCTAssertTrue(nothing.notes.contains { $0.contains("too close to a wall") }, "\(nothing.notes)")

        let supplyAndReturn = [supply, try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.9, 2.4, 2), surfaceNormal: SIMD3(-1, 0, 0))]
        let normal = advise(try AirflowTestRooms.standardRoom(), hvac: supplyAndReturn)
        XCTAssertFalse(normal.suggestions.isEmpty)
        assertCleanSummary(normal.summary)
    }

    private func assertCleanSummary(_ summary: String) {
        assertClean(summary)
        XCTAssertFalse(summary.contains("Mark the room's vents"))
    }
}
