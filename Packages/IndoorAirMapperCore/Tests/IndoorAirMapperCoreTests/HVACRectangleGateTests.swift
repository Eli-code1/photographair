import CoreGraphics
import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 57: rectangles on a window, a door, or an opening of the room model, and window or door
/// frames by their size, are dropped before the tracker and before the pictures of the frame, so
/// they take no slot. Made-up room: 4 m wide (x -2...2), 3 m long (z -1.5...1.5), 2.5 m high, a
/// window in the wall at z -1.5 (x -0.5...0.5, y 1...2), a door in the wall at x -2.
final class HVACRectangleGateTests: XCTestCase {
    private func room() throws -> RoomGeometry {
        let window = try AirflowTestRooms.verticalSurface(.window, center: SIMD3(0, 1.5, -1.5), width: 1.0, height: 1.0, yaw: 0)
        let door = try AirflowTestRooms.verticalSurface(.door, center: SIMD3(-2, 1.0, 0), width: 0.8, height: 2.0, yaw: .pi / 2)
        return RoomGeometry(
            source: .fixture,
            surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5) + [window, door],
            objects: [],
            capturedAt: AirflowTestRooms.date
        )
    }

    private func rules() throws -> HVACCandidateRoomRules {
        try XCTUnwrap(HVACCandidateRoomRules(geometry: try room()))
    }

    /// A camera at (0, 1.5, 0) with a focal length of 1000 pixels on a 1920 by 1440 image. Without
    /// a turn it looks along -z, at the window; turned a quarter to the left it looks along -x, at the door.
    private func camera(lookingAtTheDoor: Bool = false) -> CapturedCamera {
        var pose = matrix_identity_float4x4
        if lookingAtTheDoor {
            pose = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 1, 0)))
        }
        pose.columns.3 = SIMD4<Float>(0, 1.5, 0, 1)
        let intrinsics = simd_float3x3(columns: (SIMD3(1000, 0, 0), SIMD3(0, 1000, 0), SIMD3(960, 720, 1)))
        return CapturedCamera(cameraToWorld: pose, intrinsics: intrinsics, imageResolution: SIMD2(1920, 1440))
    }

    /// A small square around a normalized image point (top left origin).
    private func rectangle(at center: CGPoint) -> HVACImageCandidate {
        HVACImageCandidate(
            topLeft: CGPoint(x: center.x - 0.02, y: center.y - 0.02), topRight: CGPoint(x: center.x + 0.02, y: center.y - 0.02),
            bottomRight: CGPoint(x: center.x + 0.02, y: center.y + 0.02), bottomLeft: CGPoint(x: center.x - 0.02, y: center.y + 0.02),
            visionConfidence: 0.9
        )
    }

    // MARK: - On a window, a door, or an opening

    func testARectangleOnTheWindowIsDroppedAndOneOnTheWallBesideItIsKept() throws {
        let onWindow = rectangle(at: CGPoint(x: 0.5, y: 0.5))
        // 1 m to the right on the wall at 1.5 m: x = 960 + 1000 / 1.5 pixels.
        let besideWindow = rectangle(at: CGPoint(x: (960 + 1000 / 1.5) / 1920, y: 0.5))
        let result = HVACRectangleGate.droppingOpenings([onWindow, besideWindow], camera: camera(), rules: try rules())
        XCTAssertEqual(result.kept, [besideWindow])
        XCTAssertEqual(result.droppedOnOpenings, 1)
    }

    func testARectangleOnTheDoorIsDropped() throws {
        let onDoor = rectangle(at: CGPoint(x: 0.5, y: 0.5))
        let result = HVACRectangleGate.droppingOpenings([onDoor], camera: camera(lookingAtTheDoor: true), rules: try rules())
        XCTAssertEqual(result.kept, [])
        XCTAssertEqual(result.droppedOnOpenings, 1)
    }

    /// Up at the ceiling in front of the window wall: the ceiling is met first, so the window
    /// behind and above it does not count.
    func testARectangleOnTheCeilingInFrontOfTheWindowIsKept() throws {
        // 1 m up over 1.4 m ahead: y = 720 - 1000 / 1.4 pixels.
        let onCeiling = rectangle(at: CGPoint(x: 0.5, y: (720 - 1000 / 1.4) / 1440))
        let result = HVACRectangleGate.droppingOpenings([onCeiling], camera: camera(), rules: try rules())
        XCTAssertEqual(result.kept, [onCeiling])
        XCTAssertEqual(result.droppedOnOpenings, 0)
    }

    /// During the scan there is no room model yet: today's way, nothing is dropped here.
    func testWithoutARoomModelNothingIsDropped() {
        let onWindow = rectangle(at: CGPoint(x: 0.5, y: 0.5))
        let result = HVACRectangleGate.droppingOpenings([onWindow], camera: camera(), rules: nil)
        XCTAssertEqual(result.kept, [onWindow])
        XCTAssertEqual(result.droppedOnOpenings, 0)
    }

    func testWithoutAUsableCameraNothingIsDropped() throws {
        let onWindow = rectangle(at: CGPoint(x: 0.5, y: 0.5))
        let broken = CapturedCamera(cameraToWorld: matrix_identity_float4x4, intrinsics: simd_float3x3(), imageResolution: SIMD2(1920, 1440))
        XCTAssertEqual(HVACRectangleGate.droppingOpenings([onWindow], camera: broken, rules: try rules()).kept, [onWindow])
        XCTAssertEqual(HVACRectangleGate.droppingOpenings([onWindow], camera: nil, rules: try rules()).kept, [onWindow])
    }

    // MARK: - A window or door frame by its size

    private func observation(width: Float, height: Float) -> HVACWorldObservation {
        HVACWorldObservation(
            center: SIMD3(0, 1.5, -1.49), normal: SIMD3(0, 0, 1), widthMeters: width, heightMeters: height,
            planeFitErrorMeters: 0.005, visionConfidence: 0.9, timestamp: 1
        )
    }

    func testARectangleLongerThanOneAndAHalfMetersIsAFrameAndIsDropped() {
        XCTAssertTrue(HVACRectangleGate.isWindowOrDoorFrameBySize(observation(width: 0.9, height: 2.1)), "a door frame")
        XCTAssertTrue(HVACRectangleGate.isWindowOrDoorFrameBySize(observation(width: 1.6, height: 0.1)), "a long frame")
        XCTAssertFalse(HVACRectangleGate.isWindowOrDoorFrameBySize(observation(width: 1.5, height: 0.6)), "1.5 m is still a vent's size")
        XCTAssertFalse(HVACRectangleGate.isWindowOrDoorFrameBySize(observation(width: 0.32, height: 0.06)), "the owner's floor register")
        XCTAssertEqual(HVACDetectionConstants.maximumPlausibleSideMeters, 1.5, "task 40's rule")
    }
}
