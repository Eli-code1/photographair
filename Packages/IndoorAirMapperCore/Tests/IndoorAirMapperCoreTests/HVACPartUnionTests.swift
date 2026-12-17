import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 40: the groups of slats of one register lie in a row, in one plane, with the same height
/// and small gaps. The owner's register is about 0.32 by 0.06 m; its groups were measured 0.07 by 0.17 m.
final class HVACPartUnionTests: XCTestCase {
    private let up = SIMD3<Float>(0, 1, 0)
    private let along = SIMD3<Float>(1, 0, 0)

    private func part(_ x: Float, z: Float = 0, long: Float = 0.17, short: Float = 0.07, weight: Int = 40, axis: SIMD3<Float>? = nil) -> HVACRectanglePart {
        HVACRectanglePart(center: SIMD3(x, 0.01, z), normal: up, longAxis: axis ?? along, longSide: long, shortSide: short, weight: weight)
    }

    func testTwoGroupsOfSlatsInARowAreOneRegisterOfTheirUnion() throws {
        // Centers 0.15 m apart: the groups overlap by 2 cm, as the halves of one register do.
        let groups = HVACPartUnion.groups([part(0.425), part(0.575)])
        XCTAssertEqual(groups.count, 1)
        let register = try XCTUnwrap(groups.first.map { HVACPartUnion.union(of: $0.map { [part(0.425), part(0.575)][$0] }) })
        XCTAssertEqual(register.longSide, 0.32, accuracy: 0.005)
        XCTAssertEqual(register.shortSide, 0.07, accuracy: 0.011, "about 0.06 m")
        XCTAssertEqual(register.center.x, 0.5, accuracy: 0.005)
        XCTAssertEqual(register.weight, 80)
    }

    func testThreeGroupsWithSmallGapsAreOne() throws {
        let parts = [part(0.0, long: 0.10), part(0.14, long: 0.10), part(0.28, long: 0.10)]
        // Gaps of 4 cm.
        let groups = HVACPartUnion.groups(parts)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(HVACPartUnion.union(of: parts).longSide, 0.38, accuracy: 0.005)
    }

    func testAGapOfSixCentimetersOrMoreKeepsThemApart() {
        // Centers 0.24 m apart: a gap of 7 cm.
        XCTAssertEqual(HVACPartUnion.groups([part(0.0), part(0.24)]).count, 2)
    }

    func testShorterSidesThatDifferByMoreThanThirtyPercentAreNotOne() {
        XCTAssertEqual(HVACPartUnion.groups([part(0.0, short: 0.07), part(0.15, short: 0.10)]).count, 2)
        XCTAssertEqual(HVACPartUnion.groups([part(0.0, short: 0.07), part(0.15, short: 0.09)]).count, 1)
    }

    func testPartsSideBySideAreNotInOneLine() {
        // Two boards next to each other: offset across the long side.
        XCTAssertEqual(HVACPartUnion.groups([part(0.0), part(0.0, z: 0.08)]).count, 2)
        // Turned a quarter against each other.
        XCTAssertEqual(HVACPartUnion.groups([part(0.0), part(0.15, axis: SIMD3(0, 0, 1))]).count, 2)
    }

    func testAPartInsideTheWholeGivesTheWhole() {
        let whole = part(0.5, long: 0.32, short: 0.06)
        let group = part(0.43, long: 0.17, short: 0.065)
        XCTAssertEqual(HVACPartUnion.union(of: [whole, group]).longSide, 0.32, accuracy: 0.005)
    }

    /// In a different plane (a register and a shelf edge above it) nothing is joined.
    func testPartsInDifferentPlanesAreNotOne() {
        var raised = part(0.15)
        raised.center.y += 0.05
        XCTAssertEqual(HVACPartUnion.groups([part(0.0), raised]).count, 2)
    }

    // MARK: - The candidates of the list

    private func candidate(_ x: Float, long: Float = 0.17, short: Float = 0.07, sightings: Int = 40) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: x, y: 0.01, z: -1.3), normal: CodableVector3(x: 0, y: 1, z: 0),
            widthMeters: long, heightMeters: short, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.64, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    func testTwoCandidatesOfOneRegisterAreOneCandidateOfTheirUnion() throws {
        let left = candidate(0.425, sightings: 50)
        let right = candidate(0.575, sightings: 30)
        let selection = HVACCandidateSelection.select([left, right], geometry: nil)
        let register = try XCTUnwrap(selection.kept.first)
        XCTAssertEqual(selection.kept.count, 1)
        XCTAssertEqual(register.id, left.id, "the one seen more often stays")
        XCTAssertEqual(register.widthMeters, 0.32, accuracy: 0.005)
        XCTAssertEqual(register.heightMeters, 0.07, accuracy: 0.011)
        XCTAssertEqual(register.center.x, 0.5, accuracy: 0.005)
        // Task 55 (review B, minor 7): its own sightings, not those of both halves.
        XCTAssertEqual(register.observationCount, 50)
        XCTAssertEqual(selection.setAside, [HVACSetAsideCandidate(candidate: right, reason: .partOfAnother)])
    }

    // MARK: - The tracker

    private func sighting(_ x: Float, at time: TimeInterval) -> HVACWorldObservation {
        HVACWorldObservation(
            center: SIMD3(x, 0.01, -1.3), normal: up, widthMeters: 0.17, heightMeters: 0.07,
            planeFitErrorMeters: 0.005, visionConfidence: 0.9, grilleScore: 0.64, timestamp: time, widthDirection: along
        )
    }

    /// The owner's register as the old settings saw it: 80 sightings, each of one group of slats, never the
    /// whole. The groups are 0.15 m apart, so the tracker takes them for one thing.
    func testARegisterSeenOnlyAsItsGroupsOfSlatsIsTheSizeOfTheirUnion() throws {
        var tracker = HVACCandidateTracker()
        for index in 0..<80 {
            tracker.ingest(sighting(index.isMultiple(of: 2) ? 0.425 : 0.575, at: TimeInterval(index) * 0.5))
        }
        XCTAssertEqual(tracker.candidates.count, 1)
        let register = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(register.widthMeters, 0.32, accuracy: 0.01)
        XCTAssertEqual(register.heightMeters, 0.07, accuracy: 0.011)
        XCTAssertEqual(register.center.x, 0.5, accuracy: 0.01)
    }

    /// Seen always at one spot, a vent keeps its size: noise is not a second part.
    func testAVentSeenAtOneSpotWithSmallNoiseKeepsItsSize() throws {
        var tracker = HVACCandidateTracker()
        for index in 0..<40 {
            let jitter = Float(index % 5) * 0.005 - 0.01
            tracker.ingest(sighting(0.5 + jitter, at: TimeInterval(index)))
        }
        XCTAssertEqual(try XCTUnwrap(tracker.candidates.first).widthMeters, 0.17, accuracy: 0.005)
    }

    /// Task 55 (review B, I4): ARKit drift moves the center by 6 cm halfway through. Two spots that
    /// overlap by more than half a part are one part seen twice, not two parts in a row.
    func testAVentWhoseCenterDriftsKeepsItsSize() throws {
        var tracker = HVACCandidateTracker()
        for index in 0..<40 {
            tracker.ingest(sighting(index < 20 ? 0.5 : 0.56, at: TimeInterval(index)))
        }
        XCTAssertEqual(tracker.candidates.count, 1)
        XCTAssertEqual(try XCTUnwrap(tracker.candidates.first).widthMeters, 0.17, accuracy: 0.01)
    }

    func testPartsThatOverlapByMoreThanHalfAreOnePart() {
        XCTAssertTrue(HVACPartUnion.overlapsMostly(part(0.5), part(0.56)), "11 cm of 17 overlap")
        XCTAssertFalse(HVACPartUnion.overlapsMostly(part(0.425), part(0.575)), "the halves of a register overlap by 2 cm")
    }
}
