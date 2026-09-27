import XCTest
import simd
@testable import IndoorAirMapperCore

final class ManualHVACPlacementTests: XCTestCase {
    func testMeasuredNormalGivesAPlaneAlignedPose() throws {
        let center = SIMD3<Float>(1, 2.7, 1)
        let normal = SIMD3<Float>(0, -1, 0)
        let placement = try XCTUnwrap(ManualHVACPlacement.make(position: center, normal: normal))
        XCTAssertEqual(placement.transform, try SpatialTransform.planeAligned(center: center, normal: normal))
        XCTAssertEqual(placement.surfaceNormal, normal)
    }

    func testMissingNormalGivesATranslationOnlyPoseAndNoNormal() throws {
        let center = SIMD3<Float>(1, 2.7, 1)
        let placement = try XCTUnwrap(ManualHVACPlacement.make(position: center, normal: nil))
        XCTAssertEqual(placement.transform, try SpatialTransform(translation: center))
        XCTAssertNil(placement.surfaceNormal)
    }

    func testUnusableNormalIsTreatedAsNotMeasured() throws {
        let center = SIMD3<Float>(1, 2.7, 1)
        let placement = try XCTUnwrap(ManualHVACPlacement.make(position: center, normal: SIMD3<Float>(0, 0, 0)))
        XCTAssertEqual(placement.transform, try SpatialTransform(translation: center))
        XCTAssertNil(placement.surfaceNormal)
    }

    func testNonFinitePositionGivesNoPlacement() {
        XCTAssertNil(ManualHVACPlacement.make(position: SIMD3<Float>(.nan, 0, 0), normal: SIMD3<Float>(0, 0, 1)))
    }

    func testNoNormalNoteIsTheAgreedText() {
        XCTAssertEqual(ManualHVACPlacement.normalNotMeasuredNote, "Surface direction could not be measured.")
        XCTAssertEqual(ManualHVACPlacement.sizeNotMeasuredNote, "Size not measured. The direction of the vent's edges is not recorded.")
    }
}
