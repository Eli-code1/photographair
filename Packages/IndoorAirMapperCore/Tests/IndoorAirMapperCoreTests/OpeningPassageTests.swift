import XCTest
import simd
@testable import IndoorAirMapperCore

/// Airflow reads the current state through `RoomOpenings.currentGeometry` and
/// `RoomSurface.letsAirThrough`: an open door or window is a passage, a closed one a wall.
final class OpeningPassageTests: XCTestCase {
    private func currentGeometry(windows: OpeningState, doors: OpeningState = .unknown) throws -> RoomGeometry {
        let geometry = try OpeningTestRooms.classroom()
        let room = OpeningTestRooms.room(doors: doors, windows: windows)
        let openings = RoomOpenings(room: room, geometry: geometry, annotations: RoomAnnotations(roomID: room.id), log: OpeningStateLog(roomID: room.id))
        return try XCTUnwrap(openings.currentGeometry(geometry))
    }

    private let throughEastWindow = (SIMD3<Float>(3.5, 1.6, 1), SIMD3<Float>(4.5, 1.6, 1))
    private let throughSouthDoor = (SIMD3<Float>(0, 1, -2.5), SIMD3<Float>(0, 1, -3.5))

    func testAirLeavesThroughAnOpenWindowAndStopsAtAClosedOne() throws {
        let open = try XCTUnwrap(AirflowSpace(geometry: try currentGeometry(windows: .open)))
        guard case .leftRoom = open.trace(from: throughEastWindow.0, to: throughEastWindow.1) else {
            return XCTFail("an open window lets air out")
        }
        let closed = try XCTUnwrap(AirflowSpace(geometry: try currentGeometry(windows: .closed)))
        guard case .blocked = closed.trace(from: throughEastWindow.0, to: throughEastWindow.1) else {
            return XCTFail("a closed window stops air")
        }
    }

    func testADoorClosedByTheRoomAnswerStopsAir() throws {
        let open = try XCTUnwrap(AirflowSpace(geometry: try currentGeometry(windows: .closed, doors: .open)))
        guard case .leftRoom = open.trace(from: throughSouthDoor.0, to: throughSouthDoor.1) else {
            return XCTFail("an open door lets air out")
        }
        let closed = try XCTUnwrap(AirflowSpace(geometry: try currentGeometry(windows: .closed, doors: .closed)))
        guard case .blocked = closed.trace(from: throughSouthDoor.0, to: throughSouthDoor.1) else {
            return XCTFail("a closed door stops air")
        }
    }

    func testAPartlyOpenWindowLetsAirThroughLikeAnOpenOne() throws {
        let partly = try XCTUnwrap(AirflowSpace(geometry: try currentGeometry(windows: .partiallyOpen)))
        guard case .leftRoom = partly.trace(from: throughEastWindow.0, to: throughEastWindow.1) else {
            return XCTFail("a partly open window lets air out")
        }
    }

    func testTheAirflowNoteShowsOnlyWhenSomethingIsPartlyOpen() throws {
        let geometry = try OpeningTestRooms.classroom()
        func openings(_ room: RoomRecord) -> RoomOpenings {
            RoomOpenings(room: room, geometry: geometry, annotations: RoomAnnotations(roomID: room.id), log: OpeningStateLog(roomID: room.id))
        }
        XCTAssertTrue(openings(OpeningTestRooms.room(windows: .partiallyOpen)).hasPartlyOpen)
        XCTAssertFalse(openings(OpeningTestRooms.room(doors: .open, windows: .open)).hasPartlyOpen)
        XCTAssertEqual(OpeningStateText.partlyOpenAirflowNote, "Partly open doors and windows are drawn as open in this estimate.")
    }
}
