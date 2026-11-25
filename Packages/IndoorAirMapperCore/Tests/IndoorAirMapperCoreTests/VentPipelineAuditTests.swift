import XCTest
import simd
@testable import IndoorAirMapperCore

/// The vent pipeline items of the code audit of build 96 (docs/code-audit-2026-11-24/vent-pipeline.md), task 96.
final class VentPipelineAuditTests: XCTestCase {
    // MARK: PIPE-3

    func testAResultFromAPictureOlderThanASecondIsNotRaycast() {
        XCTAssertEqual(HVACDetectionConstants.maximumResultAgeSeconds, 1)
        XCTAssertFalse(HVACPipelinePolicy.isResultTooOld(frameUptime: 100, now: 100.4))
        XCTAssertTrue(HVACPipelinePolicy.isResultTooOld(frameUptime: 100, now: 101.2), "the model's first slow prediction")
        XCTAssertTrue(HVACPipelinePolicy.isResultTooOld(frameUptime: 100, now: .nan))
    }

    // MARK: PIPE-4

    func testOneFailedPictureNeverEndsTheVentSearchButThreeInARowDo() {
        var failures = HVACDetectionFailures()
        XCTAssertFalse(failures.failed(), "one picture lost")
        XCTAssertFalse(failures.failed())
        failures.succeeded()
        XCTAssertFalse(failures.failed(), "a good picture between starts the count again")
        XCTAssertFalse(failures.failed())
        XCTAssertTrue(failures.failed(), "three in a row: the search stops and says so")
        XCTAssertEqual(HVACDetectionFailures.maximumInARow, 3)
    }

    // MARK: PIPE-7

    private func candidate(seenByDetector: Int, sightings: Int = 20) -> HVACCandidate {
        var candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 1.5, z: -2), normal: CodableVector3(x: 0, y: 0, z: 1), widthMeters: 0.5, heightMeters: 0.7,
            observationCount: sightings, positionSpreadMeters: 0.01, meanPlaneFitErrorMeters: 0.004, meanGrilleScore: 0.1,
            firstSeen: 0, lastSeen: 9, status: .stable
        )
        candidate.seenByDetector = seenByDetector
        return candidate
    }

    func testTheCameraScreenOutlinesOnlyWhatTheVentModelSawOrWhatWasTapped() {
        let poster = candidate(seenByDetector: 0)
        let vent = candidate(seenByDetector: 2)
        let tapped = candidate(seenByDetector: 0)
        let outlined = VentHighlightPlanner.outlinable([poster, vent, tapped], marked: [tapped.id]).map(\.id)
        XCTAssertEqual(outlined, [vent.id, tapped.id], "the scan's rule of build 96, and a tapped vent stays drawn")
    }

    // MARK: VENT-17

    func testAMarksFileThatCantBeReadIsNeverWrittenOver() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("marks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProjectStore(rootDirectory: directory)
        let project = try await store.createProject(ProjectDraft(name: "P", date: Date(timeIntervalSince1970: 0)))
        let room = try await store.createRoom(projectID: project.id, name: "R")
        let damaged = Data("{ not marks".utf8)
        try await store.saveArtifact(damaged, kind: .scanMarks, projectID: project.id, roomID: room.id)
        do {
            _ = try await HVACScanMarkFiles.load(store: store, projectID: project.id, roomID: room.id)
            XCTFail("a file that can't be read is not \"no marks\"")
        } catch {}
        do {
            _ = try await HVACScanMarkFiles.toggle(UUID(), at: Date(), store: store, projectID: project.id, roomID: room.id, readBack: nil)
            XCTFail("a tap must not write over the marks it couldn't read")
        } catch {}
        let stored = await store.artifactURL(.scanMarks, projectID: project.id, roomID: room.id)
        let url = try XCTUnwrap(stored)
        XCTAssertEqual(try Data(contentsOf: url), damaged)
        let none = try await HVACScanMarkFiles.load(store: store, projectID: project.id, roomID: UUID())
        XCTAssertNil(none, "no file is no marks")
    }

    // MARK: VENT-10 and VENT-11

    private func wallGrille(leanDegrees: Float, spread: Float = 0.02, status: HVACCandidateStatus = .stable) -> HVACCandidate {
        let lean = leanDegrees * .pi / 180
        return HVACCandidate(
            center: CodableVector3(x: -2, y: 2.0, z: 0), normal: CodableVector3(x: cos(lean), y: sin(lean), z: 0), widthMeters: 0.5, heightMeters: 0.3,
            observationCount: 20, positionSpreadMeters: spread, meanPlaneFitErrorMeters: 0.004, meanGrilleScore: 0.6,
            firstSeen: 0, lastSeen: 9, status: status
        )
    }

    func testAWallGrilleTheRulesKeepOnItsWallIsScoredOnItsWall() {
        let context = RoomSpatialContext(floorY: 0, ceilingY: 2.5)
        let score = HVACCandidateScorer().score(wallGrille(leanDegrees: 20), context: context)
        XCTAssertEqual(score.surfaceContext, .upperWall, "a lean of 20 degrees is within the rules' 35")
        XCTAssertEqual(score.components["highWallLocation"], 15)
    }

    func testAStableCandidateKeepsItsSteadinessPointsWhenItsSpreadGrowsALittle() {
        let context = RoomSpatialContext(floorY: 0, ceilingY: 2.5)
        let steady = HVACCandidateScorer().score(wallGrille(leanDegrees: 0, spread: 0.02), context: context)
        let drifted = HVACCandidateScorer().score(wallGrille(leanDegrees: 0, spread: 0.11), context: context)
        XCTAssertEqual(drifted.components["stableOverTime"], 15, "stable is a one way door, for the score too")
        XCTAssertEqual(drifted.total, steady.total, "so an outline doesn't go and come back")
        let tracking = HVACCandidateScorer().score(wallGrille(leanDegrees: 0, spread: 0.11, status: .tracking), context: context)
        XCTAssertNil(tracking.components["stableOverTime"], "not yet stable: as before")
    }
}

/// Audit VENT-14 (task 96): Bring Back lets go of every spot the X suppressed for that thing.
final class BringBackLiftTests: XCTestCase {
    func testBringingBackAJoinedRegisterLetsGoOfTheSpotOfItsPartToo() {
        // A 0.50 m register shown as the union of two halves: the X suppressed the union and the keeper's own mean,
        // 12.5 cm apart.
        var union = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0), widthMeters: 0.5, heightMeters: 0.1,
            observationCount: 20, positionSpreadMeters: 0.01, meanPlaneFitErrorMeters: 0.004, meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 9, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
        union.boxSource = nil
        let half = HVACResolvedSpot(center: SIMD3(-0.125, 2.7, 0), normal: SIMD3(0, -1, 0), widthMeters: 0.25, heightMeters: 0.1)
        let wall = HVACResolvedSpot(center: SIMD3(0.1, 2.5, 0), normal: SIMD3(1, 0, 0), widthMeters: 0.4, heightMeters: 0.2)
        var tracker = HVACCandidateTracker(suppressedSpots: [HVACResolvedSpot(candidate: union), half, wall])
        XCTAssertEqual(tracker.liftSuppression(of: union), 2, "the union and its part, not the wall grille beside it")
    }
}
