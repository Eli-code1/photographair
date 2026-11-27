import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 115's review: quick taps on a brought-up outline only keep it (M1), a brought-up outline is never left out of
/// the drawing (S2), the tracker holds it (S3), windows and doors aren't brought up when nothing can tell them yet (S4),
/// the pool's own rules (S5), and a tap beside a brought-up outline counts as a tap on it (minor 8).
final class ScanBroughtUpOutlinesTests: XCTestCase {
    private let id = UUID()

    func testQuickTapsOnABroughtUpOutlineOnlyKeepIt() {
        for count in [4, 5, 8] {
            var outlines = ScanBroughtUpOutlines()
            // Taps 1 and 2 brought it up at 10.0 s; every later tap lands on its outline.
            outlines.bringUp(id, at: 10)
            var marked: [UUID] = []
            for tap in 3...count {
                marked = outlines.tap(on: id, marked: marked, at: 10 + Double(tap - 2) * 0.4)
                XCTAssertEqual(marked, [id], "tap \(tap) of \(count) keeps it")
            }
        }
    }

    func testTheCheckStillTakesTheMarkBack() {
        var outlines = ScanBroughtUpOutlines()
        outlines.bringUp(id, at: 10)
        let marked = outlines.tap(on: id, marked: [], at: 10.5)
        XCTAssertEqual(marked, [id])
        XCTAssertEqual(ScanBroughtUpOutlines.takeBack(id, marked: marked), [])
    }

    func testASlowTapTogglesAsOnAnyOutline() {
        var outlines = ScanBroughtUpOutlines()
        outlines.bringUp(id, at: 10)
        let marked = outlines.tap(on: id, marked: [], at: 10.5)
        let later = outlines.tap(on: id, marked: marked, at: 10.5 + ScanTapBringUpConstants.withinSeconds + 0.1)
        XCTAssertEqual(later, [], "a tap after a pause takes the mark back, as on any outline")
        // The quick window runs from the last tap, so a tap right after keeps it again.
        XCTAssertEqual(outlines.tap(on: id, marked: later, at: 14.0), [id])
    }

    func testAnOutlineThatWasNotBroughtUpTogglesAsBefore() {
        var outlines = ScanBroughtUpOutlines()
        let other = UUID()
        XCTAssertEqual(outlines.tap(on: other, marked: [], at: 1), [other])
        XCTAssertEqual(outlines.tap(on: other, marked: [other], at: 1.2), [], "a second tap takes the mark back")
    }

    func testForgetLetsGo() {
        var outlines = ScanBroughtUpOutlines()
        outlines.bringUp(id, at: 1)
        XCTAssertEqual(outlines.ids, [id])
        outlines.forget(id)
        XCTAssertTrue(outlines.ids.isEmpty)
        XCTAssertEqual(outlines.tap(on: id, marked: [id], at: 1.5), [], "an ordinary outline again")
    }
}

final class ScanTapBesideABroughtUpOutlineTests: XCTestCase {
    private func highlight(_ x: Float, _ y: Float, side: Float = 40, id: UUID = UUID()) -> VentHighlight {
        let corners = [SIMD2(x, y), SIMD2(x + side, y), SIMD2(x + side, y + side), SIMD2(x, y + side)]
        return VentHighlight(candidateID: id, screenCorners: corners, center: corners.reduce(SIMD2(0, 0), +) / 4, isMarked: false, style: .likely)
    }

    private func option(_ x: Float, _ y: Float, side: Float = 40) -> ScanTapOption {
        let corners = [SIMD2(x, y), SIMD2(x + side, y), SIMD2(x + side, y + side), SIMD2(x, y + side)]
        return ScanTapOption(candidateID: UUID(), screenCorners: corners, screenCenter: corners.reduce(SIMD2(0, 0), +) / 4,
                             roomCenter: SIMD3(0, 0, 0), seenByVentModel: 0, sightings: 3)
    }

    func testATapJustBesideAFreshlyBroughtUpOutlineIsATapOnIt() {
        let up = highlight(100, 100)
        let other = highlight(300, 300)
        let beside = SIMD2<Float>(150, 120)
        XCTAssertEqual(ScanTapBringUpRule.haloTap(at: beside, among: [up, other], quick: [up.candidateID], options: []), up.candidateID)
        XCTAssertNil(ScanTapBringUpRule.haloTap(at: SIMD2(310, 290), among: [up, other], quick: [up.candidateID], options: []),
                     "only a brought-up outline takes a tap beside it")
        XCTAssertNil(ScanTapBringUpRule.haloTap(at: SIMD2(140 + ScanTapBringUpConstants.reachPoints + 3, 120), among: [up], quick: [up.candidateID], options: []))
    }

    func testTheHaloGoesOnceTheQuickTimeIsOver() {
        let up = highlight(100, 100)
        XCTAssertNil(ScanTapBringUpRule.haloTap(at: SIMD2(150, 120), among: [up], quick: [], options: []), "not quick any more")
    }

    func testTheHaloNeverHidesASecondVentUnderTheFinger() {
        let up = highlight(100, 100)
        let second = option(145, 100)
        XCTAssertNil(ScanTapBringUpRule.haloTap(at: SIMD2(150, 120), among: [up], quick: [up.candidateID], options: [second]),
                     "the tap is on another hidden vent: it goes to the rule that brings that one up")
    }

    func testAHaloTapOnlyKeeps() {
        let id = UUID()
        var outlines = ScanBroughtUpOutlines()
        outlines.bringUp(id, at: 10)
        XCTAssertEqual(outlines.keep(id, marked: [], at: 10.5), [id])
        XCTAssertEqual(outlines.keep(id, marked: [id], at: 10.9), [id], "never takes the mark back")
    }
}

/// Review 2, finding 2: on a small far outline the badge's 44 point hit circle covers its middle, so quick taps would
/// land on the X or the check. While a brought-up outline is quick, its badge takes no taps.
final class ScanBroughtUpBadgeTests: XCTestCase {
    func testTheBadgeOfASmallBroughtUpOutlineTakesNoTapsWhileItIsQuick() throws {
        let id = UUID()
        let corners: [SIMD2<Float>] = [SIMD2(400, 400), SIMD2(430, 400), SIMD2(430, 430), SIMD2(400, 430)]
        let outline = VentHighlight(candidateID: id, screenCorners: corners, center: SIMD2(415, 415), isMarked: false, style: .likely)
        let safe = VentHighlightBadgeLayout.SafeArea(minimum: SIMD2(0, 0), maximum: SIMD2(1000, 1000))
        let badge = try XCTUnwrap(VentHighlightBadgeLayout.center(of: outline, in: safe))
        XCTAssertLessThanOrEqual(simd_distance(badge, outline.center), VentHighlightBadgeLayout.hitDiameter / 2,
                                 "the hazard: the badge's hit circle covers a 30 point outline's middle")
        var outlines = ScanBroughtUpOutlines()
        outlines.bringUp(id, at: 10)
        XCTAssertFalse(outlines.badgeTakesTaps(id, at: 11), "quick: the tap goes to the outline")
        XCTAssertEqual(outlines.quickIDs(at: 11), [id])
        // Such a tap on the badge's spot reaches the outline or its halo, and keeps.
        XCTAssertEqual(ScanTapBringUpRule.haloTap(at: badge, among: [outline], quick: outlines.quickIDs(at: 11), options: []), id)
        XCTAssertEqual(outlines.keep(id, marked: [], at: 11), [id])
        XCTAssertTrue(outlines.badgeTakesTaps(id, at: 11 + ScanTapBringUpConstants.withinSeconds + 0.1), "after that as before")
        XCTAssertTrue(outlines.badgeTakesTaps(UUID(), at: 11), "any other outline as before")
    }
}

final class ScanTapBringUpPriorityTests: XCTestCase {
    private let camera = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))

    private func candidate(_ x: Float, _ z: Float, width: Float = 0.3, height: Float = 0.3) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: x, y: 2.7, z: z), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: width, heightMeters: height, observationCount: 20, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 1, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    func testABroughtUpOutlineIsDrawnBesideSixSureOnesNearerTheMiddle() {
        let sure = [candidate(0, 0), candidate(0.5, 0), candidate(-0.5, 0), candidate(0, 0.5), candidate(0, -0.5), candidate(0.5, 0.5)]
        let far = candidate(-0.9, -1.1)
        let shown = VentHighlightPlanner.scanHighlights(
            candidates: sure + [far], isSure: { $0.id != far.id }, level: { _ in .high }, camera: camera, marked: [], broughtUp: [far.id]
        )
        XCTAssertEqual(shown.count, VentHighlightPlanner.maximumShown)
        XCTAssertTrue(shown.contains { $0.candidateID == far.id }, "never left out by the cap")
        // The distance cut of the plain planner keeps it too.
        let plain = VentHighlightPlanner.highlights(candidates: sure + [far], camera: camera, marked: [], broughtUp: [far.id])
        XCTAssertTrue(plain.contains { $0.candidateID == far.id })
    }

    func testAMarkedOutlineIsNotCutByABroughtUpOne() {
        let sure = [candidate(0, 0), candidate(0.5, 0), candidate(-0.5, 0), candidate(0, 0.5), candidate(0, -0.5)]
        let marked = candidate(0.9, 1.1), up = candidate(-0.9, -1.1)
        let shown = VentHighlightPlanner.scanHighlights(
            candidates: sure + [marked, up], isSure: { c in sure.contains { $0.id == c.id } }, level: { _ in .high }, camera: camera,
            marked: [marked.id], broughtUp: [up.id]
        )
        XCTAssertEqual(shown.count, VentHighlightPlanner.maximumShown)
        XCTAssertTrue(shown.contains { $0.candidateID == marked.id }, "a marked one stays drawn, so its mark can be taken back")
        XCTAssertTrue(shown.contains { $0.candidateID == up.id })
    }

    func testABroughtUpCandidateThatBecameSureKeepsItsPlace() {
        let others = [candidate(0, 0), candidate(0.5, 0), candidate(-0.5, 0), candidate(0, 0.5), candidate(0, -0.5), candidate(0.5, 0.5)]
        let up = candidate(-0.9, -1.1)
        let shown = VentHighlightPlanner.scanHighlights(
            candidates: others + [up], isSure: { _ in true }, level: { _ in .high }, camera: camera, marked: [], broughtUp: [up.id]
        )
        XCTAssertTrue(shown.contains { $0.candidateID == up.id })
    }

    func testABroughtUpOutlineWinsOverABiggerOrSureOneOnTheSameSpot() {
        let small = candidate(0.1, 0.1, width: 0.2, height: 0.2)
        let big = candidate(0.1, 0.1, width: 0.6, height: 0.6)
        let shown = VentHighlightPlanner.scanHighlights(
            candidates: [big, small], isSure: { $0.id == big.id }, level: { _ in .high }, camera: camera, marked: [], broughtUp: [small.id]
        )
        XCTAssertEqual(shown.map(\.candidateID), [small.id], "the one the person asked for stays")
    }
}

final class HVACCandidateTrackerHoldTests: XCTestCase {
    private func observation(_ center: SIMD3<Float>, at time: TimeInterval) -> HVACWorldObservation {
        HVACWorldObservation(
            center: center, normal: SIMD3(0, -1, 0), widthMeters: 0.4, heightMeters: 0.3, planeFitErrorMeters: 0.005,
            visionConfidence: 0.9, grilleScore: nil, timestamp: time
        )
    }

    func testAHeldCandidateIsKeptPastTheStaleTimeAndTheCapWithoutBecomingStable() throws {
        var tracker = HVACCandidateTracker()
        let id = try XCTUnwrap(tracker.ingest(observation(SIMD3(0, 2.7, 0), at: 0)))
        XCTAssertTrue(tracker.hold(candidateID: id))
        tracker.pruneStale(now: HVACDetectionConstants.staleCandidateSeconds + 30)
        XCTAssertEqual(tracker.candidates.map(\.id), [id], "held past the stale time")
        for index in 0..<(HVACDetectionConstants.maximumTrackingCandidates + 10) {
            tracker.ingest(observation(SIMD3(Float(index) * 2 + 5, 2.7, 0), at: 50 + Double(index)))
        }
        XCTAssertTrue(tracker.candidates.contains { $0.id == id }, "held past the cap")
        XCTAssertEqual(tracker.candidates.first { $0.id == id }?.status, .tracking, "held, not stable: not offered unless kept")
        tracker.releaseHolds()
        tracker.pruneStale(now: 1_000)
        XCTAssertFalse(tracker.candidates.contains { $0.id == id }, "let go once the capture ends")
        XCTAssertFalse(tracker.hold(candidateID: UUID()), "an unknown id")
    }
}

final class HVACHiddenCandidatePoolTests: XCTestCase {
    private func candidate(_ center: SIMD3<Float>, normal: SIMD3<Float>, model: Int = 0, status: HVACCandidateStatus = .tracking) -> HVACCandidate {
        var c = HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(normal),
            widthMeters: 0.4, heightMeters: 0.3, observationCount: 5, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 1, status: status
        )
        c.seenByDetector = model
        return c
    }

    private func window() throws -> RoomSurface {
        try AirflowTestRooms.verticalSurface(.window, center: SIMD3(0, 1.5, -1.5), width: 1.0, height: 1.0, yaw: 0)
    }

    private func door() throws -> RoomSurface {
        try AirflowTestRooms.verticalSurface(.door, center: SIMD3(-2, 1.0, 0), width: 0.8, height: 2.0, yaw: .pi / 2)
    }

    private func pool(
        carried: [HVACCandidate] = [], tracked: [HVACCandidate], dismissed: Set<UUID> = [], outlined: [HVACCandidate] = [],
        ventSpots: [HVACResolvedSpot] = [], rules: HVACCandidateRoomRules? = nil, liveOpenings: [RoomSurface]? = nil,
        broughtUp: Set<UUID> = [], only: Set<UUID>? = nil
    ) -> [UUID] {
        HVACHiddenCandidatePool.candidates(
            carried: carried, tracked: tracked, dismissed: dismissed, outlined: outlined, ventSpots: ventSpots,
            rules: rules, liveOpenings: liveOpenings, broughtUp: broughtUp, only: only
        ).map(\.id)
    }

    func testDismissedOutlinedAndSavedVentsStayOut() {
        let wallVent = candidate(SIMD3(1, 2.2, -1.49), normal: SIMD3(0, 0, 1), model: 1)
        let dismissed = candidate(SIMD3(-1, 2.2, -1.49), normal: SIMD3(0, 0, 1), model: 1)
        let outlined = candidate(SIMD3(1.9, 2.2, 0.5), normal: SIMD3(-1, 0, 0), model: 1)
        let saved = candidate(SIMD3(0, 2.5, 0), normal: SIMD3(0, -1, 0), model: 1)
        let carried = candidate(SIMD3(0.5, 2.5, 0.8), normal: SIMD3(0, -1, 0), model: 1, status: .stable)
        let ids = pool(
            carried: [carried], tracked: [wallVent, dismissed, outlined, saved], dismissed: [dismissed.id], outlined: [outlined],
            ventSpots: [HVACResolvedSpot(candidate: saved)]
        )
        XCTAssertEqual(Set(ids), [wallVent.id, carried.id])
    }

    func testOnlyNarrowsThePoolAndTheMarkIsStamped() {
        let a = candidate(SIMD3(1, 2.2, -1.49), normal: SIMD3(0, 0, 1), model: 1), b = candidate(SIMD3(-1, 2.2, -1.49), normal: SIMD3(0, 0, 1), model: 1)
        let result = HVACHiddenCandidatePool.candidates(
            carried: [], tracked: [a, b], dismissed: [], outlined: [], ventSpots: [], rules: nil, liveOpenings: [], broughtUp: [b.id], only: [b.id]
        )
        XCTAssertEqual(result.map(\.id), [b.id])
        XCTAssertEqual(result.first?.broughtUpByTaps, true)
    }

    func testOnAFirstScanRoomPlansLiveWindowsAndDoorsKeepTheirRectanglesOut() throws {
        let onTheWindow = candidate(SIMD3(0.1, 1.4, -1.49), normal: SIMD3(0, 0, 1))
        let onTheDoor = candidate(SIMD3(-1.99, 1.2, 0.1), normal: SIMD3(1, 0, 0))
        let besideTheWindow = candidate(SIMD3(1.2, 2.2, -1.49), normal: SIMD3(0, 0, 1))
        // A floor register at the foot of the door faces up: it isn't on the door.
        let floorRegister = candidate(SIMD3(-1.85, 0.0, 0.0), normal: SIMD3(0, 1, 0))
        let ids = pool(tracked: [onTheWindow, onTheDoor, besideTheWindow, floorRegister], rules: nil, liveOpenings: [try window(), try door()])
        XCTAssertEqual(Set(ids), [besideTheWindow.id, floorRegister.id])
    }

    func testWithNothingToTellAWindowYetOnlyWhatTheVentModelSawComesUp() {
        let rectangleOnly = candidate(SIMD3(0.1, 1.4, -1.49), normal: SIMD3(0, 0, 1))
        let modelSawOnce = candidate(SIMD3(1.2, 2.2, -1.49), normal: SIMD3(0, 0, 1), model: 1)
        XCTAssertEqual(pool(tracked: [rectangleOnly, modelSawOnce], rules: nil, liveOpenings: nil), [modelSawOnce.id])
        // Review 2, minor 7: RoomPlan reported its room but no window or door yet (it names them seconds after it sees
        // them), so the check stays on.
        XCTAssertEqual(pool(tracked: [rectangleOnly, modelSawOnce], rules: nil, liveOpenings: []), [modelSawOnce.id])
    }

    /// Review 2, finding 1: a tile around an outlined vent, or a second sighting of it, folds into the vent and never
    /// comes up beside it.
    func testWhatFoldsIntoAnOutlinedVentNeverComesUp() {
        func inCeiling(_ x: Float, _ z: Float, _ side: Float, grille: Double, model: Int, sightings: Int) -> HVACCandidate {
            var c = HVACCandidate(
                center: CodableVector3(x: x, y: 2.7, z: z), normal: CodableVector3(x: 0, y: -1, z: 0),
                widthMeters: side, heightMeters: side, observationCount: sightings, positionSpreadMeters: 0.02,
                meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 5, status: .tracking,
                widthDirection: CodableVector3(x: 1, y: 0, z: 0)
            )
            c.seenByDetector = model
            return c
        }
        let vent = inCeiling(0, 0, 0.3, grille: 0.6, model: 4, sightings: 20)
        let tile = inCeiling(0.02, 0.01, 0.6, grille: 0.1, model: 1, sightings: 40)
        let secondSighting = inCeiling(0.05, 0.03, 0.3, grille: 0.6, model: 1, sightings: 30)
        let elsewhere = inCeiling(1.5, 1.5, 0.3, grille: 0.6, model: 1, sightings: 5)
        let ids = pool(tracked: [vent, tile, secondSighting, elsewhere], outlined: [vent])
        XCTAssertEqual(ids, [elsewhere.id], "the outlined vent keeps its spot")
        XCTAssertEqual(pool(tracked: [vent, tile, secondSighting, elsewhere], outlined: [vent], only: [tile.id, secondSighting.id]), [],
                       "also when narrowed to what was brought up")
    }

    func testOnAScanAgainTheRoomModelsRulesKeepWindowsOut() throws {
        let geometry = RoomGeometry(
            source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5) + [try window()], capturedAt: AirflowTestRooms.date
        )
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry))
        let onTheWindow = candidate(SIMD3(0.1, 1.4, -1.49), normal: SIMD3(0, 0, 1))
        let wallVent = candidate(SIMD3(1.2, 2.2, -1.49), normal: SIMD3(0, 0, 1))
        XCTAssertEqual(pool(tracked: [onTheWindow, wallVent], rules: rules, liveOpenings: nil), [wallVent.id])
    }
}
