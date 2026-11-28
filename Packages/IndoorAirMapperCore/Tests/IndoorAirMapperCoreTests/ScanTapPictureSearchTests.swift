import CoreGraphics
import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 136 (the owner, 2026-11-28: "the double tap (or triple tap) for the rectangle finder doesn't really seem to be
/// working too well"): taps where no outline is look at the camera picture under the finger at once, so a vent the
/// search never kept (or let go) can still come up; and the recorder's line says why nothing came up.
final class ScanTapPictureSearchTests: XCTestCase {
    /// An iPad held landscape, looking along -Z: the captured picture is 1920 by 1440 and the camera view 1366 by 1024
    /// shows all of it (the same shape), so the middle of the view is the middle of the picture.
    private let picture = CapturedCamera(
        cameraToWorld: matrix_identity_float4x4,
        intrinsics: simd_float3x3(SIMD3(1500, 0, 0), SIMD3(0, 1500, 0), SIMD3(960, 720, 1)),
        imageResolution: SIMD2(1920, 1440)
    )
    private var view: ViewCamera {
        ViewCamera(cameraToWorld: matrix_identity_float4x4, verticalFOVRadians: 2 * atan(720 / 1500), viewportSize: SIMD2(1366, 1024))
    }

    func testTheRegionIsThePictureUnderTheFinger() throws {
        let region = try XCTUnwrap(ScanTapPictureSearch.region(around: SIMD2(683, 512), view: view, picture: picture))
        XCTAssertEqual(region.midX, 0.5, accuracy: 0.005)
        XCTAssertEqual(region.midY, 0.5, accuracy: 0.005)
        let side = CGFloat(ScanTapPictureSearchConstants.regionSidePoints)
        XCTAssertEqual(region.height, side / 1024, accuracy: 0.01, "the square of the view, in the picture")
        XCTAssertEqual(region.width, side / 1366, accuracy: 0.01)
    }

    func testTheRegionFollowsTheTapAndStaysInThePicture() throws {
        let right = try XCTUnwrap(ScanTapPictureSearch.region(around: SIMD2(1100, 300), view: view, picture: picture))
        XCTAssertGreaterThan(right.midX, 0.7)
        XCTAssertLessThan(right.midY, 0.35, "image y runs down, as the view's does")
        let corner = try XCTUnwrap(ScanTapPictureSearch.region(around: SIMD2(5, 5), view: view, picture: picture))
        XCTAssertEqual(corner.minX, 0, accuracy: 0.0001)
        XCTAssertEqual(corner.minY, 0, accuracy: 0.0001)
        XCTAssertLessThan(corner.width, right.width, "cut at the edge of the picture")
    }

    func testNoRegionWhereThePictureDoesNotReach() {
        // The view turned half around: what the finger is on isn't in this picture.
        let turned = ViewCamera.looking(from: .zero, at: SIMD3(0, 0, 5), verticalFOVRadians: view.verticalFOVRadians, viewportSize: view.viewportSize)
        XCTAssertNil(ScanTapPictureSearch.region(around: SIMD2(683, 512), view: turned, picture: picture))
    }

    func testARectangleOfTheRegionIsPutBackIntoTheWholePicture() throws {
        // The region's picture as Vision reads it: normalized, origin at its bottom left.
        let region = CGRect(x: 0.5, y: 0.25, width: 0.25, height: 0.5)
        let candidate = try XCTUnwrap(ScanTapPictureSearch.candidate(
            visionTopLeft: CGPoint(x: 0.2, y: 0.8), visionTopRight: CGPoint(x: 0.6, y: 0.8),
            visionBottomRight: CGPoint(x: 0.6, y: 0.4), visionBottomLeft: CGPoint(x: 0.2, y: 0.4),
            confidence: 0.9, in: region
        ))
        XCTAssertEqual(candidate.topLeft.x, 0.55, accuracy: 1e-6)
        XCTAssertEqual(candidate.topLeft.y, 0.35, accuracy: 1e-6)
        XCTAssertEqual(candidate.bottomRight.x, 0.65, accuracy: 1e-6)
        XCTAssertEqual(candidate.bottomRight.y, 0.55, accuracy: 1e-6)
        XCTAssertEqual(candidate.visionConfidence, 0.9)
        XCTAssertEqual(candidate.source, .rectangle)
    }

    func testTheRegionsPictureMapsOntoTheRegionOfTheWholePicture() throws {
        let region = CGRect(x: 0.5, y: 0.25, width: 0.25, height: 0.5)
        let pixels = try XCTUnwrap(ScanTapPictureSearch.pixelRect(of: region, imageWidth: 1920, imageHeight: 1440))
        // Core Image counts from the bottom left: the region's top (0.25 from the top) is 0.75 from the bottom.
        XCTAssertEqual(pixels, CGRect(x: 960, y: 360, width: 480, height: 720))
        XCTAssertNil(ScanTapPictureSearch.pixelRect(of: CGRect(x: 0.5, y: 0.5, width: 0, height: 0.1), imageWidth: 1920, imageHeight: 1440))
    }
}

final class ScanTapAfterPictureSearchTests: XCTestCase {
    private func square(_ x: Float, _ y: Float, side: Float = 100) -> [SIMD2<Float>] {
        [SIMD2(x, y), SIMD2(x + side, y), SIMD2(x + side, y + side), SIMD2(x, y + side)]
    }

    private func option(_ corners: [SIMD2<Float>], id: UUID = UUID()) -> ScanTapOption {
        ScanTapOption(candidateID: id, screenCorners: corners, screenCenter: corners.reduce(SIMD2(0, 0), +) / 4, roomCenter: SIMD3(0, 2.7, 0), seenByVentModel: 0, sightings: 1)
    }

    private func tap(_ x: Float, _ y: Float, at time: TimeInterval, room: SIMD3<Float>? = nil) -> ScanTap {
        ScanTap(time: time, screenPoint: SIMD2(x, y), roomPoint: room)
    }

    func testWhatThePictureShowedUnderTheSecondTapComesUpAtOnce() throws {
        let first = ScanTapBringUpRule.after(tap(600, 600, at: 10), earlier: [], options: [])
        let second = ScanTapBringUpRule.after(tap(604, 602, at: 10.4), earlier: first.taps, options: [])
        XCTAssertNil(second.broughtUp, "nothing tracked there")
        let found = option(square(560, 560))
        let after = try XCTUnwrap(ScanTapBringUpRule.afterPictureSearch(of: tap(604, 602, at: 10.4), taps: second.taps, now: 10.45, options: [found]))
        XCTAssertEqual(after.broughtUp, found.candidateID)
        XCTAssertEqual(after.repeatedTaps, 2)
        XCTAssertTrue(after.taps.isEmpty, "the taps start over, so the next tap keeps it")
    }

    func testOneTapStillBringsUpNothingButTheNextOneFindsIt() throws {
        let first = ScanTapBringUpRule.after(tap(600, 600, at: 10), earlier: [], options: [])
        let found = option(square(560, 560))
        let after = try XCTUnwrap(ScanTapBringUpRule.afterPictureSearch(of: tap(600, 600, at: 10), taps: first.taps, now: 10.05, options: [found]))
        XCTAssertNil(after.broughtUp, "one tap brings up nothing")
        XCTAssertEqual(after.repeatedTaps, 1)
        XCTAssertEqual(after.taps.count, 1)
        // The search put it among the candidates, so the second tap brings it up.
        let second = ScanTapBringUpRule.after(tap(603, 598, at: 10.5), earlier: after.taps, options: [found])
        XCTAssertEqual(second.broughtUp, found.candidateID)
    }

    func testTheNewestTapOnTheSpotIsTheOneThatCounts() throws {
        let one = ScanTapBringUpRule.after(tap(600, 600, at: 10), earlier: [], options: [])
        let two = ScanTapBringUpRule.after(tap(610, 600, at: 10.3), earlier: one.taps, options: [])
        let three = ScanTapBringUpRule.after(tap(640, 610, at: 10.6), earlier: two.taps, options: [])
        // Only the third tap's finger is on the rectangle found (its outline from x 630).
        let found = option(square(630, 560, side: 60))
        let after = try XCTUnwrap(ScanTapBringUpRule.afterPictureSearch(of: tap(600, 600, at: 10), taps: three.taps, now: 10.7, options: [found]))
        XCTAssertEqual(after.repeatedTaps, 3)
        XCTAssertEqual(after.broughtUp, found.candidateID)
    }

    func testNothingToDoOnceTheTapsStartedOverOrWentStale() {
        XCTAssertNil(ScanTapBringUpRule.afterPictureSearch(of: tap(600, 600, at: 10), taps: [], now: 10.1, options: [option(square(560, 560))]))
        let old = [tap(600, 600, at: 10)]
        XCTAssertNil(ScanTapBringUpRule.afterPictureSearch(
            of: tap(600, 600, at: 10), taps: old, now: 10 + ScanTapBringUpConstants.withinSeconds + 0.5, options: [option(square(560, 560))]
        ))
    }

    /// The raycast of a tap at the edge of a vent can land on the wall behind it once and on the vent's own surface the
    /// next time: a finger that stayed put on the screen is still on one spot.
    func testTapsThatStayedPutOnTheScreenAreOnOneSpotWhereverTheirRaycastsLanded() {
        let hidden = option(square(560, 560))
        let first = ScanTapBringUpRule.after(tap(600, 600, at: 10, room: SIMD3(0, 2.7, 0)), earlier: [], options: [hidden])
        let second = ScanTapBringUpRule.after(tap(606, 603, at: 10.4, room: SIMD3(0, 2.7, -1.2)), earlier: first.taps, options: [hidden])
        XCTAssertEqual(second.broughtUp, hidden.candidateID)
    }

    func testTheNearestOutlineAndHowFar() throws {
        let a = option(square(100, 100)), b = option(square(400, 100))
        let nearest = try XCTUnwrap(ScanTapBringUpRule.nearest(to: SIMD2(260, 150), among: [a, b]))
        XCTAssertEqual(nearest.id, a.candidateID)
        XCTAssertEqual(nearest.points, 60, accuracy: 0.001)
        XCTAssertEqual(ScanTapBringUpRule.nearest(to: SIMD2(150, 150), among: [a, b])?.points, 0, "under the finger")
        XCTAssertNil(ScanTapBringUpRule.nearest(to: SIMD2(150, 150), among: []))
    }
}

final class ScanTapNothingThereLineTests: XCTestCase {
    func testTheLineSaysWhatWasNearAndWhatThePictureShowed() {
        let ran = ScanTapNothingThere(
            taps: 2, hidden: 12, onScreen: 4, nearestPoints: 85.4, leftOutPoints: 6, leftOutReason: "sameAsAnother",
            pictureSearch: .ran(found: 5, placed: 2)
        )
        XCTAssertEqual(
            ran.line,
            "vent taps found no candidate there taps=2 hidden=12 onScreen=4 nearestPoints=85 leftOutPoints=6 leftOutReason=sameAsAnother "
                + "pictureSearch=ran found=5 placed=2"
        )
        let none = ScanTapNothingThere(taps: 3, hidden: 0, onScreen: 0, nearestPoints: nil, leftOutPoints: nil, leftOutReason: nil, pictureSearch: .notRun(.noPicture))
        XCTAssertEqual(
            none.line,
            "vent taps found no candidate there taps=3 hidden=0 onScreen=0 nearestPoints=none leftOutPoints=none leftOutReason=none pictureSearch=noPicture"
        )
        XCTAssertTrue(none.line.hasPrefix(ScanTapBringUpRule.nothingThereLine(taps: 3)), "the old line starts it, so older log readers still find it")
    }

    func testTheBroughtUpLineSaysWhenThePictureSearchFoundIt() {
        let c = HVACCandidate(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000136") ?? UUID(),
            center: CodableVector3(x: 1, y: 2.5, z: -0.5), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.3, heightMeters: 0.25, observationCount: 1, positionSpreadMeters: 0,
            meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 1, status: .tracking
        )
        XCTAssertEqual(
            ScanTapBringUpRule.recorderLine(c, taps: 2, foundByPictureSearch: true),
            ScanTapBringUpRule.recorderLine(c, taps: 2) + " foundBy=pictureSearch"
        )
        XCTAssertFalse(ScanTapBringUpRule.recorderLine(c, taps: 2).contains("foundBy"))
    }
}

final class HVACHiddenCandidatePoolReasonsTests: XCTestCase {
    private func candidate(
        _ center: SIMD3<Float>, normal: SIMD3<Float> = SIMD3(0, 0, 1), side: Float = 0.3, model: Int = 0, sightings: Int = 5
    ) -> HVACCandidate {
        var c = HVACCandidate(
            center: CodableVector3(center), normal: CodableVector3(normal),
            widthMeters: side, heightMeters: side * 0.8, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 1, status: .tracking,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
        c.seenByDetector = model
        return c
    }

    private func window() throws -> RoomSurface {
        try AirflowTestRooms.verticalSurface(.window, center: SIMD3(0, 1.5, -1.5), width: 1.0, height: 1.0, yaw: 0)
    }

    /// The vent the finger is on, seen once (by the picture search), lies within the 25 cm the list counts as the same
    /// thing of a bigger rectangle around it seen more often. For the list that is one thing; for a finger on it the
    /// vent is the one meant, so both may come up and the rule picks the one under the finger.
    func testAVentSeenLessOftenThanARectangleBesideItCanStillComeUp() throws {
        let around = candidate(SIMD3(1, 2.2, -1.49), side: 0.6, model: 0, sightings: 6)
        let vent = candidate(SIMD3(1.1, 2.25, -1.49), side: 0.25, model: 0, sightings: 1)
        let result = HVACHiddenCandidatePool.explained(
            carried: [], tracked: [around, vent], dismissed: [], outlined: [], ventSpots: [], rules: nil, liveOpenings: [try window()], broughtUp: []
        )
        XCTAssertEqual(Set(result.kept.map(\.id)), [around.id, vent.id])
        XCTAssertEqual(
            HVACHiddenCandidatePool.candidates(
                carried: [], tracked: [around, vent], dismissed: [], outlined: [], ventSpots: [], rules: nil, liveOpenings: [try window()], broughtUp: []
            ).map(\.id).sorted { $0.uuidString < $1.uuidString },
            result.kept.map(\.id).sorted { $0.uuidString < $1.uuidString },
            "the pool is what the explained pool keeps"
        )
    }

    func testEveryCandidateLeftOutSaysWhy() throws {
        let dismissed = candidate(SIMD3(-1, 2.2, -1.49), model: 1)
        let outlined = candidate(SIMD3(1.9, 2.2, -1.49), model: 1, sightings: 20)
        let besideTheOutlined = candidate(SIMD3(1.95, 2.25, -1.49), model: 1, sightings: 2)
        let saved = candidate(SIMD3(0, 2.5, 0), normal: SIMD3(0, -1, 0), model: 1)
        let onTheWindow = candidate(SIMD3(0.1, 1.4, -1.49))
        let tiny = candidate(SIMD3(-1.5, 0.5, -1.49), side: 0.04, model: 1)
        let fine = candidate(SIMD3(1.2, 0.4, -1.49), model: 1)
        let result = HVACHiddenCandidatePool.explained(
            carried: [], tracked: [dismissed, outlined, besideTheOutlined, saved, onTheWindow, tiny, fine],
            dismissed: [dismissed.id], outlined: [outlined], ventSpots: [HVACResolvedSpot(candidate: saved)],
            rules: nil, liveOpenings: [try window()], broughtUp: []
        )
        XCTAssertEqual(result.kept.map(\.id), [fine.id])
        let reasons = Dictionary(result.leftOut.map { ($0.candidate.id, $0.reason) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(reasons[dismissed.id], "dismissed")
        XCTAssertEqual(reasons[outlined.id], "outlined")
        XCTAssertTrue(
            ["sameAsAnother", "partOfAnother"].contains(reasons[besideTheOutlined.id] ?? ""),
            "folded into the outlined vent, so it stays out: \(reasons[besideTheOutlined.id] ?? "kept")"
        )
        XCTAssertEqual(reasons[saved.id], "savedVent")
        XCTAssertEqual(reasons[onTheWindow.id], "onWindowOrDoor")
        XCTAssertEqual(reasons[tiny.id], "tooSmall")
    }

    func testWithNothingToTellAWindowByARectangleWaitsForTheVentModel() {
        let rectangleOnly = candidate(SIMD3(1.2, 2.2, -1.49))
        let result = HVACHiddenCandidatePool.explained(
            carried: [], tracked: [rectangleOnly], dismissed: [], outlined: [], ventSpots: [], rules: nil, liveOpenings: [], broughtUp: []
        )
        XCTAssertTrue(result.kept.isEmpty)
        XCTAssertEqual(result.leftOut.map(\.reason), ["ventModelNeeded"])
    }
}
