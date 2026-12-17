import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 127 (A2, the AR testing plan section 4): the recorder's numbers for scoring a visit. Made-up rooms and made-up
/// readings, none of the owner's.
final class CO2GuideMeasuresTests: XCTestCase {
    private let floorY = LiveTopsRoom.floorY

    private func rectangle(x: Float, y: Float, z: Float, width: Float, depth: Float, turn: Float = 0) throws -> MonitorPlacementPatch.Rectangle {
        var matrix = simd_float4x4(simd_quatf(angle: turn, axis: SIMD3<Float>(0, 1, 0)))
        matrix.columns.3 = SIMD4(x, y, z, 1)
        return MonitorPlacementPatch.Rectangle(transform: try SpatialTransform(validating: matrix), width: width, depth: depth)
    }

    // MARK: - 4a

    func testTheErrorAtTheSpotCountsATurnThatWasLeftOut() {
        var correction = FrameCorrection(transform: matrix_identity_float4x4, yawDegrees: 0, shift: SIMD3(0.02, 0.01, 0.025),
                                         matchedWallSamples: 80, residualMeters: 0.015, shareWithinResidualLimit: 0.9)
        correction.turnLeftOut = true
        correction.measuredTurnDegrees = -2.3
        correction.middle = SIMD3(0, 0, 0)
        let spot = SIMD3<Float>(3, 0.9, 0)
        let error = try? XCTUnwrap(SpotErrorAtTheSpot.at(spot, estimate: .correction(correction), samplesMiddle: nil))
        let shift = simd_length(SIMD3<Float>(0.02, 0.01, 0.025))
        XCTAssertEqual(error?.meters ?? 0, shift + 3 * tan(2.3 * .pi / 180), accuracy: 1e-4, "about 15 cm: half a narrow top")
        XCTAssertEqual(error?.leverMeters ?? 0, 3, accuracy: 1e-5, "measured from the check's middle, seen from above")
        XCTAssertEqual(error?.turnWasLeftOut, true)
        XCTAssertEqual(error?.fromOriginMeters ?? 0, 3, accuracy: 1e-5)
        XCTAssertTrue(error?.recordLine.hasPrefix("co2 guide spot error at the spot=0.154 m") == true, error?.recordLine ?? "")
    }

    func testTheErrorAtTheSpotUsesAnAppliedTurnAndTheBoundWhenNoneWasNeeded() {
        var correction = FrameCorrection(transform: matrix_identity_float4x4, yawDegrees: 1, shift: SIMD3(0.05, 0, 0),
                                         matchedWallSamples: 80, residualMeters: 0.01, shareWithinResidualLimit: 0.9)
        correction.middle = SIMD3(1, 0, 1)
        let spot = SIMD3<Float>(1, 0.8, 3)
        XCTAssertEqual(SpotErrorAtTheSpot.at(spot, estimate: .correction(correction), samplesMiddle: nil)?.meters ?? 0,
                       0.05 + 2 * tan(1 * .pi / 180), accuracy: 1e-4)
        let bound = SpotErrorAtTheSpot.at(spot, estimate: .notNeeded, samplesMiddle: SIMD3(1, 0, 1))
        XCTAssertEqual(bound?.isABound, true)
        XCTAssertEqual(bound?.meters ?? 0, FrameCorrectionConstants.smallestShiftMeters + 2 * tan(FrameCorrectionConstants.smallestTurnDegrees * .pi / 180),
                       accuracy: 1e-4)
        XCTAssertNil(SpotErrorAtTheSpot.at(spot, estimate: .notNeeded, samplesMiddle: nil))
        XCTAssertNil(SpotErrorAtTheSpot.at(spot, estimate: .cannotTell(.samplesDoNotAgree), samplesMiddle: SIMD3(1, 0, 1)))
    }

    func testTheChecksMiddleIsTheMiddleOfItsWallSamplesFromTheDepth() {
        let samples = [
            ScanAlignmentSample(position: SIMD3(0, 1, 0), normal: SIMD3(1, 0, 0)),
            ScanAlignmentSample(position: SIMD3(2, 1, 0), normal: SIMD3(-1, 0, 0)),
            ScanAlignmentSample(position: SIMD3(9, 0, 9), normal: SIMD3(0, 1, 0)),
            ScanAlignmentSample(position: SIMD3(9, 1, 9), normal: SIMD3(1, 0, 0), source: .anchor),
        ]
        XCTAssertEqual(PositionCheckMeasured.samplesMiddle(samples), SIMD3(1, 1, 0), "the floor and an anchor sample left out")
        XCTAssertNil(PositionCheckMeasured.samplesMiddle([samples[2]]))
    }

    // MARK: - 4b

    func testTheGridCoversTheDrawnGreenAtItsLevel() throws {
        let green = try rectangle(x: 1, y: -0.3, z: 2, width: 0.9, depth: 0.21, turn: 0.4)
        let points = GreenSupport.gridPoints(of: [green])
        XCTAssertEqual(points.count, 9)
        XCTAssertTrue(points.allSatisfy { green.contains($0, heightToleranceMeters: 1e-4) }, "on the green, at its level")
        let middle = points.reduce(SIMD3<Float>(repeating: 0), +) / 9
        XCTAssertEqual(simd_distance(middle, green.transform.position), 0, accuracy: 1e-4)
        XCTAssertEqual(GreenSupport.origin(over: points[0]).y - points[0].y, 0.3, accuracy: 1e-6, "from 30 cm above")
        // An L: the grid point over the missing corner is left out.
        let bar = try rectangle(x: 0, y: 0, z: 0, width: 0.6, depth: 0.2)
        let leg = try rectangle(x: -0.2, y: 0, z: 0.3, width: 0.2, depth: 0.4)
        XCTAssertLessThan(GreenSupport.gridPoints(of: [bar, leg]).count, 9)
    }

    func testSupportCountsHitsAtTheGreensHeightAndTheOverhangIsTheFarthestLoosePoint() throws {
        let green = try rectangle(x: 0, y: 0.75, z: 0, width: 0.9, depth: 0.3)
        let points = GreenSupport.gridPoints(of: [green])
        // The real top ends 5 cm in front of the green's middle row: the back row and the middle row are held, the
        // front row hangs over the edge and its probes meet the floor.
        let hits: [SIMD3<Float>?] = points.map { point in
            point.z > 0.05 ? SIMD3(point.x, -0.5, point.z) : SIMD3(point.x, point.y + (point.x > 0 ? 0.02 : -0.025), point.z)
        }
        let result = GreenSupport.judge(points: points, hits: hits)
        XCTAssertEqual(result.probed, 9)
        XCTAssertEqual(result.supported, 6)
        XCTAssertEqual(result.share, 6.0 / 9, accuracy: 1e-5)
        XCTAssertEqual(result.overhangMeters ?? 0, 0.1, accuracy: 1e-4, "the front row is a row's step (10 cm) from the middle row")
        let book = GreenSupport.judge(points: points, hits: points.map { $0 + SIMD3(0, 0.05, 0) })
        XCTAssertEqual(book.supported, 0, "5 cm over the green is not its top")
        XCTAssertEqual(book.overhangMeters ?? 0, simd_length(SIMD2<Float>(0.6, 0.2)), accuracy: 1e-4,
                       "nothing held: the whole green hangs off, its largest grid distance (review 1, Minor 1)")
        let none = GreenSupport.judge(points: points, hits: Array(repeating: nil, count: points.count))
        XCTAssertEqual(none.share, 0)
        XCTAssertEqual(GreenSupport.judge(points: points, hits: points.map { $0 }).overhangMeters, 0)
    }

    func testTheGreenAgainstTheNearestPlaneSaysWhichWayItIsOff() throws {
        let green = try rectangle(x: 2, y: 0.97, z: 1, width: 0.8, depth: 0.2)
        // The real top's plane lies 6 cm back along the top's depth and 1 cm low; another plane is the floor.
        let top = LevelPlane(center: SIMD3(2, 0.96, 1.06), alongX: SIMD3(1, 0, 0), width: 0.9, depth: 0.2, kind: "table")
        let floor = LevelPlane(center: SIMD3(2, 0, 1), alongX: SIMD3(1, 0, 0), width: 4, depth: 4, kind: "floor")
        let result = try XCTUnwrap(GreenAgainstThePlane.compare([green], planes: [floor, top]))
        XCTAssertEqual(result.plane.kind, "table")
        XCTAssertEqual(result.alongDepthMeters, 0.06, accuracy: 1e-4)
        XCTAssertEqual(result.alongWidthMeters, 0, accuracy: 1e-4)
        XCTAssertEqual(result.dyMeters, -0.01, accuracy: 1e-4)
        XCTAssertEqual(result.insideShare, 0.7, accuracy: 0.051, "the front 6 of 20 cm hang past the plane")
        XCTAssertNil(GreenAgainstThePlane.compare([green], planes: [floor]), "no plane near its height")
        let aside = LevelPlane(center: SIMD3(3, 0.97, 1), alongX: SIMD3(1, 0, 0), width: 0.5, depth: 0.5, kind: "none")
        XCTAssertEqual(GreenAgainstThePlane.compare([green], planes: [aside])?.insideShare ?? -1, 0, accuracy: 1e-5,
                       "a plane beside it, near: says how far")
    }

    // MARK: - 4c

    func testTheGhostsSummaryCountsMovesStillTimeAndTimeOffItsTop() {
        var motion = GhostMotion()
        let spot = SIMD3<Float>(0, 0.75, 0), aim = SIMD3<Float>(0.4, 0.75, 0.2)
        var now: TimeInterval = 0
        // 3 s still on the spot, on its top.
        for _ in 0..<45 { motion.look(at: now, position: spot, moved: false, surfaceY: 0.75); now += 1.0 / 15 }
        // Moves to the aim, stays 1 s with its base 3 cm over the surface under it.
        motion.look(at: now, position: aim, moved: true, surfaceY: 0.72)
        for _ in 0..<15 { now += 1.0 / 15; motion.look(at: now, position: aim, moved: false, surfaceY: 0.72) }
        now += 1.0 / 15
        motion.look(at: now, position: spot, moved: true, surfaceY: nil)
        XCTAssertEqual(motion.moves, 2)
        XCTAssertEqual(motion.busiestWindowMoves, 2)
        XCTAssertEqual(motion.farthestMoveMeters, simd_distance(spot, aim), accuracy: 1e-5)
        XCTAssertEqual(motion.longestStillSeconds, 44.0 / 15, accuracy: 0.01)
        XCTAssertEqual(motion.offItsTopSeconds, 16.0 / 15, accuracy: 0.01)
        XCTAssertEqual(motion.shownSeconds, 61.0 / 15, accuracy: 0.01)
        // A pause in the looks is not time on screen.
        motion.look(at: now + 30, position: spot, moved: false, surfaceY: nil)
        XCTAssertEqual(motion.shownSeconds, 61.0 / 15 + CO2GuideMeasureConstants.longestLookSeconds, accuracy: 0.01)
        motion.look(at: now + 60, position: spot, moved: false, surfaceY: nil)
        XCTAssertEqual(motion.longestStillSeconds, 44.0 / 15, accuracy: 0.01, "pauses in the looks are no still time (review 1, Minor 5)")
        XCTAssertTrue(motion.summaryLine.hasPrefix("co2 guide ghost summary shown="), motion.summaryLine)
        XCTAssertTrue(motion.summaryLine.contains(" moves=2 "), motion.summaryLine)
    }

    // MARK: - 4d

    func testAChevronOnSomethingAndWhichChevronsAreProbed() {
        XCTAssertTrue(GuideArrowMeasures.liesOnSomething(hitY: floorY + 0.06, floorY: floorY))
        XCTAssertFalse(GuideArrowMeasures.liesOnSomething(hitY: floorY + 0.04, floorY: floorY), "a rug")
        XCTAssertFalse(GuideArrowMeasures.liesOnSomething(hitY: nil, floorY: floorY))
        let trail = GuideChevronTrail(points: [SIMD3(0, floorY, 0), SIMD3(4, floorY, 0)], floorY: floorY)
        let chevrons = trail.chevrons(fromMeters: 0, toMeters: 4, atSeconds: nil)
        XCTAssertGreaterThan(chevrons.count, 8)
        let probed = GuideArrowMeasures.probed(chevrons, progressMeters: 1)
        XCTAssertEqual(probed.count, CO2GuideMeasureConstants.chevronProbes)
        XCTAssertTrue(probed.allSatisfy { $0.alongMeters >= 1 }, "the ones ahead, nearest first")
        XCTAssertEqual(probed.map(\.alongMeters), probed.map(\.alongMeters).sorted())
    }

    func testTheArrowsAgainstTheRoomModel() throws {
        let table = try LiveTopsRoom.standing("table", x: 2.2, z: 1.5, width: 0.6, depth: 0.6, height: 0.75)
        let chair = try LiveTopsRoom.standing("chair", x: 1.2, z: 2.0, width: 0.4, depth: 0.4, height: 0.45)
        let geometry = try LiveTopsRoom.room([table, chair])
        let guide = try XCTUnwrap(SensorSpotGuide(geometry: geometry, target: SIMD3(2.2, floorY + 0.75, 1.5), targetObjectID: table.id))
        let inside = GuideChevronTrail(points: [SIMD3(0.6, floorY, 1.5), SIMD3(1.85, floorY, 1.5)], floorY: floorY)
        let clear = guide.arrowClearance(of: inside.chevrons(fromMeters: 0, toMeters: inside.totalMeters, atSeconds: nil), on: inside)
        XCTAssertEqual(clear.pastWalls, 0)
        XCTAssertGreaterThan(clear.wallMeters ?? 0, 0.3)
        XCTAssertEqual(clear.furnitureMeters ?? 0, 0.3, accuracy: 0.01,
                       "the chair beside the strip, not the spot's own table the route ends at (review 1, Minor 6)")
        // A strip that runs out through the wall at x = 0.
        let out = GuideChevronTrail(points: [SIMD3(1.0, floorY, 1.5), SIMD3(-1.0, floorY, 1.5)], floorY: floorY)
        let past = guide.arrowClearance(of: out.chevrons(fromMeters: 0, toMeters: out.totalMeters, atSeconds: nil), on: out)
        XCTAssertGreaterThan(past.pastWalls, 0)
        XCTAssertTrue(clear.recordLine.hasPrefix("co2 guide arrows by the room wallClearance="), clear.recordLine)
    }

    func testNoWayShownOnlyPastAnArmsLengthWithNothingOnTheScreen() {
        XCTAssertTrue(GuideArrowMeasures.showsNoWay(spotMeters: 2, chevronOnScreen: false, edgeArrow: false, bigArrow: false, spotInView: false))
        XCTAssertFalse(GuideArrowMeasures.showsNoWay(spotMeters: 0.5, chevronOnScreen: false, edgeArrow: false, bigArrow: false, spotInView: false),
                       "within an arm's length")
        XCTAssertFalse(GuideArrowMeasures.showsNoWay(spotMeters: 2, chevronOnScreen: true, edgeArrow: false, bigArrow: false, spotInView: false))
        XCTAssertFalse(GuideArrowMeasures.showsNoWay(spotMeters: 2, chevronOnScreen: false, edgeArrow: true, bigArrow: false, spotInView: false))
        XCTAssertFalse(GuideArrowMeasures.showsNoWay(spotMeters: 2, chevronOnScreen: false, edgeArrow: false, bigArrow: true, spotInView: false))
        XCTAssertFalse(GuideArrowMeasures.showsNoWay(spotMeters: 2, chevronOnScreen: false, edgeArrow: false, bigArrow: false, spotInView: true))
        XCTAssertFalse(GuideArrowMeasures.showsNoWay(spotMeters: nil, chevronOnScreen: false, edgeArrow: false, bigArrow: false, spotInView: false))
        var visit = CO2GuideVisitMeasures()
        visit.wayLook(at: 0, showsNoWay: true)
        visit.wayLook(at: 0.1, showsNoWay: true)
        visit.wayLook(at: 5, showsNoWay: true)
        visit.wayLook(at: 5.1, showsNoWay: false)
        XCTAssertEqual(visit.noWayShownSeconds, 0.1 + CO2GuideMeasureConstants.longestLookSeconds, accuracy: 1e-6)
    }

    // MARK: - 4f

    func testTheVisitScoreLineHasTheScorersFormAndOrder() {
        var visit = CO2GuideVisitMeasures()
        visit.spotError = SpotErrorAtTheSpot(shiftMeters: 0.033, turnDegrees: 2.0, turnWasLeftOut: true, leverMeters: 2.9, fromOriginMeters: 5.6)
        visit.greenProbed(GreenSupport.Result(probed: 9, supported: 4, overhangMeters: 0.12))
        visit.greenProbed(GreenSupport.Result(probed: 9, supported: 3, overhangMeters: 0.15))
        visit.greenProbed(GreenSupport.Result(probed: 9, supported: 5, overhangMeters: 0.10))
        for _ in 0..<41 { visit.ghost.look(at: 0, position: .zero, moved: true, surfaceY: nil) }
        visit.chevronsProbed(onSomething: 0)
        visit.chevronsMeasured(GuideArrowClearance(wallMeters: 0.3, furnitureMeters: 0.2, pastWalls: 0))
        visit.light(900)
        visit.light(930)
        visit.light(1262)
        XCTAssertEqual(visit.visitScoreLine(build: 103, copy: .release, foundSeconds: 13.5, placingOpenSeconds: 16.0),
                       "visit score: build=103 copy=release found=13.5s placingOpen=16.0s spotError=0.13m greenSupport=0.44 overhang=0.12m ghostMoves=41 "
                       + "arrowsOnFurniture=0 arrowsPastWalls=0 noWayShown=0.0s light=930")
        XCTAssertEqual(CO2GuideVisitMeasures().visitScoreLine(build: nil, foundSeconds: nil, placingOpenSeconds: nil),
                       "visit score: ghostMoves=0 noWayShown=0.0s", "only what is known")
    }

    /// The coordinator for the task 126 scorer: a dev copy says build 1, so its logs can't be tied to a build. The
    /// number is the archive's own, or else the newest release notes entry's.
    func testTheBuildNumberIsTheArchivesOrElseTheNewestNotesEntrys() {
        XCTAssertEqual(CO2GuideVisitMeasures.buildNumber(bundleBuild: "103", newestNotesBuild: 102), 103, "an archive")
        XCTAssertEqual(CO2GuideVisitMeasures.buildNumber(bundleBuild: "1", newestNotesBuild: 102), 102, "a dev copy")
        XCTAssertEqual(CO2GuideVisitMeasures.buildNumber(bundleBuild: nil, newestNotesBuild: 102), 102)
        XCTAssertEqual(CO2GuideVisitMeasures.buildNumber(bundleBuild: "x", newestNotesBuild: nil), nil)
        XCTAssertEqual(CO2GuideVisitMeasures.buildNumber(bundleBuild: "1", newestNotesBuild: nil), 1)
        // Review 1, I4: a dev copy belongs to the build just archived from the same code, marked so the scorer can
        // tell it apart.
        // Review 2 of task 131, m1 (the coordinator's decision): the copy is the build's configuration, so a Debug
        // device build stamped with a number still says dev, and only a Release build says release.
        XCTAssertEqual(CO2GuideVisitMeasures.copy(isDebugBuild: true), .dev)
        XCTAssertEqual(CO2GuideVisitMeasures.copy(isDebugBuild: false), .release)
        XCTAssertEqual(CO2GuideVisitMeasures().visitScoreLine(build: 102, copy: .dev, foundSeconds: nil, placingOpenSeconds: nil),
                       "visit score: build=102 copy=dev ghostMoves=0 noWayShown=0.0s")
    }

    // MARK: - Budget

    /// Review 1, Minor 7: the green's rays and the chevrons' rays never come on the same look.
    func testTheTwoProbesComeHalfASecondApart() {
        var green: TimeInterval = -.infinity, chevrons: TimeInterval = -.infinity
        var times: [(String, TimeInterval)] = []
        for tick in 0..<60 {
            let now = Double(tick) / 15
            if CO2GuideMeasureConstants.probeIsDue(now: now, lastOwn: green, lastOther: chevrons) { green = now; times.append(("green", now)) }
            if CO2GuideMeasureConstants.probeIsDue(now: now, lastOwn: chevrons, lastOther: green) { chevrons = now; times.append(("chevrons", now)) }
        }
        XCTAssertEqual(times.filter { $0.0 == "green" }.count, 4)
        XCTAssertEqual(times.filter { $0.0 == "chevrons" }.count, 4)
        for (a, b) in zip(times, times.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.1 - a.1, CO2GuideMeasureConstants.probesApartSeconds - 1e-6, "\(a.0) then \(b.0)")
        }
    }

    func testTheNewProbesRunAtMostOnceASecondAndStayFew() {
        XCTAssertEqual(CO2GuideMeasureConstants.probeEverySeconds, 1)
        XCTAssertLessThanOrEqual(CO2GuideMeasureConstants.gridSide * CO2GuideMeasureConstants.gridSide + CO2GuideMeasureConstants.chevronProbes, 17)
    }
}
