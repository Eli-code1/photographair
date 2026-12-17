import XCTest
@testable import IndoorAirMapperCore

/// Design batch C, point 2: Suggest a Spot says one line when a vent or its type is missing, and
/// nothing about what else the room lacked (that stays in Why here?).
final class DesignCSuggestionTests: XCTestCase {
    private var demoGeometry: RoomGeometry { DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).geometry }

    private func result(notKnown: [String]) -> PlacementGuidanceResult {
        var result = PlacementSuggestionRequest.advise(roomID: UUID(), geometry: demoGeometry, annotations: DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).annotations, samplerKind: "Apollo", standAvailable: true, now: Date(timeIntervalSince1970: 0))
        result.notKnown = notKnown
        return result
    }

    func testOneLineAsksForVentsWhenNoneAreMarked() {
        XCTAssertEqual(result(notKnown: [PlacementGuidanceAdvisor.noVentsSentence]).ventLine, "Mark the vents for better spots.")
    }

    func testOneLineAsksForTheVentTypesWhenASupplyOrReturnIsMissing() {
        XCTAssertEqual(result(notKnown: [PlacementGuidanceAdvisor.noReturnSentence]).ventLine, "Set the vent types for better spots.")
        XCTAssertEqual(result(notKnown: [PlacementGuidanceAdvisor.noSupplySentence]).ventLine, "Set the vent types for better spots.")
    }

    func testNoLineWhenTheVentsAreKnown() {
        XCTAssertNil(result(notKnown: ["The scan found no seats, so the suggestion leaves out the distance to people."]).ventLine)
        XCTAssertNil(result(notKnown: []).ventLine)
    }

    func testTheAdvisorUsesTheNamedVentSentences() {
        XCTAssertEqual(PlacementGuidanceAdvisor.noSupplySentence, "No supply vent is marked, so the suggestion leaves out the supply air stream.")
        XCTAssertEqual(PlacementGuidanceAdvisor.noReturnSentence, "No return or exhaust is marked, so the suggestion leaves out the way air leaves the room.")
    }
}
