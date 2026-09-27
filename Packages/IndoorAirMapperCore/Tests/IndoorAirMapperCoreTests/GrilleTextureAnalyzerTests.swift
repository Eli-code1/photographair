import XCTest
@testable import IndoorAirMapperCore

final class GrilleTextureAnalyzerTests: XCTestCase {
    private let size = 64

    /// 4 pixel wide bands that alternate as the row index increases; each row itself is flat.
    private func horizontalStripes() -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: size * size)
        for row in 0..<size {
            let value: UInt8 = (row / 4) % 2 == 0 ? 0 : 255
            for column in 0..<size {
                pixels[row * size + column] = value
            }
        }
        return pixels
    }

    /// 4 pixel wide bands that alternate as the column index increases; each column itself is flat.
    private func verticalStripes() -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: size * size)
        for row in 0..<size {
            for column in 0..<size {
                let value: UInt8 = (column / 4) % 2 == 0 ? 0 : 255
                pixels[row * size + column] = value
            }
        }
        return pixels
    }

    private func flatGray() -> [UInt8] {
        [UInt8](repeating: 128, count: size * size)
    }

    private func seededNoise(seed: UInt64) -> [UInt8] {
        var generator = SeededGenerator(seed: seed)
        return (0..<(size * size)).map { _ in UInt8.random(in: 0...255, using: &generator) }
    }

    func testHorizontalStripesScoreHigh() {
        let score = GrilleTextureAnalyzer.score(luminance: horizontalStripes(), width: size, height: size)
        XCTAssertGreaterThanOrEqual(score, 0.6)
    }

    func testVerticalStripesScoreHigh() {
        let score = GrilleTextureAnalyzer.score(luminance: verticalStripes(), width: size, height: size)
        XCTAssertGreaterThanOrEqual(score, 0.6)
    }

    func testFlatGrayScoresLow() {
        let score = GrilleTextureAnalyzer.score(luminance: flatGray(), width: size, height: size)
        XCTAssertLessThanOrEqual(score, 0.1)
    }

    func testSeededRandomNoiseScoresBelowHalf() {
        let score = GrilleTextureAnalyzer.score(luminance: seededNoise(seed: 7), width: size, height: size)
        XCTAssertLessThan(score, 0.5)
    }

    func testEmptyArrayReturnsZero() {
        XCTAssertEqual(GrilleTextureAnalyzer.score(luminance: [], width: 0, height: 0), 0)
    }

    func testMismatchedDimensionsReturnZero() {
        let pixels = flatGray()
        XCTAssertEqual(GrilleTextureAnalyzer.score(luminance: pixels, width: size, height: size + 1), 0)
    }
}
