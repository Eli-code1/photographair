import XCTest
import simd
@testable import IndoorAirMapperCore

/// Review A, I2: the corners Vision found in the image of one frame are cast along the rays of
/// the camera of THAT frame, not from the pose of a later one. Made-up values only.
final class VentOutlineCornerCastingTests: XCTestCase {
    /// A ceiling vent of 0.40 by 0.30 m at 2.7 m, seen by a standing person about 2 m away.
    private let ceilingY: Float = 2.7
    private var ventCenter: SIMD3<Float> { SIMD3(0.3, ceilingY, -2) }
    private var ventCorners: [SIMD3<Float>] {
        [ventCenter + SIMD3(-0.20, 0, -0.15), ventCenter + SIMD3(0.20, 0, -0.15), ventCenter + SIMD3(0.20, 0, 0.15), ventCenter + SIMD3(-0.20, 0, 0.15)]
    }

    /// The camera whose image Vision read: at 1.5 m, looking at the vent.
    private func cameraVisionRead() -> CapturedCamera {
        let eye = SIMD3<Float>(0, 1.5, 0)
        let back = simd_normalize(eye - ventCenter)
        let right = simd_normalize(simd_cross(SIMD3(0, 1, 0), back))
        let up = simd_cross(back, right)
        let pose = simd_float4x4(SIMD4(right, 0), SIMD4(up, 0), SIMD4(back, 0), SIMD4(eye, 1))
        let intrinsics = simd_float3x3(SIMD3(1500, 0, 0), SIMD3(0, 1500, 0), SIMD3(960, 720, 1))
        return CapturedCamera(cameraToWorld: pose, intrinsics: intrinsics, imageResolution: SIMD2(1920, 1440))
    }

    /// The same camera turned by 5 degrees about the vertical, as the newest frame after Vision's await.
    private func laterCamera(from camera: CapturedCamera) -> CapturedCamera {
        var turned = camera
        let turn = simd_float4x4(simd_quatf(angle: 5 * .pi / 180, axis: SIMD3(0, 1, 0)))
        var rotation = turn * camera.cameraToWorld
        rotation.columns.3 = camera.cameraToWorld.columns.3
        turned.cameraToWorld = rotation
        return turned
    }

    /// The room for the test: the ceiling plane.
    private func castOnCeiling(origin: SIMD3<Float>, direction: SIMD3<Float>) -> SIMD3<Float>? {
        RayPlane.intersection(origin: origin, direction: direction, planePoint: ventCenter, planeNormal: SIMD3(0, -1, 0))
    }

    func testTheCornersCastFromTheCameraVisionReadGiveTheTrueSize() throws {
        let read = cameraVisionRead()
        let points = try ventCorners.map { try XCTUnwrap(read.normalizedImagePoint(of: $0)) }
        let later = laterCamera(from: read)

        let right = try XCTUnwrap(VentOutlineCornerCasting.corners(imagePoints: points, camera: read, tap: ventCenter, cast: castOnCeiling))
        XCTAssertFalse(right.completedOne)
        let outline = try VentOutlineMeasurement.measure(corners: right.corners, tap: ventCenter, cameraPosition: read.position).get()
        XCTAssertEqual(outline.widthMeters, 0.40, accuracy: 0.01)
        XCTAssertEqual(outline.heightMeters, 0.30, accuracy: 0.01)
        XCTAssertLessThan(simd_distance(outline.center, ventCenter), 0.01)

        // What the old way did: the same image points cast from the later pose land elsewhere.
        let wrong = try XCTUnwrap(VentOutlineCornerCasting.corners(imagePoints: points, camera: later, tap: ventCenter, cast: castOnCeiling))
        let wrongCenter = wrong.corners.reduce(SIMD3<Float>.zero, +) / 4
        XCTAssertGreaterThan(simd_distance(wrongCenter, ventCenter), 0.10, "a turn of 5 degrees moves the outline by more than 10 cm")
    }

    func testOneCornerThatMissesIsCompletedOnTheRayOfTheSameCamera() throws {
        let read = cameraVisionRead()
        let points = try ventCorners.map { try XCTUnwrap(read.normalizedImagePoint(of: $0)) }
        var calls = 0
        let result = try XCTUnwrap(VentOutlineCornerCasting.corners(imagePoints: points, camera: read, tap: ventCenter) { origin, direction in
            calls += 1
            return calls == 2 ? nil : self.castOnCeiling(origin: origin, direction: direction)
        })
        XCTAssertTrue(result.completedOne)
        XCTAssertLessThan(simd_distance(result.corners[1], ventCorners[1]), 0.001)
    }

    func testTwoMissesDropTheRectangle() throws {
        let read = cameraVisionRead()
        let points = try ventCorners.map { try XCTUnwrap(read.normalizedImagePoint(of: $0)) }
        var calls = 0
        let result = VentOutlineCornerCasting.corners(imagePoints: points, camera: read, tap: ventCenter) { origin, direction in
            calls += 1
            return calls.isMultiple(of: 2) ? nil : self.castOnCeiling(origin: origin, direction: direction)
        }
        XCTAssertNil(result)
    }
}
