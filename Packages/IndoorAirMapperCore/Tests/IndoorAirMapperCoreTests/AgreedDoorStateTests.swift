import XCTest
import simd
@testable import IndoorAirMapperCore

/// After a scan the room gets the door state that the scan saw, but only when the doors agree.
/// One value for the room cannot say "one open, one closed".
final class AgreedDoorStateTests: XCTestCase {
    private func geometry(doors: [Bool?], windowIsOpen: Bool? = nil) throws -> RoomGeometry {
        var surfaces = try AirflowTestRooms.boxSurfaces(width: 6, length: 5, height: 3)
        for (index, isOpen) in doors.enumerated() {
            surfaces.append(try AirflowTestRooms.verticalSurface(.door, center: SIMD3(Float(index) - 2, 1, -2.5), width: 0.9, height: 2, yaw: 0, doorIsOpen: isOpen))
        }
        if let windowIsOpen {
            surfaces.append(try AirflowTestRooms.verticalSurface(.window, center: SIMD3(2.5, 1.5, -2.5), width: 1, height: 1, yaw: 0, doorIsOpen: windowIsOpen))
        }
        return RoomGeometry(source: .roomPlan, surfaces: surfaces, objects: [], capturedAt: Date(timeIntervalSince1970: 1_790_000_000))
    }

    func testRoomWithoutDoorsHasNoAgreedState() throws {
        XCTAssertNil(try geometry(doors: []).agreedDoorState)
    }

    func testOneDoorGivesItsState() throws {
        XCTAssertEqual(try geometry(doors: [true]).agreedDoorState, .open)
        XCTAssertEqual(try geometry(doors: [false]).agreedDoorState, .closed)
    }

    func testDoorsThatAgreeGiveTheirState() throws {
        XCTAssertEqual(try geometry(doors: [true, true, true]).agreedDoorState, .open)
        XCTAssertEqual(try geometry(doors: [false, false]).agreedDoorState, .closed)
    }

    func testDoorsThatDisagreeGiveNone() throws {
        XCTAssertNil(try geometry(doors: [true, false]).agreedDoorState)
        XCTAssertNil(try geometry(doors: [false, false, true]).agreedDoorState)
    }

    func testDoorWhoseStateTheScanDidNotSeeIsLeftOut() throws {
        XCTAssertEqual(try geometry(doors: [nil, true]).agreedDoorState, .open)
        XCTAssertEqual(try geometry(doors: [false, nil, false]).agreedDoorState, .closed)
        XCTAssertNil(try geometry(doors: [nil, nil]).agreedDoorState)
    }

    func testWindowsDoNotCount() throws {
        XCTAssertNil(try geometry(doors: [], windowIsOpen: true).agreedDoorState)
        XCTAssertEqual(try geometry(doors: [false], windowIsOpen: true).agreedDoorState, .closed)
    }
}
