import XCTest
import simd
@testable import IndoorAirMapperCore

/// The labels of the side dial sit outside the wall lines, clear of every position's tap area,
/// for any wall direction and any label size (long names, the largest text sizes).
final class VentDialGeometryTests: XCTestCase {
    private typealias Geometry = VentDialGeometry

    private struct Box {
        var center: SIMD2<Float>
        var half: SIMD2<Float>
        func intersects(_ other: Box) -> Bool {
            abs(center.x - other.center.x) < half.x + other.half.x && abs(center.y - other.center.y) < half.y + other.half.y
        }
        func contains(_ point: SIMD2<Float>) -> Bool {
            abs(point.x - center.x) <= half.x && abs(point.y - center.y) <= half.y
        }
    }

    private let sizes: [SIMD2<Float>] = [SIMD2(30, 12), SIMD2(80, 16), SIMD2(200, 50), SIMD2(140, 180), SIMD2(420, 60)]

    private var positionBoxes: [Box] {
        VentDialPosition.allCases.map { Box(center: $0.dialPoint * Geometry.radius, half: SIMD2(repeating: Geometry.positionHitHalfSide)) }
    }

    func testLabelsNeverTouchAPositionOrAWallLine() {
        for degrees in stride(from: 0, to: 360, by: 5) {
            let angle = Float(degrees) * .pi / 180
            let direction = SIMD2<Float>(sin(angle), cos(angle))
            for size in sizes {
                let label = Box(center: Geometry.labelCenter(direction: direction, labelSize: size), half: size / 2)
                for box in positionBoxes {
                    XCTAssertFalse(label.intersects(box), "label \(size) at \(degrees) degrees covers a position")
                }
                let (start, end) = Geometry.wallLine(direction: direction)
                for step in 0...20 {
                    let point = start + (end - start) * Float(step) / 20
                    XCTAssertFalse(label.contains(point), "label \(size) at \(degrees) degrees covers its wall line")
                }
                XCTAssertFalse(label.contains(.zero))
            }
        }
    }

    func testWallLinesLieOutsideThePositionsAndAcrossTheirDirection() {
        let (start, end) = Geometry.wallLine(direction: SIMD2(1, 0))
        XCTAssertEqual(start.x, Geometry.wallDistance, accuracy: 1e-4)
        XCTAssertEqual(end.x, Geometry.wallDistance, accuracy: 1e-4)
        XCTAssertEqual(abs(start.y - end.y), 2 * Geometry.wallHalfLength, accuracy: 1e-4)
        XCTAssertGreaterThan(Geometry.wallDistance, Geometry.radius + Geometry.positionDotRadius)
    }

    func testSideLabelsGetTheRoomLeftBesideTheDial() {
        XCTAssertEqual(Geometry.labelMaximumWidth(direction: SIMD2(0, 1), availableWidth: 600), 600)
        let side = Geometry.labelMaximumWidth(direction: SIMD2(1, 0), availableWidth: 600)
        XCTAssertEqual(side, 300 - Geometry.labelClearance, accuracy: 1e-3)
        XCTAssertGreaterThanOrEqual(Geometry.labelMaximumWidth(direction: SIMD2(1, 0), availableWidth: 100), Geometry.labelMinimumWidth)
    }
}
