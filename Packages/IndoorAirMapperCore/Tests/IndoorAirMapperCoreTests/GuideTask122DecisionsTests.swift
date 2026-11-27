import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 122, the owner's two answers (2026-11-27). "If no spot in the room is ideal yet it can still point to one, how
/// bout just calling that spot it points to the best spot unless there is no spot in which case say that the app cant
/// find the best spot." And the highest top the guide picks: about the iPad's own height, so its top is seen from above.
/// Made-up rooms, none of the owner's.
final class GuideTask122DecisionsTests: XCTestCase {

    // MARK: - No spot at all

    func testWithNoSpotTheScreenSaysTheIPadCantFindABestSpotCalmly() {
        let message = CO2GuidePhase.message(for: .far, target: nil)
        XCTAssertEqual(message, .co2GuideNoSpot)
        XCTAssertEqual(message.kind, .shouldKnow, "worth knowing, never a warning")
        XCTAssertEqual(CO2GuideText.noSpot, "The iPad can't find a best spot in this room. Set the sensor on a table or shelf, then tap Place Here")
        XCTAssertFalse(CO2GuideText.noSpot.contains("—"))
        XCTAssertFalse(CO2GuideText.noSpot.contains("!"))
    }

    // MARK: - A marked spot is the best spot, as any other

    func testAMarkedSpotIsCalledTheBestSpotAndNothingCallsItWorse() throws {
        let bed = try LiveTopsRoom.standing("bed", x: 1.5, z: 1.0, width: 1.4, depth: 1.9, height: 0.55)
        let nightstand = try LiveTopsRoom.standing("table", x: 2.6, z: 0.4, width: 0.45, depth: 0.4, height: 0.6)
        let zones = MonitorPlacementZones(geometry: try LiveTopsRoom.room([bed, nightstand]), vents: [])
        let marked = try XCTUnwrap(zones.spots.fallback, "no top passes beside the bed, so one spot is marked")
        let target = try XCTUnwrap(MonitorPlacementTarget.targets(of: zones.spots).first)
        XCTAssertTrue(target.isMarkedSpot)
        XCTAssertEqual(zones.aim(at: marked.position)?.line, SensorSpotText.bestInRoom)
        XCTAssertEqual(SensorSpotText.bestInRoom, "Best spot in this room")
        for stage in CO2GuidePhase.Stage.allCases {
            let message = CO2GuidePhase.message(for: stage, target: target)
            XCTAssertEqual(message, CO2GuidePhase.message(for: stage, target: MonitorPlacementTarget.targets(of: try onePatch()).first),
                           "led to and set on the same as any spot at \(stage)")
            XCTAssertNotEqual(message.kind, .mustAct)
        }
    }

    private func onePatch() throws -> MonitorPlacementSpots {
        let table = try LiveTopsRoom.standing("table", x: 1.5, z: 1.5, width: 1.2, depth: 0.6, height: 0.75)
        return MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([table]), vents: [])
    }

    // MARK: - The highest top

    func testATopOverTheIPadIsNeverDrawnOrTheMarkedSpot() throws {
        // A cabinet 1.45 m high, far from everything, and a nightstand by a bed: the cabinet's top is over an iPad held
        // at about 1.25 m, so it is seen from below.
        let cabinet = try LiveTopsRoom.standing("storage", x: 2.5, z: 2.6, width: 0.9, depth: 0.5, height: 1.45)
        let bed = try LiveTopsRoom.standing("bed", x: 1.0, z: 1.0, width: 1.4, depth: 1.9, height: 0.55)
        let nightstand = try LiveTopsRoom.standing("table", x: 2.2, z: 0.4, width: 0.45, depth: 0.4, height: 0.6)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([cabinet, bed, nightstand]), vents: [])
        XCTAssertFalse(spots.patches.contains { $0.objectID == cabinet.id })
        XCTAssertNotEqual(spots.fallback?.objectID, cabinet.id)
        XCTAssertEqual(MonitorPlacementSpots.highestTopMeters, 1.25, accuracy: 1e-6)
    }

    func testATopAtTheIPadsHeightStillCounts() throws {
        let shelf = try LiveTopsRoom.standing("shelf", x: 1.5, z: 1.5, width: 0.8, depth: 0.4, height: 1.25)
        let higher = try LiveTopsRoom.standing("shelf", x: 1.5, z: 2.6, width: 0.8, depth: 0.4, height: 1.31)
        let spots = MonitorPlacementSpots.find(geometry: try LiveTopsRoom.room([shelf, higher]), vents: [])
        XCTAssertEqual(spots.patches.map(\.objectID), [shelf.id])
    }
}
