import XCTest
import simd
@testable import IndoorAirMapperCore

/// Field report: in a small room three pathways of one supply started within 20 cm of each other, ended at
/// the same return, and lay on top of each other so they read as one. A bundle must spread visibly, and
/// where the field gives it no room to spread it draws fewer pathways, never copies.
final class BundleSpreadTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()

    /// Share of `line`'s points closer than the separation to `other`.
    private func overlapShare(_ line: AirflowStreamline, _ other: AirflowStreamline) -> Double {
        let close = line.points.filter { point in
            AirflowPathwaySpread.distance(from: point.simd, to: other.points.map(\.simd)) < AirflowConstants.bundleMinimumSeparationMeters
        }
        return Double(close.count) / Double(max(line.points.count, 1))
    }

    private func assertSpread(_ lines: [AirflowStreamline], file: StaticString = #filePath, line: UInt = #line) {
        for (index, later) in lines.enumerated() {
            for earlier in lines[..<index] where earlier.sourceHVACID == later.sourceHVACID && earlier.kind == later.kind {
                XCTAssertLessThanOrEqual(overlapShare(later, earlier), AirflowConstants.bundleOverlapShareLimit, "two pathways of one vent lie on top of each other", file: file, line: line)
            }
        }
    }

    func testSupplyCloseToAReturnOnTheSameWallDrawsNoCopies() throws {
        // A small grille, and a detected vent with no known pattern or size, whose bundle starts at one point.
        var grille = try AirflowTestRooms.vent(.supply, at: SIMD3(-4, 1.5, -0.75), pattern: .linear, surfaceNormal: SIMD3(1, 0, 0))
        grille.widthMeters = 0.3
        grille.heightMeters = 0.15
        var detected = try AirflowTestRooms.vent(.supply, at: SIMD3(-4, 1.5, -0.75), pattern: .unknown, surfaceNormal: SIMD3(1, 0, 0))
        detected.widthMeters = nil
        detected.heightMeters = nil
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(-4, 1.5, 0.75), surfaceNormal: SIMD3(1, 0, 0))
        for (supply, detail) in [(grille, AirflowDetail.normal), (grille, .more), (detected, .normal), (detected, .more)] {
            let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: [supply, returnVent], settings: AirflowSettings(detail: detail), includeStreamlines: true)
            let lines = StreamlineGenerator.streamlines(input: input, estimator: estimator)
            let fromSupply = lines.filter { $0.sourceHVACID == supply.id }
            XCTAssertFalse(fromSupply.isEmpty, "\(detail)")
            // Since task 34b the drift fans out, so a vent may draw more lines than its bundle, but never copies.
            let fanLines = detail == .more ? AirflowConstants.driftLinesPerSupplyMore : AirflowConstants.driftLinesPerSupplyNormal
            XCTAssertLessThanOrEqual(fromSupply.count, max(AirflowPathwaySeeds.pathwayCount(for: supply), fanLines), "\(detail)")
            assertSpread(lines)
        }
    }

    func testEveryBundleInTheClassroomIsSpread() throws {
        for detail in AirflowDetail.allCases {
            var input = try AirflowTestRooms.classroomInput()
            input.settings.detail = detail
            assertSpread(StreamlineGenerator.streamlines(input: input, estimator: estimator))
        }
    }

    func testDistanceToAPolylineUsesItsSegments() {
        let line: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0)]
        XCTAssertEqual(AirflowPathwaySpread.distance(from: SIMD3(0.5, 0.1, 0), to: line), 0.1, accuracy: 1e-6)
        XCTAssertEqual(AirflowPathwaySpread.distance(from: SIMD3(2, 0, 0), to: line), 1, accuracy: 1e-6)
        XCTAssertEqual(AirflowPathwaySpread.distance(from: SIMD3(0.3, 0.2, 0), to: [SIMD3(0.3, 0, 0)]), 0.2, accuracy: 1e-6)
        XCTAssertEqual(AirflowPathwaySpread.distance(from: SIMD3(0, 0, 0), to: []), .infinity)
    }

    func testSpreadKeepsTheFirstOfTwoCopiesAndAnyDistinctPathway() {
        let id = UUID()
        func line(_ z: Float) -> AirflowStreamline {
            AirflowStreamline(sourceHVACID: id, points: (0..<20).map { CodableVector3(x: Float($0) * 0.1, y: 1, z: z) }, termination: .hitWall, kind: .supplyDischarge)
        }
        let other = AirflowStreamline(sourceHVACID: UUID(), points: line(0).points, termination: .hitWall, kind: .supplyDischarge)
        let kept = AirflowPathwaySpread.spread([line(0), line(0.05), line(0.5), other])
        XCTAssertEqual(kept, [line(0), line(0.5), other], "a copy of another vent's pathway is that vent's own business")
    }
}
