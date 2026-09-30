import CoreGraphics
import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 47, point 1: smaller and slanted vents are found. Made-up values only.
final class VentOutlineSearchTests: XCTestCase {
    /// A ceiling vent of 0.30 by 0.30 m at 2.7 m, seen by a standing person 2 m away.
    private let ceilingY: Float = 2.7
    private var ventCenter: SIMD3<Float> { SIMD3(0, ceilingY, -2) }
    private var ventCorners: [SIMD3<Float>] {
        [ventCenter + SIMD3(-0.15, 0, -0.15), ventCenter + SIMD3(0.15, 0, -0.15), ventCenter + SIMD3(0.15, 0, 0.15), ventCenter + SIMD3(-0.15, 0, 0.15)]
    }

    /// A camera at 1.5 m looking at the vent, with the intrinsics of a picture of 1920 by 1440.
    private func camera() -> CapturedCamera {
        let eye = SIMD3<Float>(0, 1.5, 0)
        let back = simd_normalize(eye - ventCenter)
        let right = simd_normalize(simd_cross(SIMD3(0, 1, 0), back))
        let up = simd_cross(back, right)
        let pose = simd_float4x4(SIMD4(right, 0), SIMD4(up, 0), SIMD4(back, 0), SIMD4(eye, 1))
        let intrinsics = simd_float3x3(SIMD3(1500, 0, 0), SIMD3(0, 1500, 0), SIMD3(960, 720, 1))
        return CapturedCamera(cameraToWorld: pose, intrinsics: intrinsics, imageResolution: SIMD2(1920, 1440))
    }

    func testTheCameraRayGoesThroughTheImagePointOfACorner() throws {
        let camera = camera()
        for corner in ventCorners {
            let point = try XCTUnwrap(camera.normalizedImagePoint(of: corner))
            let ray = try XCTUnwrap(camera.ray(throughNormalizedImagePoint: point))
            let hit = try XCTUnwrap(RayPlane.intersection(origin: ray.origin, direction: ray.direction, planePoint: ventCenter, planeNormal: SIMD3(0, -1, 0)))
            XCTAssertLessThan(simd_distance(hit, corner), 0.001)
        }
    }

    func testACornerThatMissesIsPutOnThePlaneOfTheOtherThree() throws {
        let camera = camera()
        let points = try ventCorners.map { try XCTUnwrap(camera.normalizedImagePoint(of: $0)) }
        for missing in 0..<4 {
            var hits: [SIMD3<Float>?] = ventCorners
            hits[missing] = nil
            let corners = try XCTUnwrap(VentOutlineCornerCompletion.corners(hits: hits, imagePoints: points, camera: camera, tap: ventCenter), "corner \(missing)")
            XCTAssertLessThan(simd_distance(corners[missing], ventCorners[missing]), 0.001, "corner \(missing)")
            let outline = try VentOutlineMeasurement.measure(corners: corners, tap: ventCenter, cameraPosition: camera.position).get()
            XCTAssertEqual(outline.widthMeters, 0.30, accuracy: 0.005)
            XCTAssertEqual(outline.heightMeters, 0.30, accuracy: 0.005)
        }
    }

    func testTwoCornersThatMissDropTheRectangle() throws {
        let camera = camera()
        let points = try ventCorners.map { try XCTUnwrap(camera.normalizedImagePoint(of: $0)) }
        let hits: [SIMD3<Float>?] = [ventCorners[0], nil, ventCorners[2], nil]
        XCTAssertNil(VentOutlineCornerCompletion.corners(hits: hits, imagePoints: points, camera: camera, tap: ventCenter))
        XCTAssertNil(VentOutlineCornerCompletion.corners(hits: [nil, nil, nil, nil], imagePoints: points, camera: camera, tap: ventCenter))
    }

    /// Three corners that hit the ceiling and the wall below it span no surface of the vent: the
    /// tap is not in their plane within 2 cm, so nothing is made up.
    func testThreeCornersNotInThePlaneOfTheTapDropTheRectangle() throws {
        let camera = camera()
        let points = try ventCorners.map { try XCTUnwrap(camera.normalizedImagePoint(of: $0)) }
        var hits: [SIMD3<Float>?] = ventCorners
        hits[3] = nil
        hits[2] = ventCorners[2] - SIMD3(0, 0.08, 0)
        XCTAssertNil(VentOutlineCornerCompletion.corners(hits: hits, imagePoints: points, camera: camera, tap: ventCenter))
        // Within 2 cm the corner is still put on the plane.
        hits[2] = ventCorners[2] - SIMD3(0, 0.005, 0)
        XCTAssertNotNil(VentOutlineCornerCompletion.corners(hits: hits, imagePoints: points, camera: camera, tap: ventCenter))
    }

    func testFourHitsAreKeptAsTheyAre() throws {
        let camera = camera()
        let points = try ventCorners.map { try XCTUnwrap(camera.normalizedImagePoint(of: $0)) }
        XCTAssertEqual(VentOutlineCornerCompletion.corners(hits: ventCorners, imagePoints: points, camera: camera, tap: ventCenter), ventCorners)
    }

    func testTheEightNearestTheMiddleAreChosenNearestFirst() {
        // Twelve small squares on a line from the middle outwards, handed over in a mixed order.
        let offsets: [CGFloat] = [0.30, 0.02, 0.25, 0.10, 0.40, 0.05, 0.35, 0.15, 0.20, 0.45, 0.00, 0.08]
        let rectangles = offsets.map { offset in square(at: CGPoint(x: 0.5 + offset, y: 0.5)) }
        let chosen = VentOutlineSearch.nearestToMiddle(rectangles)
        XCTAssertEqual(chosen.count, 8)
        let chosenOffsets = chosen.map { ((($0.topLeft.x + $0.bottomRight.x) / 2 - 0.5) * 100).rounded() / 100 }
        XCTAssertEqual(chosenOffsets, [0.00, 0.02, 0.05, 0.08, 0.10, 0.15, 0.20, 0.25])
    }

    func testTheSearchLooksForSmallerRectanglesForUpToThreeSeconds() {
        XCTAssertEqual(VentOutlineConstants.searchMinimumSize, 0.03)
        XCTAssertEqual(VentOutlineConstants.searchMaximumRectangles, 8)
        XCTAssertEqual(VentOutlineConstants.searchSeconds, 3)
        // A vent of 0.30 m in a ceiling of 2.7 m, 2 m away: it takes less than a tenth of the picture.
        let camera = camera()
        let a = camera.normalizedImagePoint(of: ventCorners[0]) ?? .zero
        let b = camera.normalizedImagePoint(of: ventCorners[1]) ?? .zero
        let share = Float(abs(b.x - a.x))
        XCTAssertLessThan(share, 0.1, "the old minimum size of 0.1 refuses it")
        XCTAssertGreaterThan(share, VentOutlineConstants.searchMinimumSize)
    }

    private func square(at center: CGPoint) -> HVACImageCandidate {
        let h: CGFloat = 0.02
        return HVACImageCandidate(
            topLeft: CGPoint(x: center.x - h, y: center.y - h), topRight: CGPoint(x: center.x + h, y: center.y - h),
            bottomRight: CGPoint(x: center.x + h, y: center.y + h), bottomLeft: CGPoint(x: center.x - h, y: center.y + h),
            visionConfidence: 0.9
        )
    }
}
