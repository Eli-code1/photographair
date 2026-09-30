import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 45, point 4: turning a sampler by hand. Two fingers turned on the screen turn it in steps
/// of 5 degrees; a dial shows its facing as seen from above and can be dragged.
final class SamplerTurnTests: XCTestCase {
    private let degree: Float = .pi / 180

    // MARK: Two fingers

    func testTwoFingersTurnInStepsOfFiveDegrees() {
        XCTAssertEqual(SamplerTurnGesture.stepRadians, 5 * degree, accuracy: 1e-6)
        // UIKit counts a turn clockwise on the screen as positive; seen from above that turns the
        // sampler clockwise, which is a smaller yaw (yaw grows counterclockwise, like "Turn left").
        XCTAssertEqual(SamplerTurnGesture.turn(screenRotationRadians: 12 * degree), -10 * degree, accuracy: 1e-5)
        XCTAssertEqual(SamplerTurnGesture.turn(screenRotationRadians: -13 * degree), 15 * degree, accuracy: 1e-5)
        XCTAssertEqual(SamplerTurnGesture.turn(screenRotationRadians: 2 * degree), 0, accuracy: 1e-6, "less than half a step does not turn it")
        XCTAssertEqual(SamplerTurnGesture.turn(screenRotationRadians: .nan), 0)
    }

    func testTheTurnStartsFromTheFacingAtTheStartOfTheGesture() {
        XCTAssertEqual(SamplerTurnGesture.yaw(start: 37 * degree, screenRotationRadians: -21 * degree), 57 * degree, accuracy: 1e-5)
    }

    func testAPlacementTakesTheYawOfTheGesture() throws {
        let hit = RoomModelHit(position: SIMD3(0, 0, 0), normal: SIMD3(0, 1, 0), target: .surface(kind: .floor, id: UUID()), distance: 1)
        var placement = RoomModelPlacement(hit: hit, kind: .sampler(type: "Apollo"))
        placement.setYaw(40 * degree)
        XCTAssertEqual(placement.yawRadians, 40 * degree, accuracy: 1e-6)
        let facing = try XCTUnwrap(placement.facing)
        XCTAssertEqual(facing.x, sin(40 * degree), accuracy: 1e-5)
        XCTAssertEqual(facing.z, cos(40 * degree), accuracy: 1e-5)
        placement.setYaw(.infinity)
        XCTAssertEqual(placement.yawRadians, 40 * degree, accuracy: 1e-6, "an unusable angle is ignored")

        var point = RoomModelPlacement(hit: hit, kind: .point)
        point.setYaw(1)
        XCTAssertEqual(point.yawRadians, 0, "only a sampler has a facing")
    }

    // MARK: The dial

    /// The dial is drawn as the screen shows the room: a sampler that faces the camera points down.
    func testTheDialShowsTheFacingAsSeenFromAbove() {
        let azimuth: Float = 30 * degree
        let towardCamera = SamplerFacingDial.dialDirection(yawRadians: azimuth, cameraAzimuthRadians: azimuth)
        XCTAssertEqual(towardCamera.x, 0, accuracy: 1e-5)
        XCTAssertEqual(towardCamera.y, 1, accuracy: 1e-5)
        let right = SamplerFacingDial.dialDirection(yawRadians: azimuth + 90 * degree, cameraAzimuthRadians: azimuth)
        XCTAssertEqual(right.x, 1, accuracy: 1e-5)
        XCTAssertEqual(right.y, 0, accuracy: 1e-5)
    }

    /// The right of the screen is the camera's right vector on the floor: the dial matches the room.
    func testTheDialAgreesWithTheCamera() {
        let camera = OrbitCamera(target: .zero, distance: 8, azimuthRadians: 50 * degree, elevationRadians: 89 * degree)
        let right = camera.transformMatrix.columns.0
        let yaw = atan2(right.x, right.z)
        let onDial = SamplerFacingDial.dialDirection(yawRadians: yaw, cameraAzimuthRadians: camera.azimuthRadians)
        XCTAssertEqual(onDial.x, 1, accuracy: 1e-4)
        XCTAssertEqual(onDial.y, 0, accuracy: 1e-4)
    }

    func testDraggingTheDialSetsTheFacingInStepsOfFiveDegrees() throws {
        let azimuth: Float = 0
        // A finger straight to the right of the dial's middle, a little up.
        let yaw = try XCTUnwrap(SamplerFacingDial.yaw(dialVector: SIMD2(40, -3), cameraAzimuthRadians: azimuth))
        XCTAssertEqual(yaw, 95 * degree, accuracy: 1e-5)
        let back = SamplerFacingDial.dialDirection(yawRadians: yaw, cameraAzimuthRadians: azimuth)
        XCTAssertGreaterThan(back.x, 0.99)
        XCTAssertNil(SamplerFacingDial.yaw(dialVector: SIMD2(1, 1), cameraAzimuthRadians: azimuth), "too near the middle to have a direction")
    }

    func testTheDialSaysTheFacingInPlainWords() {
        XCTAssertEqual(SamplerFacingDial.accessibilityValue(yawRadians: 0, cameraAzimuthRadians: 0), "Front toward the bottom of the screen")
        XCTAssertEqual(SamplerFacingDial.accessibilityValue(yawRadians: 90 * degree, cameraAzimuthRadians: 0), "Front toward the right of the screen")
        XCTAssertEqual(SamplerFacingDial.accessibilityValue(yawRadians: 180 * degree, cameraAzimuthRadians: 0), "Front toward the top of the screen")
        XCTAssertEqual(SamplerFacingDial.accessibilityValue(yawRadians: -90 * degree, cameraAzimuthRadians: 0), "Front toward the left of the screen")
        XCTAssertEqual(SamplerFacingDial.accessibilityValue(yawRadians: 45 * degree, cameraAzimuthRadians: 0), "Front toward the bottom right of the screen")
    }
}
