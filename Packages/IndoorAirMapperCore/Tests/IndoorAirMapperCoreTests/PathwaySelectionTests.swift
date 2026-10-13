import XCTest
import simd
@testable import IndoorAirMapperCore

/// When a vent is drawn with fewer pathways than were traced, the ones kept are the most telling: the longest
/// (task 50: reaching a return no longer counts, since no pathway is led to one). The notes about a vent come from what was traced,
/// before any is left out for readability.
final class PathwaySelectionTests: XCTestCase {
    private let estimator = QualitativeAirflowEstimator()
    private let id = UUID()

    private func line(_ termination: StreamlineTermination, length: Int) -> AirflowStreamline {
        AirflowStreamline(sourceHVACID: id, points: (0..<length).map { CodableVector3(x: Float($0) * 0.1, y: 1, z: Float(length)) }, termination: termination, kind: .supplyDischarge)
    }

    func testLessKeepsOneLinePerThrowTheMiddleOfItsFan() throws {
        let diffuser = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .fourWay)
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(3.9, 1.5, 0), surfaceNormal: SIMD3(-1, 0, 0))
        let input = AirflowInput(geometry: try AirflowTestRooms.standardRoom(), hvac: [diffuser, returnVent], settings: AirflowSettings(detail: .less), includeStreamlines: true)
        let result = StreamlineGenerator.pathways(input: input, estimator: estimator)
        let drawn = result.drawn.filter { $0.sourceHVACID == diffuser.id }
        XCTAssertEqual(drawn.count, 4, "one per throw")
        // Task 50: each is the middle line of its throw's fan, leaving along the throw itself. Task 74: a ceiling
        // jet's lines run level along the ceiling, so the throws are compared seen from above.
        let throwsOfVent = AirflowVents.dischargeDirections(for: diffuser).map { simd_normalize(SIMD3($0.x, 0, $0.z)) }
        for line in drawn {
            let leaving = simd_normalize(line.points[1].simd - line.points[0].simd)
            XCTAssertTrue(throwsOfVent.contains { simd_dot($0, leaving) > 0.9999 }, "\(leaving)")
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
