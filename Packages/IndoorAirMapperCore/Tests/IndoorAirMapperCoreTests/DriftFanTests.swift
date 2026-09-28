import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 34b. Past the supply's air stream the general drift fans out through the room: several lines that take
/// different ways over the free floor, away from walls and furniture, and end at the outlets by their shares.
final class DriftFanTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    private func lines(_ detail: AirflowDetail) throws -> [AirflowStreamline] {
        let vents = try AlcoveTestRoom.vents()
        return try estimator.estimate(AirflowInput(
            geometry: try AlcoveTestRoom.geometry(),
            hvac: [vents.supply, vents.returnVent, vents.exhaust],
            settings: AirflowSettings(detail: detail),
            includeStreamlines: true
        )).streamlines
    }

    private func driftPoints(of line: AirflowStreamline) -> [SIMD3<Float>] {
        guard let start = line.driftStartIndex, start < line.points.count else { return [] }
        return line.points[start...].map(\.simd)
    }

    func testNormalDrawsAtLeastFourLinesAndMoreAtLeastSix() throws {
        XCTAssertGreaterThanOrEqual(try lines(.normal).count, 4)
        XCTAssertGreaterThanOrEqual(try lines(.more).count, 6)
        XCTAssertEqual(try lines(.less).count, 1)
    }

    /// Drift lines take their own ways: no drift part lies along another for more than a fifth of its points. The
    /// first and last 0.6 m of a drift are left out, since lines branch off together where an air stream ended and
    /// lines into one outlet must meet at it.
    func testNoTwoDriftLinesLieOnTopOfEachOther() throws {
        for detail in [AirflowDetail.normal, .more] {
            let drift = try lines(detail).map(AirflowPathwaySpread.driftPart)
            for (i, a) in drift.enumerated() where !a.isEmpty {
                for (j, b) in drift.enumerated() where i != j && !b.isEmpty {
                    let close = a.filter { AirflowPathwaySpread.distance(from: $0, to: b) < 0.15 }.count
                    XCTAssertLessThanOrEqual(Double(close) / Double(a.count), 0.2, "\(detail): drift of line \(i) lies along line \(j)")
                }
            }
        }
    }

    func testDriftKeepsAwayFromWallsWhereTheRoomAllows() throws {
        let vents = try AlcoveTestRoom.vents()
        let outlets = [vents.returnVent.transform.position, vents.exhaust.transform.position]
        for detail in [AirflowDetail.normal, .more] {
            // Leave out the alcove, a passage 1.2 m deep, and the last 0.6 m before an outlet, where the way must meet the wall.
            let points = try lines(detail).flatMap(driftPoints).filter { point in
                point.z > 0 && !outlets.contains { simd_distance($0, point) < 0.6 }
            }
            XCTAssertFalse(points.isEmpty, "\(detail)")
            let mean = points.map(AlcoveTestRoom.distanceToWalls).reduce(0, +) / Float(points.count)
            XCTAssertGreaterThanOrEqual(mean, 0.6, "\(detail): mean distance from the walls \(mean)")
        }
    }

    func testDriftPassesThroughTheMiddleOfTheRoom() throws {
        for detail in [AirflowDetail.normal, .more] {
            XCTAssertTrue(try lines(detail).contains { line in
                driftPoints(of: line).contains { simd_distance(SIMD2($0.x, $0.z), AlcoveTestRoom.mainRoomMiddle) <= 1.0 }
            }, "\(detail)")
        }
    }

    func testEveryLineEndsAtAnOutlet() throws {
        for detail in AirflowDetail.allCases {
            for line in try lines(detail) {
                XCTAssertEqual(line.termination, .reachedSink, "\(detail)")
            }
        }
    }

    func testTheSolidAirStreamIsDrawnOncePerThrowOnly() throws {
        // The fan is drift: the lines that branch off start where the air stream ends, as drift.
        let drawn = try lines(.more)
        let streams = drawn.filter { ($0.driftStartIndex ?? $0.points.count) > 0 }
        XCTAssertGreaterThanOrEqual(streams.count, 1)
        XCTAssertLessThan(streams.count, drawn.count)
    }
}
