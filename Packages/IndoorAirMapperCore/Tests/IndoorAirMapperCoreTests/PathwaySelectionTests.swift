import XCTest
import simd
@testable import IndoorAirMapperCore

/// When a vent is drawn with fewer pathways than were traced, the ones kept are the most telling: a pathway
/// that reaches a return or exhaust first, then the longest. The notes about a vent come from what was traced,
/// before any is left out for readability.
final class PathwaySelectionTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()
    private let id = UUID()

    private func line(_ termination: StreamlineTermination, length: Int) -> AirflowStreamline {
        AirflowStreamline(sourceHVACID: id, points: (0..<length).map { CodableVector3(x: Float($0) * 0.1, y: 1, z: Float(length)) }, termination: termination, kind: .supplyDischarge)
    }

    func testRankingPutsAPathwayToASinkFirstThenTheLongest() {
        let short = line(.hitWall, length: 5)
        let long = line(.hitWall, length: 30)
        let toReturn = line(.reachedSink, length: 10)
        XCTAssertEqual(AirflowPathwaySelection.ranked([short, long, toReturn]), [toReturn, long, short])
    }

    func testLessKeepsOnePathwayPerThrowAndItIsTheBestOne() throws {
        let diffuser = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .fourWay)
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.9, 1.5, 0), surfaceNormal: SIMD3(-1, 0, 0))
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: [diffuser, returnVent], settings: AirflowSettings(detail: .less), includeStreamlines: true)
        let result = StreamlineGenerator.pathways(input: input, estimator: estimator)
        XCTAssertEqual(result.drawn.filter { $0.sourceHVACID == diffuser.id }.count, 4, "one per throw")
        XCTAssertGreaterThan(result.traced.count, result.drawn.count)
        // Each kept pathway is the best of the bundle traced for its throw: none on the same side ranks above it.
        func side(_ line: AirflowStreamline) -> SIMD3<Float> {
            let offset = line.points[0].simd - diffuser.transform.position
            return abs(offset.x) > abs(offset.z) ? SIMD3(offset.x > 0 ? 1 : -1, 0, 0) : SIMD3(0, 0, offset.z > 0 ? 1 : -1)
        }
        let drawnFromDiffuser = result.drawn.filter { $0.sourceHVACID == diffuser.id }
        XCTAssertEqual(Set(drawnFromDiffuser.map { "\(side($0))" }).count, 4, "one on each side")
        // The bundle as first traced comes first in `traced`; the drawn line is its best, with the drift led over
        // the free floor and rounded since task 34, so it is found again by its air stream, which stays as traced.
        let bundle = Array(result.traced.prefix(AirflowPathwaySeeds.supplySeeds(for: diffuser).count))
        for kept in drawnFromDiffuser {
            let stream = kept.points.prefix((kept.driftStartIndex ?? kept.points.count - 1) + 1)
            let original = try XCTUnwrap(bundle.first { $0.points.starts(with: stream) }, "the drawn line comes from the bundle")
            let rank = AirflowPathwaySelection.rank(original)
            let sameThrow = bundle.filter { side($0) == side(kept) }
            XCTAssertFalse(sameThrow.contains { AirflowPathwaySelection.rank($0) < rank })
        }
    }

    func testThinningKeepsEachVentsBestPathwayAndStaysUnderTheLimit() throws {
        var vents: [HVACAnnotation] = []
        for x in stride(from: Float(-3.5), through: 3.5, by: 1) {
            for z in [Float(-2), 2] {
                var vent = try AirflowTestRooms.vent(.supply, at: SIMD3(x, 3, z), pattern: .fourWay)
                vent.widthMeters = 1.2
                vent.heightMeters = 1.2
                vents.append(vent)
            }
        }
        let small = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .unknown)
        vents.append(small)
        vents.append(try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.9, 1.5, 0), surfaceNormal: SIMD3(-1, 0, 0)))
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: vents, settings: AirflowSettings(detail: .normal), includeStreamlines: true)
        let result = StreamlineGenerator.pathways(input: input, estimator: estimator)
        XCTAssertGreaterThan(result.traced.count, AirflowConstants.maximumPathwaysPerRoom)
        XCTAssertLessThanOrEqual(result.drawn.count, AirflowConstants.maximumPathwaysPerRoom)
        // Thinning never takes every line of a vent (the best-first rule itself is tested on thinned(_:toAtMost:)).
        for vent in vents where vent.type == .supply && result.traced.contains(where: { $0.sourceHVACID == vent.id }) {
            XCTAssertTrue(result.drawn.contains { $0.sourceHVACID == vent.id }, "a vent keeps at least its best line")
        }
    }

    func testNotesComeFromTracedPathwaysNotFromWhatIsDrawn() throws {
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .downward)
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: [supply], includeStreamlines: true)
        let traced = StreamlineGenerator.pathways(input: input, estimator: estimator).traced
        XCTAssertFalse(traced.isEmpty)
        // Even if nothing of it were drawn, a supply that got pathways is not "blocked".
        XCTAssertNil(AirflowVentPlacement.notes(input: input, moved: [], traced: traced))
        XCTAssertEqual(AirflowVentPlacement.notes(input: input, moved: [], traced: [])?.map(\.kind), [.noPathwayBlocked])
    }
}
