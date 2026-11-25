import XCTest
import simd
@testable import IndoorAirMapperCore

/// Audit ANNO-2: on a visit where the floor reads higher or lower than at the scan (`TrueFloorShift`), the markers are
/// drawn shifted, but what was placed was stored as the session read it, so it was off by the shift in the numbers of
/// the scan and drawn off by it twice. A position from the camera is now taken back into the scan's numbers before it is
/// stored, and the shifted drawing puts it where the person aimed.
final class TrueFloorShiftPlacingTests: XCTestCase {
    func testAPositionIsTakenBackIntoTheScansNumbers() {
        let aimed = SIMD3<Float>(1, 0.74, -2)
        let stored = TrueFloorShift.inTheScan(aimed, shiftMeters: 0.04)
        XCTAssertEqual(stored.y, 0.70, accuracy: 0.0001)
        XCTAssertEqual(stored.x, 1)
        XCTAssertEqual(stored.z, -2)
        // Drawn with the shift, it lands where the person aimed.
        XCTAssertEqual(stored.y + 0.04, aimed.y, accuracy: 0.0001)
    }

    func testATransformKeepsItsTurnAndLosesOnlyTheShift() throws {
        let turn = simd_quatf(angle: .pi / 3, axis: SIMD3(0, 1, 0))
        var matrix = simd_float4x4(turn)
        matrix.columns.3 = SIMD4(0.5, 1.2, 0.3, 1)
        let stored = try TrueFloorShift.inTheScan(try SpatialTransform(validating: matrix), shiftMeters: -0.06)
        XCTAssertEqual(stored.position.y, 1.26, accuracy: 0.0001)
        XCTAssertEqual(stored.simdMatrix.columns.0, matrix.columns.0)
        XCTAssertEqual(stored.simdMatrix.columns.2, matrix.columns.2)
    }

    func testNoShiftChangesNothing() {
        let aimed = SIMD3<Float>(1, 0.74, -2)
        XCTAssertEqual(TrueFloorShift.inTheScan(aimed, shiftMeters: 0), aimed)
    }

    // Review of task 95, must-fix 2: the outline under review is in the scan's numbers (its corners come from placing
    // raycasts), so it is drawn and dragged with the view's camera in the scan's numbers too.
    func testAnOutlineCornerInTheScansNumbersShowsWhereThePersonSawIt() {
        let shift = 0.04
        let viewCamera = ViewCamera.looking(from: SIMD3(0, 1.5, 1), at: SIMD3(0, 1.4, -2), verticalFOVRadians: 1, viewportSize: SIMD2(1000, 800))
        let seenCorner = SIMD3<Float>(0.2, 1.6, -2)
        let storedCorner = TrueFloorShift.inTheScan(seenCorner, shiftMeters: shift)
        let inTheScan = TrueFloorShift.inTheScan(viewCamera, shiftMeters: shift)
        let drawn = inTheScan.project(storedCorner)
        let seen = viewCamera.project(seenCorner)
        XCTAssertNotNil(drawn)
        XCTAssertEqual(drawn?.x ?? 0, seen?.x ?? 1, accuracy: 0.01)
        XCTAssertEqual(drawn?.y ?? 0, seen?.y ?? 1, accuracy: 0.01)
        // The plain camera would draw it 4 cm low.
        XCTAssertGreaterThan((viewCamera.project(storedCorner)?.y ?? 0) - (seen?.y ?? 0), 1)
        XCTAssertEqual(inTheScan.verticalFOVRadians, viewCamera.verticalFOVRadians)
        XCTAssertEqual(inTheScan.viewportSize, viewCamera.viewportSize)
        XCTAssertEqual(inTheScan.forward, viewCamera.forward)
    }

    // Must-fix 3: the camera screen's photo pose, and the pose the outline search casts from, in the scan's numbers.
    func testAPoseLosesOnlyTheShift() {
        let turn = simd_quatf(angle: .pi / 5, axis: simd_normalize(SIMD3(1, 1, 0)))
        var pose = simd_float4x4(turn)
        pose.columns.3 = SIMD4(0.5, 1.2, 0.3, 1)
        let stored = TrueFloorShift.inTheScan(pose: pose, shiftMeters: 0.05)
        XCTAssertEqual(stored.columns.3.y, 1.15, accuracy: 0.0001)
        XCTAssertEqual(stored.columns.3.x, 0.5)
        XCTAssertEqual(stored.columns.3.z, 0.3)
        XCTAssertEqual(stored.columns.0, pose.columns.0)
        XCTAssertEqual(stored.columns.1, pose.columns.1)
        XCTAssertEqual(stored.columns.2, pose.columns.2)
        XCTAssertEqual(TrueFloorShift.inTheScan(pose: pose, shiftMeters: 0), pose)
        XCTAssertEqual(TrueFloorShift.inTheScan(pose: pose, shiftMeters: .nan), pose)
    }

    // Low 1: a ray's origin given in the scan's numbers goes to the session with the shift added back, and the hit comes
    // back without it, so a ray from a scan-numbered camera meets the surface the person sees.
    func testARayOriginGoesBackToTheSessionsNumbers() {
        let origin = SIMD3<Float>(0.1, 1.4, 0.2)
        let inTheSession = TrueFloorShift.inTheSession(origin, shiftMeters: -0.03)
        XCTAssertEqual(inTheSession.y, 1.37, accuracy: 0.0001)
        XCTAssertEqual(TrueFloorShift.inTheScan(inTheSession, shiftMeters: -0.03).y, origin.y, accuracy: 0.0001)
        XCTAssertEqual(TrueFloorShift.inTheSession(origin, shiftMeters: 0), origin)
        XCTAssertEqual(TrueFloorShift.inTheSession(origin, shiftMeters: .infinity), origin)
    }
}
