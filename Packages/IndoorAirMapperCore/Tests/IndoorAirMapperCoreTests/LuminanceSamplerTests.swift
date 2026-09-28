import CoreGraphics
import XCTest
@testable import IndoorAirMapperCore

final class LuminanceSamplerTests: XCTestCase {
    private let fullImage = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]

    /// A plane whose value at (x, y) is x + 10 * y, with `padding` unused bytes at the end of each row.
    private func gradientPlane(width: Int, height: Int, padding: Int) -> [UInt8] {
        var plane: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width { plane.append(UInt8(x + 10 * y)) }
            plane.append(contentsOf: Array(repeating: 255, count: padding))
        }
        return plane
    }

    func testSmallRegionIsSampledAtItsOwnResolution() throws {
        let plane = gradientPlane(width: 4, height: 3, padding: 2)
        let samples = try XCTUnwrap(LuminanceSampler.sample(plane: plane, width: 4, height: 3, bytesPerRow: 6, quadrilateral: fullImage))
        XCTAssertEqual(samples.width, 4)
        XCTAssertEqual(samples.height, 3)
        // Row stride padding (255) must never leak into the samples.
        XCTAssertEqual(samples.values, [0, 1, 2, 3, 10, 11, 12, 13, 20, 21, 22, 23])
    }

    func testLargeRegionIsDownsampledToAtMostSixtyFourPerSide() throws {
        let plane = [UInt8](repeating: 7, count: 1920 * 1440)
        let samples = try XCTUnwrap(LuminanceSampler.sample(plane: plane, width: 1920, height: 1440, bytesPerRow: 1920, quadrilateral: fullImage))
        XCTAssertEqual(samples.width, 64)
        XCTAssertEqual(samples.height, 64)
        XCTAssertEqual(samples.values.count, 64 * 64)
        XCTAssertTrue(samples.values.allSatisfy { $0 == 7 })
    }

    func testSubRegionReadsOnlyInsideTheQuadrilateral() throws {
        // Left half dark, right half bright. A quad over the right half sees only bright pixels.
        var plane: [UInt8] = []
        for _ in 0..<100 {
            plane.append(contentsOf: Array(repeating: 0, count: 50))
            plane.append(contentsOf: Array(repeating: 200, count: 50))
        }
        let rightHalf = [CGPoint(x: 0.55, y: 0.1), CGPoint(x: 0.95, y: 0.1), CGPoint(x: 0.95, y: 0.9), CGPoint(x: 0.55, y: 0.9)]
        let samples = try XCTUnwrap(LuminanceSampler.sample(plane: plane, width: 100, height: 100, bytesPerRow: 100, quadrilateral: rightHalf))
        XCTAssertTrue(samples.values.allSatisfy { $0 == 200 })
        XCTAssertEqual(samples.width, 40)
        XCTAssertEqual(samples.height, 64)
    }

    func testTooSmallRegionReturnsNil() {
        let plane = [UInt8](repeating: 0, count: 100 * 100)
        let tiny = [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.505, y: 0.5), CGPoint(x: 0.505, y: 0.505), CGPoint(x: 0.5, y: 0.505)]
        XCTAssertNil(LuminanceSampler.sample(plane: plane, width: 100, height: 100, bytesPerRow: 100, quadrilateral: tiny))
    }

    func testInconsistentBufferSizeReturnsNil() {
        let plane = [UInt8](repeating: 0, count: 10)
        XCTAssertNil(LuminanceSampler.sample(plane: plane, width: 4, height: 4, bytesPerRow: 4, quadrilateral: fullImage))
        XCTAssertNil(LuminanceSampler.sample(plane: plane, width: 4, height: 2, bytesPerRow: 3, quadrilateral: fullImage))
    }

    func testWrongCornerCountOrNonFiniteCornerReturnsNil() {
        let plane = [UInt8](repeating: 0, count: 100)
        XCTAssertNil(LuminanceSampler.sample(plane: plane, width: 10, height: 10, bytesPerRow: 10, quadrilateral: Array(fullImage.prefix(3))))
        var broken = fullImage
        broken[2] = CGPoint(x: CGFloat.infinity, y: 1)
        XCTAssertNil(LuminanceSampler.sample(plane: plane, width: 10, height: 10, bytesPerRow: 10, quadrilateral: broken))
    }

    /// The samples feed GrilleTextureAnalyzer directly. Stripes inside the quad must still look like stripes.
    func testStripedRegionStillScoresAsGrille() throws {
        var plane: [UInt8] = []
        for y in 0..<256 {
            for _ in 0..<256 { plane.append((y / 8) % 2 == 0 ? 30 : 220) }
        }
        let samples = try XCTUnwrap(LuminanceSampler.sample(plane: plane, width: 256, height: 256, bytesPerRow: 256, quadrilateral: fullImage))
        let stripes = GrilleTextureAnalyzer.score(luminance: samples.values, width: samples.width, height: samples.height)
        let flat = GrilleTextureAnalyzer.score(luminance: Array(repeating: 128, count: 64 * 64), width: 64, height: 64)
        XCTAssertGreaterThan(stripes, flat)
        XCTAssertGreaterThanOrEqual(stripes, 0.5)
    }

    func testQuadrilateralTouchingTheImageEdgeReadsTheEdgePixels() throws {
        let plane = gradientPlane(width: 10, height: 10, padding: 0)
        let rightEdge = [CGPoint(x: 0.8, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0.8, y: 1)]
        let samples = try XCTUnwrap(LuminanceSampler.sample(plane: plane, width: 10, height: 10, bytesPerRow: 10, quadrilateral: rightEdge))
        XCTAssertEqual(samples.width, 2)
        XCTAssertEqual(Set(samples.values.map { Int($0) % 10 }), [8, 9])
    }

    /// Finite but absurd corners must be refused, never converted to Int.
    func testHugeCornersReturnNil() {
        let plane = [UInt8](repeating: 0, count: 100)
        let huge = [CGPoint(x: 0, y: 0), CGPoint(x: 1e12, y: 0), CGPoint(x: 1e12, y: 1e12), CGPoint(x: 0, y: 1e12)]
        XCTAssertNil(LuminanceSampler.sample(plane: plane, width: 10, height: 10, bytesPerRow: 10, quadrilateral: huge))
        let negative = [CGPoint(x: -1e12, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        XCTAssertNil(LuminanceSampler.sample(plane: plane, width: 10, height: 10, bytesPerRow: 10, quadrilateral: negative))
    }
}
