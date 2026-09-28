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
}
