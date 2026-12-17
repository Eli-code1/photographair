import XCTest
@testable import IndoorAirMapperCore

/// The suggestion texts name vents as the rest of the app does ("Supply 1"), never by an internal
/// code such as "V1", and furniture by what it is, never "F1".
final class PlacementGuidanceNamesTests: XCTestCase {
    private let date = PlacementTestRooms.date

    private func allTexts(_ result: PlacementGuidanceResult) -> [String] {
        result.notKnown + [result.summary] + result.suggestions.flatMap { [$0.sentence, $0.surface] + $0.whyHere.map(\.sentence) + $0.whyHereLead }
    }

    func testTheDemoRoomTextsUseTheAppsVentNames() {
        let bundle = DemoClassroom.make(now: date)
        let result = PlacementGuidanceAdvisor.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations, samplerKind: "AerosolSense", now: date)
        let texts = allTexts(result)
        XCTAssertTrue(texts.contains { $0.contains("Supply 1") || $0.contains("Supply 2") }, texts.joined(separator: "\n"))
        for text in texts {
            XCTAssertNil(text.range(of: #"\b[VF]\d+\b"#, options: .regularExpression), text)
        }
    }

    func testANotKnownNoteNamesTheVentAsTheAppDoes() throws {
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 2.9, -2))
        let roomID = PlacementTestRooms.roomID
        let result = PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: try AirflowTestRooms.standardRoom(), annotations: RoomAnnotations(roomID: roomID, samplers: [], hvac: [supply]),
            samplerKind: "Apollo", now: date
        )
        XCTAssertTrue(result.notKnown.contains("Which way Supply 1 blows isn't set, so the suggestion takes it as blowing straight out of its face."), result.notKnown.joined(separator: "\n"))
    }
}
