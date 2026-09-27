import XCTest
@testable import IndoorAirMapperCore

final class ReviewMarkerScaleTests: XCTestCase {
    private let fov: Float = 50 * .pi / 180

    /// The on-screen text height, in points, of a label drawn at the design size times `scale`.
    private func textPoints(scale: Float, distance: Float, viewportHeight: Float) -> Float {
        let metersPerPoint = 2 * distance * tan(fov / 2) / viewportHeight
        return scale * ReviewMarkerScale.designTextHeightMeters / metersPerPoint
    }

    func testLabelsKeepTheTargetSizeOnScreen() {
        for distance: Float in [3, 8, 15] {
            let scale = ReviewMarkerScale.scale(distanceMeters: distance, viewportHeightPoints: 700, verticalFOVRadians: fov)
            XCTAssertEqual(textPoints(scale: scale, distance: distance, viewportHeight: 700), ReviewMarkerScale.targetTextHeightPoints, accuracy: 0.01)
        }
    }

    func testScaleGrowsLinearlyWithDistance() {
        let near = ReviewMarkerScale.scale(distanceMeters: 4, viewportHeightPoints: 700, verticalFOVRadians: fov)
        let far = ReviewMarkerScale.scale(distanceMeters: 8, viewportHeightPoints: 700, verticalFOVRadians: fov)
        XCTAssertEqual(far / near, 2, accuracy: 1e-4)
    }

    func testScaleIsClamped() {
        XCTAssertEqual(ReviewMarkerScale.scale(distanceMeters: 0.01, viewportHeightPoints: 700, verticalFOVRadians: fov), ReviewMarkerScale.range.lowerBound)
        XCTAssertEqual(ReviewMarkerScale.scale(distanceMeters: 500, viewportHeightPoints: 700, verticalFOVRadians: fov), ReviewMarkerScale.range.upperBound)
    }

    func testInvalidInputKeepsTheDesignSize() {
        XCTAssertEqual(ReviewMarkerScale.scale(distanceMeters: .nan, viewportHeightPoints: 700, verticalFOVRadians: fov), 1)
        XCTAssertEqual(ReviewMarkerScale.scale(distanceMeters: 5, viewportHeightPoints: 0, verticalFOVRadians: fov), 1)
        XCTAssertEqual(ReviewMarkerScale.scale(distanceMeters: 5, viewportHeightPoints: 700, verticalFOVRadians: 0), 1)
    }
}
