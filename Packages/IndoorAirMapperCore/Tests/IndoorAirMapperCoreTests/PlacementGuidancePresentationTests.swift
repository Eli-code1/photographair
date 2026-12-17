import XCTest
@testable import IndoorAirMapperCore

final class PlacementGuidancePresentationTests: XCTestCase {
    private let date = PlacementTestRooms.date

    private func advise(_ geometry: RoomGeometry?, hvac: [HVACAnnotation] = []) -> PlacementGuidanceResult {
        let roomID = PlacementTestRooms.roomID
        return PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID, samplers: [], hvac: hvac),
            samplerKind: "Apollo", now: date
        )
    }

    func testARoomWithoutVentsOffersMarkingOne() throws {
        let result = advise(try AirflowTestRooms.standardRoom())
        XCTAssertTrue(result.noVentsMarked)
    }

    func testTheDemoRoomHasVentsSoItDoesNotOfferMarkingOne() {
        let bundle = DemoClassroom.make(now: date)
        let result = PlacementGuidanceAdvisor.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations, samplerKind: "AerosolSense", now: date)
        XCTAssertFalse(result.noVentsMarked)
    }

    func testAnUnscannedRoomDoesNotOfferMarkingVents() {
        XCTAssertFalse(advise(nil).noVentsMarked, "Without a scan the advisor says to scan first, nothing about vents")
    }

    // MARK: Why here?

    func testEveryMarkHasAWordAndASymbol() {
        XCTAssertEqual(PlacementPrincipleMark.fits.word, "Fits")
        XCTAssertEqual(PlacementPrincipleMark.weak.word, "Weak")
        XCTAssertEqual(PlacementPrincipleMark.notSuggested.word, "Not suggested")
        XCTAssertEqual(PlacementPrincipleMark.notKnown.word, "Not known")
        let symbols = [PlacementPrincipleMark.fits, .weak, .notSuggested, .notKnown].map(\.symbolName)
        XCTAssertEqual(Set(symbols).count, 4, "Each mark has its own symbol, so it is never told apart by color alone")
    }

    func testARelaxedRuleIsSaidFirstAndPlainly() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(0.45, 0.75, 0.6))
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 0.5, length: 1.5, height: 2.5), objects: [table], capturedAt: date)
        let first = try XCTUnwrap(advise(geometry).suggestions.first)
        let lead = first.whyHereLead
        XCTAssertEqual(lead.first, "To find any spot, the suggestion relaxed the rule about walls and corners.")
        XCTAssertTrue(lead.dropFirst().contains { $0.hasPrefix("Weak on walls and corners: ") }, "\(lead)")
    }

    func testWeaknessesAreNamedWithTheirMeasuredSentence() throws {
        let bundle = DemoClassroom.make(now: date)
        let result = PlacementGuidanceAdvisor.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations, samplerKind: "AerosolSense", now: date)
        for suggestion in result.suggestions {
            let weak = suggestion.whyHere.filter { $0.mark == .weak }
            XCTAssertEqual(suggestion.whyHereLead.count, weak.count + suggestion.relaxedPrinciples.count)
            for (line, check) in zip(suggestion.whyHereLead.suffix(weak.count), weak) {
                XCTAssertTrue(line.hasSuffix(check.sentence), line)
            }
        }
    }
}
