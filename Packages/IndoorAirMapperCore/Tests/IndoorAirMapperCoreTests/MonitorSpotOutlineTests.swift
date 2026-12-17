import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b96: a slowly moving dashed line around each good green patch. The owner (2026-11-08): "if you could have an
/// animated dashed line or something like around some good places via AR overlay that might be helpful." These tests
/// pin the outline of a patch's cells: one loop around the edge, each hole a loop of its own, as long as the cells'
/// perimeter.
final class MonitorSpotOutlineTests: XCTestCase {
    private typealias Cell = MonitorSpotOutline.Cell

    private func cells(_ list: [(Int, Int)]) -> Set<Cell> {
        Set(list.map { Cell(column: $0.0, row: $0.1) })
    }

    /// The sides of the cells that no other cell shares, counted the plain way.
    private func perimeter(_ cells: Set<Cell>) -> Int {
        cells.reduce(0) { total, cell in
            let neighbours = [(1, 0), (-1, 0), (0, 1), (0, -1)].filter { cells.contains(Cell(column: cell.column + $0.0, row: cell.row + $0.1)) }
            return total + 4 - neighbours.count
        }
    }

    private func length(_ loop: [SIMD2<Int>]) -> Int {
        loop.indices.reduce(0) { total, index in
            let a = loop[index]
            let b = loop[(index + 1) % loop.count]
            return total + abs(b.x - a.x) + abs(b.y - a.y)
        }
    }

    /// Twice the signed area: positive when the loop turns from column towards row (the cells' side), negative for a hole.
    private func twiceArea(_ loop: [SIMD2<Int>]) -> Int {
        loop.indices.reduce(0) { total, index in
            let a = loop[index]
            let b = loop[(index + 1) % loop.count]
            return total + a.x * b.y - b.x * a.y
        }
    }

    /// Every step of a loop goes along one grid line, and no corner is in the middle of a straight side.
    private func assertOnlyCorners(_ loop: [SIMD2<Int>], file: StaticString = #filePath, line: UInt = #line) {
        for index in loop.indices {
            let previous = loop[(index + loop.count - 1) % loop.count]
            let here = loop[index]
            let next = loop[(index + 1) % loop.count]
            let before = here &- previous
            let after = next &- here
            XCTAssertTrue(before.x == 0 || before.y == 0, "along a grid line", file: file, line: line)
            XCTAssertNotEqual(before, .zero, file: file, line: line)
            XCTAssertNotEqual(before.x * after.y - before.y * after.x, 0, "a corner at \(here)", file: file, line: line)
        }
    }

    func testOneCellIsOneSquareLoop() {
        let one = cells([(0, 0)])
        let loops = MonitorSpotOutline.loops(of: one)
        XCTAssertEqual(loops.count, 1)
        XCTAssertEqual(loops.first, [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
        XCTAssertEqual(length(loops[0]), 4)
        XCTAssertEqual(twiceArea(loops[0]), 2)
    }

    func testTwoCellsSharingASideAreOneLoopAroundBoth() {
        let two = cells([(3, 2), (4, 2)])
        let loops = MonitorSpotOutline.loops(of: two)
        XCTAssertEqual(loops.count, 1)
        XCTAssertEqual(loops.first, [SIMD2(3, 2), SIMD2(5, 2), SIMD2(5, 3), SIMD2(3, 3)])
        XCTAssertEqual(length(loops[0]), perimeter(two))
        XCTAssertEqual(length(loops[0]), 6)
        // Two cells touching only at a corner aren't joined (as the patches aren't): a loop each.
        let corner = cells([(0, 0), (1, 1)])
        let apart = MonitorSpotOutline.loops(of: corner)
        XCTAssertEqual(apart.count, 2)
        XCTAssertEqual(apart.map(length), [4, 4])
        XCTAssertTrue(apart.allSatisfy { twiceArea($0) == 2 })
    }

    func testAnLShapeFollowsItsRealOutlineNotItsBox() {
        // Three along the bottom row, two more up the first column.
        let shape = cells([(0, 0), (1, 0), (2, 0), (0, 1), (0, 2)])
        let loops = MonitorSpotOutline.loops(of: shape)
        XCTAssertEqual(loops.count, 1)
        let loop = loops[0]
        XCTAssertEqual(loop, [SIMD2(0, 0), SIMD2(3, 0), SIMD2(3, 1), SIMD2(1, 1), SIMD2(1, 3), SIMD2(0, 3)])
        assertOnlyCorners(loop)
        XCTAssertEqual(length(loop), perimeter(shape))
        XCTAssertEqual(length(loop), 12)
        XCTAssertEqual(twiceArea(loop), 2 * shape.count)
    }

    func testAHoleIsALoopOfItsOwnTurningTheOtherWay() {
        // A ring of eight cells around a missing middle.
        let ring = cells([(0, 0), (1, 0), (2, 0), (0, 1), (2, 1), (0, 2), (1, 2), (2, 2)])
        let loops = MonitorSpotOutline.loops(of: ring)
        XCTAssertEqual(loops.count, 2)
        let outer = try? XCTUnwrap(loops.first { twiceArea($0) > 0 })
        let hole = try? XCTUnwrap(loops.first { twiceArea($0) < 0 })
        XCTAssertEqual(outer.map(length), 12)
        XCTAssertEqual(outer.map(twiceArea), 18)
        XCTAssertEqual(hole.map(length), 4)
        XCTAssertEqual(hole.map(twiceArea), -2)
        XCTAssertEqual(Set(hole ?? []), [SIMD2(1, 1), SIMD2(2, 1), SIMD2(2, 2), SIMD2(1, 2)])
        loops.forEach { assertOnlyCorners($0) }
        XCTAssertEqual(loops.map(length).reduce(0, +), perimeter(ring))
        // The outer loop comes first.
        XCTAssertGreaterThan(twiceArea(loops[0]), 0)
    }

    /// A ragged patch: the loops together are always as long as the cells' perimeter, every step a grid side, and
    /// the cells' area is what the loops enclose.
    func testTheLoopsAreAsLongAsThePerimeterOfAnyCells() {
        var generator = SeededGenerator(seed: 135)  // seeded, so a failing patch comes back the same every run
        for _ in 0..<40 {
            var list: [(Int, Int)] = []
            for row in 0..<7 {
                for column in 0..<9 where Bool.random(using: &generator) { list.append((column, row)) }
            }
            let some = cells(list)
            let loops = MonitorSpotOutline.loops(of: some)
            XCTAssertEqual(loops.map(length).reduce(0, +), perimeter(some))
            XCTAssertEqual(loops.map(twiceArea).reduce(0, +), 2 * some.count)
            loops.forEach { assertOnlyCorners($0) }
        }
        XCTAssertTrue(MonitorSpotOutline.loops(of: []).isEmpty)
    }

    /// One drawn dash period a little over 14 cm, a dash of 8 cm and a gap of 6, 2 cm wide, moving one dash length a
    /// second. The fallback's ring is 15 cm across.
    func testTheDashSizesAndSpeed() {
        XCTAssertEqual(MonitorSpotOutline.widthMeters, 0.02)
        XCTAssertEqual(MonitorSpotOutline.dashMeters, 0.08)
        XCTAssertEqual(MonitorSpotOutline.gapMeters, 0.06)
        XCTAssertEqual(MonitorSpotOutline.speedMetersPerSecond, MonitorSpotOutline.dashMeters)
        XCTAssertEqual(MonitorSpotOutline.ringDiameterMeters, 0.15)
        // Just above the green fill, so the two never flicker into each other.
        XCTAssertGreaterThan(MonitorSpotOutline.liftMeters, MonitorPlacementSpots.drawingLiftMeters)
        XCTAssertLessThanOrEqual(MonitorSpotOutline.liftMeters, MonitorPlacementSpots.drawingLiftMeters + 0.005)
        // The offset moves the dashes forward one dash length (8 of a 14 cm period) in a second: the texture is read
        // that much farther back along the edge, and the offset wraps.
        let period = MonitorSpotOutline.dashMeters + MonitorSpotOutline.gapMeters
        let moved = MonitorSpotOutline.textureOffset(atSeconds: 1) - MonitorSpotOutline.textureOffset(atSeconds: 0)
        let wrapped = moved - moved.rounded(.down)
        XCTAssertEqual(wrapped, 1 - MonitorSpotOutline.dashMeters / period, accuracy: 1e-4)
        XCTAssertEqual(MonitorSpotOutline.periodMeters, period)
        for seconds: Double in [0, 0.5, 7.25, 3600.1, 259_200] {
            let offset = MonitorSpotOutline.textureOffset(atSeconds: seconds)
            XCTAssertTrue(offset >= 0 && offset < 1, "\(seconds) gives \(offset)")
        }
    }
}
