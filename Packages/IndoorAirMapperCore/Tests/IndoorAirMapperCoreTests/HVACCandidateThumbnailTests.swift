import CoreGraphics
import XCTest
import simd
@testable import IndoorAirMapperCore

final class HVACCandidateThumbnailTests: XCTestCase {
    private func rectangle(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, confidence: Float = 0.9) -> HVACImageCandidate {
        HVACImageCandidate(
            topLeft: CGPoint(x: x, y: y), topRight: CGPoint(x: x + width, y: y),
            bottomRight: CGPoint(x: x + width, y: y + height), bottomLeft: CGPoint(x: x, y: y + height),
            visionConfidence: confidence
        )
    }

    // MARK: Crop geometry

    /// The box is expanded by 60 percent of its size on each side, and the rectangle's corners are
    /// expressed in the crop's own normalized coordinates.
    func testCropExpandsTheBoxAndMapsTheCorners() throws {
        let crop = try XCTUnwrap(HVACThumbnailGeometry.crop(for: rectangle(0.4, 0.4, 0.1, 0.1), imageWidth: 1000, imageHeight: 1000))
        XCTAssertEqual(crop.cropRect.minX, 0.34, accuracy: 1e-9)
        XCTAssertEqual(crop.cropRect.minY, 0.34, accuracy: 1e-9)
        XCTAssertEqual(crop.cropRect.width, 0.22, accuracy: 1e-9)
        XCTAssertEqual(crop.cropRect.height, 0.22, accuracy: 1e-9)
        XCTAssertEqual(crop.corners.count, 4)
        XCTAssertEqual(crop.corners[0].x, 0.06 / 0.22, accuracy: 1e-9)
        XCTAssertEqual(crop.corners[0].y, 0.06 / 0.22, accuracy: 1e-9)
        XCTAssertEqual(crop.corners[2].x, 0.16 / 0.22, accuracy: 1e-9)
        XCTAssertEqual(crop.corners[2].y, 0.16 / 0.22, accuracy: 1e-9)
        XCTAssertEqual(crop.outputWidth, 220)
        XCTAssertEqual(crop.outputHeight, 220)
    }

    /// At the image edge the expanded box is clamped, so the rectangle is no longer centered in it.
    func testCropAtTheImageEdgeIsClampedAndCornersFollow() throws {
        let crop = try XCTUnwrap(HVACThumbnailGeometry.crop(for: rectangle(0.0, 0.8, 0.2, 0.2), imageWidth: 1920, imageHeight: 1440))
        XCTAssertEqual(crop.cropRect.minX, 0, accuracy: 1e-9)
        XCTAssertEqual(crop.cropRect.maxX, 0.32, accuracy: 1e-9)
        XCTAssertEqual(crop.cropRect.minY, 0.68, accuracy: 1e-9)
        XCTAssertEqual(crop.cropRect.maxY, 1, accuracy: 1e-9)
        XCTAssertEqual(crop.corners[0].x, 0, accuracy: 1e-9)
        XCTAssertEqual(crop.corners[0].y, 0.12 / 0.32, accuracy: 1e-9)
        XCTAssertEqual(crop.corners[2].x, 0.2 / 0.32, accuracy: 1e-9)
        XCTAssertEqual(crop.corners[2].y, 1, accuracy: 1e-9)
        XCTAssertTrue(crop.corners.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
    }

    func testLongerSideIsScaledToAtMost480Pixels() throws {
        let crop = try XCTUnwrap(HVACThumbnailGeometry.crop(for: rectangle(0.2, 0.3, 0.4, 0.2), imageWidth: 1920, imageHeight: 1440))
        XCTAssertEqual(max(crop.outputWidth, crop.outputHeight), 480)
        let aspect = Double(crop.outputWidth) / Double(crop.outputHeight)
        let expected = Double(crop.cropRect.width * 1920) / Double(crop.cropRect.height * 1440)
        XCTAssertEqual(aspect, expected, accuracy: 0.01)
    }

    func testDegenerateRectangleHasNoCrop() {
        XCTAssertNil(HVACThumbnailGeometry.crop(for: rectangle(0.5, 0.5, 0, 0), imageWidth: 1920, imageHeight: 1440))
        XCTAssertNil(HVACThumbnailGeometry.crop(for: rectangle(0.5, 0.5, 0.1, 0.1), imageWidth: 0, imageHeight: 1440))
        XCTAssertNil(HVACThumbnailGeometry.crop(for: rectangle(.nan, 0.5, 0.1, 0.1), imageWidth: 1920, imageHeight: 1440))
    }

    // MARK: Orientation

    /// The captured image is in the sensor's landscape orientation: image right is camera +X, image
    /// top is camera +Y. The edge that points to world up decides how the picture is shown upright.
    func testOrientationFollowsWhichImageEdgePointsUp() {
        let up = SIMD3<Float>(0, 1, 0)
        let east = SIMD3<Float>(1, 0, 0)
        XCTAssertEqual(HVACThumbnailOrientation.upright(cameraRightInWorld: east, cameraUpInWorld: up), .up)
        XCTAssertEqual(HVACThumbnailOrientation.upright(cameraRightInWorld: up, cameraUpInWorld: -east), .rightEdgeUp)
        XCTAssertEqual(HVACThumbnailOrientation.upright(cameraRightInWorld: -east, cameraUpInWorld: -up), .down)
        XCTAssertEqual(HVACThumbnailOrientation.upright(cameraRightInWorld: -up, cameraUpInWorld: east), .leftEdgeUp)
        XCTAssertEqual(HVACThumbnailOrientation.up.displayRotationDegrees, 0)
        XCTAssertEqual(HVACThumbnailOrientation.rightEdgeUp.displayRotationDegrees, -90)
        XCTAssertEqual(HVACThumbnailOrientation.down.displayRotationDegrees, 180)
        XCTAssertEqual(HVACThumbnailOrientation.leftEdgeUp.displayRotationDegrees, 90)
    }

    // MARK: Document

    func testDocumentRoundTripsThumbnailInfo() throws {
        let roomID = UUID()
        var document = HVACCandidatesDocument.demo(roomID: roomID)
        let info = HVACCandidateThumbnailInfo(
            candidateID: document.candidates[0].id,
            corners: [HVACThumbnailPoint(x: 0.1, y: 0.2), HVACThumbnailPoint(x: 0.9, y: 0.2), HVACThumbnailPoint(x: 0.9, y: 0.8), HVACThumbnailPoint(x: 0.1, y: 0.8)],
            orientation: .rightEdgeUp,
            pixelWidth: 480,
            pixelHeight: 360,
            visionConfidence: 0.93
        )
        document.thumbnails = [info]
        let decoded = try HVACCandidatesDocument.decode(from: try JSONCoding.encoder().encode(document))
        XCTAssertEqual(decoded, document)
        XCTAssertEqual(decoded.thumbnail(for: document.candidates[0].id), info)
        XCTAssertNil(decoded.thumbnail(for: document.candidates[1].id))
    }

    /// Files written before thumbnails existed have no "thumbnails" key.
    func testOldDocumentWithoutThumbnailsDecodes() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sample-hvac-candidates", withExtension: "json", subdirectory: "Fixtures"))
        let document = try HVACCandidatesDocument.decode(from: Data(contentsOf: url))
        XCTAssertEqual(document.candidates.count, 3)
        XCTAssertEqual(document.thumbnails, [])
    }

    // MARK: Cache policy

    private func candidate(at center: SIMD3<Float>) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(x: 0, y: -1, z: 0), widthMeters: 0.6, heightMeters: 0.6,
            observationCount: 1, positionSpreadMeters: 0, meanPlaneFitErrorMeters: 0, firstSeen: 0, lastSeen: 0, status: .tracking
        )
    }

    /// One thumbnail per candidate, from the observation with the highest Vision confidence.
    func testBestThumbnailIsKeptAndReplacedOnlyByABetterOne() {
        let vent = candidate(at: SIMD3(0, 3, 0))
        var cache = HVACCandidateCropCache<String>()
        cache.storeBest("first", quality: 0.7, observationCenter: vent.center.simd, candidates: [vent])
        cache.storeBest("worse", quality: 0.65, observationCenter: vent.center.simd, candidates: [vent])
        XCTAssertEqual(cache.crop(for: vent.id), "first")
        cache.storeBest("better", quality: 0.9, observationCenter: vent.center.simd, candidates: [vent])
        XCTAssertEqual(cache.crop(for: vent.id), "better")
        XCTAssertEqual(cache.quality(for: vent.id), 0.9)
        XCTAssertEqual(cache.count, 1)
    }

    /// Pruned or capped-away candidates lose their thumbnail at once.
    func testThumbnailsOfCandidatesThatAreGoneAreDropped() {
        let kept = candidate(at: SIMD3(0, 3, 0))
        let gone = candidate(at: SIMD3(3, 3, 0))
        var cache = HVACCandidateCropCache<String>()
        cache.storeBest("a", quality: 0.8, observationCenter: kept.center.simd, candidates: [kept, gone])
        cache.storeBest("b", quality: 0.8, observationCenter: gone.center.simd, candidates: [kept, gone])
        cache.retainOnly(candidateIDs: [kept.id])
        XCTAssertEqual(cache.candidateIDs, [kept.id])
        XCTAssertEqual(cache.entries.map(\.crop), ["a"])
    }
}
