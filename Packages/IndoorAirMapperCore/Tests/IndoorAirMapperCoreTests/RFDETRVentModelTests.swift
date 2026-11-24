import XCTest
import CoreGraphics
@testable import IndoorAirMapperCore

/// Task 80: the new vent model (RF-DETR Nano, trained on upright pictures) gets the camera picture
/// turned upright and shrunk to its square input exactly the way it was trained: a plain bilinear
/// shrink without smoothing. The expected numbers come from PyTorch's own shrink
/// (`F.interpolate(..., mode="bilinear", align_corners=False, antialias=False)`) on the same
/// small picture, turned with `np.rot90(k=-turns)`.
final class RFDETRVentModelTests: XCTestCase {
    /// A 6 by 4 picture whose every pixel has its own color.
    private struct Grid: RFDETRPixelSource {
        let width = 6
        let height = 4
        func rgb(x: Int, y: Int) -> SIMD3<Float> {
            SIMD3(Float(x * 10 + y) / 100, Float(y * 7 + x * 3) / 100, Float((x * y) % 5) / 10)
        }
    }

    private let expected: [Int: [Float]] = [
        0: [0.05167, 0.25167, 0.45167, 0.065, 0.265, 0.465, 0.07833, 0.27833, 0.47833,
            0.02667, 0.08667, 0.14667, 0.12, 0.18, 0.24, 0.21333, 0.27333, 0.33333,
            0.00833, 0.04167, 0.03333, 0.075, 0.25, 0.175, 0.14167, 0.25, 0.10833],
        1: [0.07833, 0.065, 0.05167, 0.27833, 0.265, 0.25167, 0.47833, 0.465, 0.45167,
            0.21333, 0.12, 0.02667, 0.27333, 0.18, 0.08667, 0.33333, 0.24, 0.14667,
            0.14167, 0.075, 0.00833, 0.25, 0.25, 0.04167, 0.10833, 0.175, 0.03333],
        2: [0.47833, 0.27833, 0.07833, 0.465, 0.265, 0.065, 0.45167, 0.25167, 0.05167,
            0.33333, 0.27333, 0.21333, 0.24, 0.18, 0.12, 0.14667, 0.08667, 0.02667,
            0.10833, 0.25, 0.14167, 0.175, 0.25, 0.075, 0.03333, 0.04167, 0.00833],
        3: [0.45167, 0.465, 0.47833, 0.25167, 0.265, 0.27833, 0.05167, 0.065, 0.07833,
            0.14667, 0.24, 0.33333, 0.08667, 0.18, 0.27333, 0.02667, 0.12, 0.21333,
            0.03333, 0.175, 0.10833, 0.04167, 0.25, 0.25, 0.00833, 0.075, 0.14167],
    ]

    private func filled(turns: Int, normalize: Bool = false) -> [Float] {
        var out = [Float](repeating: -1, count: 3 * 3 * 3)
        out.withUnsafeMutableBufferPointer { RFDETRVentModel.fillInput($0, side: 3, source: Grid(), quarterTurns: turns, normalize: normalize) }
        return out
    }

    func testShrinkMatchesPyTorchForEveryQuarterTurn() {
        for turns in 0...3 {
            let got = filled(turns: turns)
            for (index, value) in expected[turns]!.enumerated() {
                XCTAssertEqual(got[index], value, accuracy: 1e-4, "turns \(turns) value \(index)")
            }
        }
    }

    func testNormalizationUsesTheModelsMeanAndSpread() {
        let plain = filled(turns: 0)
        let normalized = filled(turns: 0, normalize: true)
        for channel in 0..<3 {
            for index in 0..<9 {
                let value = plain[channel * 9 + index]
                let want = (value - RFDETRVentModel.mean[channel]) / RFDETRVentModel.spread[channel]
                XCTAssertEqual(normalized[channel * 9 + index], want, accuracy: 1e-5)
            }
        }
    }

    func testQuarterTurnsFollowTheUprightOrientation() {
        XCTAssertEqual(RFDETRVentModel.quarterTurns(for: .up), 0)
        XCTAssertEqual(RFDETRVentModel.quarterTurns(for: .leftEdgeUp), 1)
        XCTAssertEqual(RFDETRVentModel.quarterTurns(for: .down), 2)
        XCTAssertEqual(RFDETRVentModel.quarterTurns(for: .rightEdgeUp), 3)
    }

    func testDecodeKeepsQueriesAboveTheCutoffBestFirst() {
        let boxes: [Float] = [0.5, 0.5, 0.2, 0.1, 0.1, 0.1, 0.4, 0.4, 0.9, 0.9, 0.1, 0.1]
        let logits: [Float] = [-5, 2, 0, -1, -3, -3]
        let found = boxes.withUnsafeBufferPointer { b in
            logits.withUnsafeBufferPointer { l in
                RFDETRVentModel.decode(boxes: b, logits: l, queries: 3, classes: 2, minimumConfidence: 0.3)
            }
        }
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found[0].confidence, 1 / (1 + exp(-2)), accuracy: 1e-5)
        XCTAssertEqual(found[0].uprightRect.minX, 0.4, accuracy: 1e-5)
        XCTAssertEqual(found[0].uprightRect.minY, 0.45, accuracy: 1e-5)
        XCTAssertEqual(found[0].uprightRect.width, 0.2, accuracy: 1e-5)
        XCTAssertEqual(found[0].uprightRect.height, 0.1, accuracy: 1e-5)
        XCTAssertEqual(found[1].confidence, 0.5, accuracy: 1e-5)
        // a box hanging off the picture is clipped to it
        XCTAssertEqual(found[1].uprightRect.minX, 0, accuracy: 1e-5)
        XCTAssertEqual(found[1].uprightRect.width, 0.3, accuracy: 1e-5)
    }

    func testDecodeRefusesNonsense() {
        let boxes: [Float] = [.nan, 0.5, 0.2, 0.1, 0.5, 0.5, 0, 0.1]
        let logits: [Float] = [3, 3, 3, 3]
        let found = boxes.withUnsafeBufferPointer { b in
            logits.withUnsafeBufferPointer { l in
                RFDETRVentModel.decode(boxes: b, logits: l, queries: 2, classes: 2, minimumConfidence: 0.3)
            }
        }
        XCTAssertTrue(found.isEmpty)
    }

    /// The same rule the training set used to turn a sideways picture's boxes upright
    /// (make_dataset.py: x, y, w, h becomes 1 - y - h, x, h, w for one clockwise turn), undone.
    func testUprightBoxesGoBackToTheCameraPicture() {
        let sensor = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1)
        let afterOneTurn = CGRect(x: 1 - 0.2 - 0.1, y: 0.1, width: 0.1, height: 0.3)
        assertEqual(RFDETRVentModel.sensorRect(fromUpright: afterOneTurn, quarterTurns: 1), sensor)
        let afterTwoTurns = CGRect(x: 1 - 0.1 - 0.3, y: 1 - 0.2 - 0.1, width: 0.3, height: 0.1)
        assertEqual(RFDETRVentModel.sensorRect(fromUpright: afterTwoTurns, quarterTurns: 2), sensor)
        let afterThreeTurns = CGRect(x: 0.2, y: 1 - 0.1 - 0.3, width: 0.1, height: 0.3)
        assertEqual(RFDETRVentModel.sensorRect(fromUpright: afterThreeTurns, quarterTurns: 3), sensor)
        assertEqual(RFDETRVentModel.sensorRect(fromUpright: sensor, quarterTurns: 0), sensor)
    }

    func testCameraColorsBecomeRGB() {
        // full range, as ARKit's captured image is: gray stays gray, strong red chroma is red
        let luma: [UInt8] = [128, 128, 128, 128]
        let gray: [UInt8] = [128, 128]
        let red: [UInt8] = [128, 255]
        func color(_ chroma: [UInt8]) -> SIMD3<Float> {
            luma.withUnsafeBufferPointer { l in
                chroma.withUnsafeBufferPointer { c in
                    YCbCrBiPlanarSource(luma: l, lumaBytesPerRow: 2, chroma: c, chromaBytesPerRow: 2, width: 2, height: 2).rgb(x: 1, y: 1)
                }
            }
        }
        let g = color(gray)
        XCTAssertEqual(g.x, 128 / 255, accuracy: 1e-4)
        XCTAssertEqual(g.y, 128 / 255, accuracy: 1e-4)
        XCTAssertEqual(g.z, 128 / 255, accuracy: 1e-4)
        let r = color(red)
        XCTAssertEqual(r.x, 1, accuracy: 1e-4, "red is clipped to full")
        XCTAssertLessThan(r.y, g.y)
    }

    private func assertEqual(_ a: CGRect, _ b: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.minX, b.minX, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(a.minY, b.minY, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: 1e-9, file: file, line: line)
    }
}
