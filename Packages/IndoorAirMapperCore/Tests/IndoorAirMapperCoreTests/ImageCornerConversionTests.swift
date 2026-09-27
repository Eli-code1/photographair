import CoreGraphics
import XCTest
@testable import IndoorAirMapperCore

final class ImageCornerConversionTests: XCTestCase {
    func testVisionPointIsFlippedVertically() {
        let point = ImageCornerConversion.imagePoint(fromVision: CGPoint(x: 0.2, y: 0.9))
        XCTAssertEqual(point.x, 0.2, accuracy: 1e-9)
        XCTAssertEqual(point.y, 0.1, accuracy: 1e-9)
    }

    /// Vision's "top left" corner has the LARGER y (origin at the bottom). After conversion it
    /// must have the smaller y, so the corner order stays top left, top right, bottom right, bottom left.
    func testCandidateKeepsCornerRolesAndConfidence() throws {
        let candidate = try XCTUnwrap(ImageCornerConversion.candidate(
            visionTopLeft: CGPoint(x: 0.1, y: 0.8),
            visionTopRight: CGPoint(x: 0.4, y: 0.8),
            visionBottomRight: CGPoint(x: 0.4, y: 0.6),
            visionBottomLeft: CGPoint(x: 0.1, y: 0.6),
            confidence: 0.9
        ))
        XCTAssertEqual(candidate.topLeft.y, 0.2, accuracy: 1e-6)
        XCTAssertEqual(candidate.bottomLeft.y, 0.4, accuracy: 1e-6)
        XCTAssertEqual(candidate.topRight.x, 0.4, accuracy: 1e-6)
        XCTAssertEqual(candidate.visionConfidence, 0.9)
        XCTAssertNil(candidate.grilleScore)
        XCTAssertEqual(ImageCornerConversion.corners(of: candidate), [candidate.topLeft, candidate.topRight, candidate.bottomRight, candidate.bottomLeft])
    }

    func testNonFiniteCornerIsRejected() {
        XCTAssertNil(ImageCornerConversion.candidate(
            visionTopLeft: CGPoint(x: .nan, y: 0.8),
            visionTopRight: CGPoint(x: 0.4, y: 0.8),
            visionBottomRight: CGPoint(x: 0.4, y: 0.6),
            visionBottomLeft: CGPoint(x: 0.1, y: 0.6),
            confidence: 0.9
        ))
    }

    func testCornerFarOutsideTheImageIsRejected() {
        XCTAssertNil(ImageCornerConversion.candidate(
            visionTopLeft: CGPoint(x: 0.1, y: 1.8),
            visionTopRight: CGPoint(x: 0.4, y: 0.8),
            visionBottomRight: CGPoint(x: 0.4, y: 0.6),
            visionBottomLeft: CGPoint(x: 0.1, y: 0.6),
            confidence: 0.9
        ))
    }

    func testCenterOfAxisAlignedRectangleIsItsMiddle() throws {
        let candidate = HVACImageCandidate(
            topLeft: CGPoint(x: 0.1, y: 0.2), topRight: CGPoint(x: 0.5, y: 0.2),
            bottomRight: CGPoint(x: 0.5, y: 0.6), bottomLeft: CGPoint(x: 0.1, y: 0.6),
            visionConfidence: 1
        )
        let center = try XCTUnwrap(ImageCornerConversion.center(of: candidate))
        XCTAssertEqual(center.x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(center.y, 0.4, accuracy: 1e-9)
    }

    /// Under perspective the middle of a real rectangle is where its diagonals cross, not the
    /// mean of the corners. A trapezoid (a rectangle seen at a slant) shows the difference.
    func testCenterOfTrapezoidIsDiagonalIntersection() throws {
        let candidate = HVACImageCandidate(
            topLeft: CGPoint(x: 0.4, y: 0.0), topRight: CGPoint(x: 0.6, y: 0.0),
            bottomRight: CGPoint(x: 1.0, y: 1.0), bottomLeft: CGPoint(x: 0.0, y: 1.0),
            visionConfidence: 1
        )
        let center = try XCTUnwrap(ImageCornerConversion.center(of: candidate))
        XCTAssertEqual(center.x, 0.5, accuracy: 1e-9)
        // Diagonals (0.4 + 0.6t, t) and (0.6 - 0.6t, t) meet at t = 1/6. The corner mean would be y = 0.5.
        XCTAssertEqual(center.y, 1.0 / 6.0, accuracy: 1e-9)
    }

    func testCenterOfDegenerateQuadIsNil() {
        let point = CGPoint(x: 0.3, y: 0.3)
        let candidate = HVACImageCandidate(topLeft: point, topRight: point, bottomRight: point, bottomLeft: point, visionConfidence: 1)
        XCTAssertNil(ImageCornerConversion.center(of: candidate))
    }

    func testBoundingBoxIsNormalizedXYWidthHeight() {
        let candidate = HVACImageCandidate(
            topLeft: CGPoint(x: 0.1, y: 0.25), topRight: CGPoint(x: 0.5, y: 0.2),
            bottomRight: CGPoint(x: 0.55, y: 0.6), bottomLeft: CGPoint(x: 0.1, y: 0.65),
            visionConfidence: 1
        )
        let box = ImageCornerConversion.boundingBox(of: candidate)
        XCTAssertEqual(box.count, 4)
        XCTAssertEqual(box[0], 0.1, accuracy: 1e-9)
        XCTAssertEqual(box[1], 0.2, accuracy: 1e-9)
        XCTAssertEqual(box[2], 0.45, accuracy: 1e-9)
        XCTAssertEqual(box[3], 0.45, accuracy: 1e-9)
    }
}
