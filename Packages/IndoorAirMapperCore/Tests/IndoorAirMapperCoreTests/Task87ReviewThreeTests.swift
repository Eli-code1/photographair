import XCTest
import simd
@testable import IndoorAirMapperCore

/// The third review of task 87 (task-87-review-3.md), fixed on task 96's branch.
final class Task87ReviewThreeTests: XCTestCase {
    private func inCeiling(x: Float, z: Float = 0, width: Float, height: Float, grille: Double?, sightings: Int) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: x, y: 2.7, z: z), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: width, heightMeters: height, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    private func onWall(z: Float, sightings: Int) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: -2, y: 0.3, z: z), normal: CodableVector3(x: 1, y: 0, z: 0),
            widthMeters: 0.20, heightMeters: 0.12, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 0, y: 0, z: 1)
        )
    }

    // MARK: N1. Only what the list folded into a row is settled with it

    func testTheXOnATileNeverSettlesTheDiffuserTappedInsideIt() {
        let tile = inCeiling(x: 0, width: 0.6, height: 0.6, grille: nil, sightings: 40)
        let diffuser = inCeiling(x: 0, width: 0.3, height: 0.3, grille: nil, sightings: 20)
        XCTAssertEqual(HVACCandidateSelection.foldedInto(tile, among: [tile, diffuser], rules: nil, marked: [diffuser.id]).map(\.id), [],
                       "a tapped vent is always kept")
    }

    func testTwoRegistersThirtyCentimetersApartAreTwoRows() {
        let first = onWall(z: 0, sightings: 30)
        let second = onWall(z: 0.3, sightings: 20)
        let selection = HVACCandidateSelection.select([first, second], rules: nil)
        XCTAssertEqual(Set(selection.kept.map(\.id)), [first.id, second.id], "two rows")
        XCTAssertEqual(HVACCandidateSelection.foldedInto(first, among: [first, second], rules: nil).map(\.id), [])
        XCTAssertEqual(HVACCandidateSelection.foldedInto(second, among: [first, second], rules: nil).map(\.id), [])
    }

    func testEveryPartOfAFourPartRegisterIsSettledWithItsRow() throws {
        let parts = (0..<4).map { inCeiling(x: Float($0) * 0.15, width: 0.17, height: 0.07, grille: 0.64, sightings: 50 - $0) }
        let elsewhere = inCeiling(x: 2.5, width: 0.17, height: 0.07, grille: 0.64, sightings: 30)
        let all = parts + [elsewhere]
        let row = try XCTUnwrap(HVACCandidateSelection.select(all, rules: nil).kept.first { $0.id == parts[0].id })
        XCTAssertEqual(row.widthMeters, 0.62, accuracy: 0.005, "the row is the whole register")
        XCTAssertEqual(Set(HVACCandidateSelection.foldedInto(row, among: all, rules: nil).map(\.id)), Set(parts.dropFirst().map(\.id)))
    }

    // MARK: N2. A dealt-with spot whose own facing was never measured

    /// Review C's floor register, all center hits, its mean facing 48 degrees off up.
    private func centerHitRegister() -> HVACCandidate {
        let angle: Float = 48 * .pi / 180
        var candidate = HVACCandidate(
            center: CodableVector3(x: 1.5, y: 0.02, z: -1.2), normal: CodableVector3(x: sin(angle), y: cos(angle), z: 0),
            widthMeters: 0.3, heightMeters: 0.2, observationCount: 9, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 5, status: .stable
        )
        candidate.boxSource = .detectorPlane
        candidate.seenByDetector = 9
        candidate.centerHitSightings = 9
        return candidate
    }

    private func depthBox(at center: SIMD3<Float>, normal: SIMD3<Float> = SIMD3(0, 1, 0), timestamp: TimeInterval) -> HVACWorldObservation {
        var observation = HVACWorldObservation(
            center: center, normal: normal, widthMeters: 0.3, heightMeters: 0.2, planeFitErrorMeters: 0.004,
            visionConfidence: 0.9, timestamp: timestamp, widthDirection: SIMD3(1, 0, 0)
        )
        observation.source = .detector
        observation.boxSource = .detectorPlane
        observation.facingMeasuredByDepth = true
        return observation
    }

    func testADismissedRegisterWithAnUnmeasuredFacingKeepsItsDepthMeasuredSightingsAway() {
        let dismissed = centerHitRegister()
        XCTAssertNil(dismissed.trustedFacing, "its facing is the mean of center hits")
        var tracker = HVACCandidateTracker(suppressedSpots: [HVACResolvedSpot(candidate: dismissed)])
        for index in 0..<3 {
            tracker.ingest(depthBox(at: dismissed.center.simd + SIMD3(0.02 * Float(index), 0, 0), timestamp: TimeInterval(index)))
        }
        XCTAssertTrue(tracker.candidates.isEmpty, "the same register, measured flat on the floor, stays dismissed")
    }

    func testASavedVentsMeasuredFacingKeepsTheListsThirtyDegrees() {
        let spot = HVACResolvedSpot(center: SIMD3(1.5, 0.02, -1.2), normal: SIMD3(0, 1, 0), widthMeters: 0.3, heightMeters: 0.2)
        XCTAssertTrue(spot.facingIsMeasured)
        let angle: Float = 48 * .pi / 180
        let leaning = depthBox(at: SIMD3(1.5, 0.02, -1.2), normal: SIMD3(sin(angle), cos(angle), 0), timestamp: 0)
        XCTAssertFalse(spot.isSameThing(as: leaning), "both measured, 48 degrees apart: two things")
    }

    // MARK: N3. The wider limit only within the tracker's merge distance

    private func centerHit(at center: SIMD3<Float>) -> HVACWorldObservation {
        var observation = HVACWorldObservation(
            center: center, normal: simd_normalize(SIMD3(0.737, 0.674, 0.05)), widthMeters: 0.3, heightMeters: 0.2, planeFitErrorMeters: 0.004,
            visionConfidence: 0.9, timestamp: 0, widthDirection: SIMD3(0, 0, 1)
        )
        observation.source = .detector
        observation.boxSource = .detectorPlane
        return observation
    }

    func testAFloorRegisterBesideASavedLowWallGrilleIsNotHiddenBeyondTwentyCentimeters() {
        // A saved return low on the west wall, facing into the room.
        let grille = HVACResolvedSpot(center: SIMD3(-2, 0.25, 0), normal: SIMD3(1, 0, 0), widthMeters: 0.3, heightMeters: 0.2)
        // Review C's register's center hits lean 42 degrees from the wall's facing.
        XCTAssertFalse(grille.isSameThing(as: centerHit(at: SIMD3(-1.9, 0.05, 0.2))), "30 cm away: another vent")
        XCTAssertTrue(grille.isSameThing(as: centerHit(at: SIMD3(-1.95, 0.15, 0.1))), "within 20 cm: the tracker would have joined it")
    }

    // MARK: N4. A deleted vent lets go of the spots that were the same thing as it

    func testADeletedVentLetsGoOfItsTrackedSpotsNearItButNotOfAnotherThing() {
        let center = SIMD3<Float>(1.5, 0.02, -1.2)
        let angle: Float = 48 * .pi / 180
        let vent = HVACResolvedSpot(center: center, normal: SIMD3(0, 1, 0), widthMeters: 0.3, heightMeters: 0.2)
        // What Vent suppressed besides the vent's own spot: the tracked candidate's raw mean.
        let raw = HVACResolvedSpot(center: center + SIMD3(0.02, 0, 0), normal: SIMD3(sin(angle), cos(angle), 0), widthMeters: 0.31, heightMeters: 0.19,
                                   facingIsMeasured: false)
        // A long baseboard grille on the wall right there, rejected on its own.
        let other = HVACResolvedSpot(center: center + SIMD3(0, 0.03, 0), normal: SIMD3(1, 0, 0), widthMeters: 1.2, heightMeters: 0.08)
        var tracker = HVACCandidateTracker(suppressedSpots: [vent, raw, other])
        XCTAssertEqual(tracker.lift(vent), 2)
        XCTAssertNotNil(tracker.ingest(depthBox(at: center, timestamp: 0)), "the place is seen again")
    }

    // MARK: N5. A move to the opposite wall with the camera's slightly tilted facings keeps down as down

    func testAMoveBetweenOppositeWallsWithNoisyFacingsKeepsOutAndDown() {
        let old = simd_normalize(SIMD3<Float>(1, 0.03, 0))
        let new = simd_normalize(SIMD3<Float>(-1, -0.04, 0.005))
        let outAndDown = simd_normalize(SIMD3<Float>(1, -1, 0))
        let turned = AnnotationEditor.turned(outAndDown, from: old, to: new)
        XCTAssertLessThan(turned.y, -0.6, "still blowing down")
        XCTAssertLessThan(turned.x, -0.6, "and out of the new wall")
        // A turn of a quarter between walls whose facings lean 20 degrees keeps down too.
        let leaningOld = simd_normalize(SIMD3<Float>(cos(Float.pi / 9), sin(Float.pi / 9), 0))
        let leaningNew = simd_normalize(SIMD3<Float>(0, -sin(Float.pi / 9), cos(Float.pi / 9)))
        XCTAssertLessThan(AnnotationEditor.turned(outAndDown, from: leaningOld, to: leaningNew).y, -0.4)
        XCTAssertEqual(simd_dot(AnnotationEditor.turned(old, from: old, to: new), new), 1, accuracy: 1e-4, "the facing itself lands on the new one")
    }
}

/// Audit REV-17 (task 96): a door's state set from the stored log.
final class OpeningStateChangeTests: XCTestCase {
    func testTwoQuickTapsRecordOneChangeWithTheRightFrom() async throws {
        let store = InMemoryProjectStore()
        let project = try await store.createProject(ProjectDraft(name: "P", date: OpeningTestRooms.start))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let door = try AirflowTestRooms.verticalSurface(.door, center: SIMD3(0, 1, -2), width: 0.9, height: 2, yaw: 0, doorIsOpen: false)
        let editor = OpeningStateEditor(store: store, projectID: project.id, roomID: room.id)
        let now = OpeningTestRooms.start
        for _ in 0..<2 {
            try await editor.record(making: { OpeningStateChange.entries(setting: door, named: "Door 1", to: .open, room: nil, log: $0, at: now) })
        }
        try await editor.record(making: { OpeningStateChange.entries(setting: door, named: "Door 1", to: .partiallyOpen, room: nil, log: $0, at: now) })
        let entries = await editor.current.entries
        XCTAssertEqual(entries.count, 2, "the second tap on Open records nothing")
        XCTAssertEqual(entries.map(\.oldValue), [SurfaceOpeningState.closed.rawValue, SurfaceOpeningState.open.rawValue])
    }
}
