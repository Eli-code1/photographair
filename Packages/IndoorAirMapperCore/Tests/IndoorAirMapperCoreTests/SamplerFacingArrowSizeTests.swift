import XCTest
@testable import IndoorAirMapperCore

/// Task 147: the "Front" arrow of a sampler in the camera. Review in 3D draws it 80 cm long with 10 cm of shaft and a
/// 3 cm black border, so it reads in a whole room seen from above; the camera drew the same arrow on the owner's table,
/// where it was an orange slab filling the screen in front of an 11 cm Apollo. In the camera it fits the device.
final class SamplerFacingArrowSizeTests: XCTestCase {
    func testInReviewTheArrowKeepsItsRoomSize() {
        let review = SamplerFacingArrowSize.inReview(footprint: 0.12)
        XCTAssertEqual(review.length, 0.8)
        XCTAssertEqual(review.shaftWidth, 0.10)
        XCTAssertEqual(review.outlineWidth, 0.03)
        XCTAssertEqual(review.wordHeight, 0.16)
        XCTAssertEqual(review.start, 0.12 * 0.75 + 0.05, accuracy: 1e-6)
    }

    func testInTheCameraTheArrowFitsTheDevice() throws {
        for kind in [SamplerKind.apollo, .aerosolSense, .oota] {
            let description = try XCTUnwrap(SamplerCatalog.description(for: kind))
            let footprint = max(description.boundingSize.x, description.boundingSize.z)
            let size = SamplerFacingArrowSize.inTheCamera(for: description)
            let review = SamplerFacingArrowSize.inReview(footprint: footprint)
            XCTAssertLessThanOrEqual(size.length, max(1.3 * footprint, 0.15), kind.rawValue)
            XCTAssertLessThan(size.length, review.length / 1.5, kind.rawValue)
            XCTAssertLessThanOrEqual(size.shaftWidth, size.length / 4, kind.rawValue)
            XCTAssertLessThanOrEqual(size.outlineWidth, size.shaftWidth / 4, kind.rawValue)
            XCTAssertLessThanOrEqual(size.wordHeight, 0.06, kind.rawValue)
            // It starts just in front of the drawn device: the arrow's start is measured from the intake.
            let bounds = SamplerCatalog.boundingBox(of: description.parts)
            let front = bounds.max.z - description.intakePoint.z
            XCTAssertGreaterThan(size.start, front, kind.rawValue)
            XCTAssertLessThan(size.start, front + 0.05, kind.rawValue)
        }
        let apollo = SamplerFacingArrowSize.inTheCamera(for: try XCTUnwrap(SamplerCatalog.description(for: .apollo)))
        XCTAssertLessThan(apollo.length, 0.16, "about as long as the Apollo is wide")
        XCTAssertLessThan(apollo.wordHeight, 0.04)
    }
}
