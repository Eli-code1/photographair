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
}
