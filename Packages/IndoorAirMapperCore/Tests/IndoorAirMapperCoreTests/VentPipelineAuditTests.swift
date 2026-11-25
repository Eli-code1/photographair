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

/// Audit VENT-12 and VENT-13 (task 96): floor registers at the foot of a door, and under furniture away from the walls.
final class FloorRegisterRoomRuleTests: XCTestCase {
    private func register(at center: SIMD3<Float>, grille: Double? = 0.6) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(x: 0, y: 1, z: 0), widthMeters: 0.25, heightMeters: 0.10,
            observationCount: 12, positionSpreadMeters: 0.01, meanPlaneFitErrorMeters: 0.004, meanGrilleScore: grille,
            firstSeen: 0, lastSeen: 9, status: .stable
        )
    }

    private func isFloor(_ verdict: HVACCandidateRoomVerdict) -> Bool {
        if case .kept(let place) = verdict, place.surface == .floor { return true }
        return false
    }

    func testAFloorRegisterAtTheFootOfADoorIsKeptOnTheFloor() throws {
        let door = try AirflowTestRooms.verticalSurface(.door, center: SIMD3(0, 1, -2.99), width: 0.9, height: 2, yaw: 0)
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try AirflowTestRooms.standardRoom(extraSurfaces: [door])))
        for y: Float in [-0.001, 0.001, 0.01] {
            XCTAssertTrue(isFloor(rules.verdict(for: register(at: SIMD3(0.2, y, -2.94)))), "at \(y) m: not a door knob")
        }
        XCTAssertEqual(rules.verdict(for: register(at: SIMD3(0.2, 1.0, -2.98))), .setAside(.onWindowOrDoor), "the door itself still")
    }

    func testAFloorRegisterUnderATableIsKeptWhenItHasAGrille() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(1, 0.375, 0), size: SIMD3(1.6, 0.75, 0.8))
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try AirflowTestRooms.standardRoom(objects: [table])))
        XCTAssertTrue(isFloor(rules.verdict(for: register(at: SIMD3(1, 0.01, 0)))), "a grille under the table")
        var seen = register(at: SIMD3(1.2, 0.01, 0.1), grille: nil)
        seen.seenByDetector = 3
        XCTAssertTrue(isFloor(rules.verdict(for: seen)), "seen by the vent model under the table")
        XCTAssertEqual(rules.verdict(for: register(at: SIMD3(1, 0.01, 0), grille: nil)), .setAside(.onFurniture), "a plain rectangle there is the table's")
    }
}

/// Audit PIPE-8 (task 96): one picture of one vent is one sighting.
final class BoxAndRectangleOnceTests: XCTestCase {
    private func quad(_ minX: CGFloat, _ minY: CGFloat, _ maxX: CGFloat, _ maxY: CGFloat) -> HVACImageCandidate {
        HVACImageCandidate(
            topLeft: CGPoint(x: minX, y: minY), topRight: CGPoint(x: maxX, y: minY),
            bottomRight: CGPoint(x: maxX, y: maxY), bottomLeft: CGPoint(x: minX, y: maxY), visionConfidence: 0.8
        )
    }

    func testABoxThatTakesARectanglesCornersReplacesThatRectangle() {
        var box = quad(0.40, 0.40, 0.60, 0.60)
        box.source = .detector
        let inside = quad(0.42, 0.42, 0.58, 0.58)
        let elsewhere = quad(0.05, 0.05, 0.15, 0.12)
        let joined = ImageCornerConversion.joined(boxes: [box], rectangles: [inside, elsewhere])
        XCTAssertEqual(joined.count, 2, "the rectangle inside the box is not a second sighting")
        XCTAssertEqual(joined.filter { $0.source == .detector }.count, 1)
        XCTAssertEqual(joined.first { $0.source == .detector }?.topLeft, inside.topLeft, "the box has the rectangle's corners")
        XCTAssertTrue(joined.contains(elsewhere))
    }
}

/// Audit PIPE-9 (task 96): a vent model that didn't load doesn't leave the scan without outlines.
final class VentModelFailedOutlineTests: XCTestCase {
    override func tearDown() {
        HVACVentModelAvailability.hasFailedToLoad = false
        super.tearDown()
    }

    func testWhenTheVentModelFailedToLoadTheRectangleSearchOutlinesAsBeforeBuild96() {
        let rectangleOnly = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0), widthMeters: 0.6, heightMeters: 0.6,
            observationCount: 14, positionSpreadMeters: 0.01, meanPlaneFitErrorMeters: 0.004, meanGrilleScore: 0.6, firstSeen: 0, lastSeen: 9, status: .stable
        )
        XCTAssertFalse(HVACLikelyCandidateRule.looksLikeEnough(rectangleOnly), "with the model: build 96's rule")
        HVACVentModelAvailability.hasFailedToLoad = true
        XCTAssertTrue(HVACLikelyCandidateRule.looksLikeEnough(rectangleOnly), "without it: the rectangle search alone, as before")
    }
}
