import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 95's review, Low 2: on a visit where the floor reads higher or lower than at the scan, the vent search keeps
/// its candidates in the scan's numbers, as hand-placed vents are since task 95 (ANNO-2).
final class VentSearchFloorShiftTests: XCTestCase {
    /// The session reads everything 4 cm higher than the scan did.
    private let shift = 0.04

    func testASightingOfTheVisitIsKeptInTheScansNumbers() {
        let inTheScan = SIMD3<Float>(1.2, 2.5, -0.8)
        let seenNow = inTheScan + SIMD3(0, Float(shift), 0)
        XCTAssertEqual(TrueFloorShift.ventSearch(position: seenNow, shiftMeters: shift), inTheScan)
        XCTAssertEqual(TrueFloorShift.ventSearch(position: seenNow, shiftMeters: 0), seenNow, "right after a scan nothing moves")
    }

    func testTheAnalyzedCameraIsTakenIntoTheScansNumbers() {
        var pose = simd_float4x4(simd_quatf(angle: 0.4, axis: simd_normalize(SIMD3<Float>(0.2, 1, 0.1))))
        pose.columns.3 = SIMD4(0.5, 1.5 + Float(shift), 0.3, 1)
        let intrinsics = simd_float3x3(SIMD3(1400, 0, 0), SIMD3(0, 1400, 0), SIMD3(960, 720, 1))
        let camera = CapturedCamera(cameraToWorld: pose, intrinsics: intrinsics, imageResolution: SIMD2(1920, 1440))
        let moved = TrueFloorShift.ventSearch(camera: camera, shiftMeters: shift)
        XCTAssertEqual(moved.position.y, 1.5, accuracy: 1e-5)
        XCTAssertEqual(moved.position.x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(moved.cameraToWorld.columns.0, camera.cameraToWorld.columns.0, "only its height changes")
        XCTAssertEqual(moved.intrinsics, camera.intrinsics)
    }

    /// The outlines of the camera screen are drawn from candidates in the scan's numbers with a camera in the same
    /// numbers, so each still sits on its grille.
    func testAnOutlineInTheScansNumbersIsDrawnOnTheGrille() throws {
        let grilleNow = SIMD3<Float>(0.3, 2.6, -2.0)
        let camera = ViewCamera.looking(from: SIMD3(0, 1.4, 0), at: grilleNow, verticalFOVRadians: 1, viewportSize: SIMD2(1000, 800))
        let whereItIs = try XCTUnwrap(camera.project(grilleNow))
        let stored = TrueFloorShift.ventSearch(position: grilleNow, shiftMeters: shift)
        let drawn = try XCTUnwrap(TrueFloorShift.ventSearch(camera: camera, shiftMeters: shift).project(stored))
        XCTAssertEqual(drawn.x, whereItIs.x, accuracy: 0.01)
        XCTAssertEqual(drawn.y, whereItIs.y, accuracy: 0.01)
    }
}
