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

    /// Review 1, minor 8: the iPad held upright. The sensor's picture stays landscape, so the view's right is the
    /// picture's top and the view's top is the picture's left. A swap of x and y fails here.
    func testAnUprightIPadMapsTheViewsSidesOntoThePicturesOtherSides() throws {
        // The view turned a quarter about the camera's axis: its x runs along the sensor's up, its y along the sensor's left.
        let turned = simd_float4x4(SIMD4(0, 1, 0, 0), SIMD4(-1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1))
        let upright = ViewCamera(cameraToWorld: turned, verticalFOVRadians: 2 * atan(960 / 1500), viewportSize: SIMD2(1024, 1366))
        let middle = try XCTUnwrap(ScanTapPictureSearch.region(around: SIMD2(512, 683), view: upright, picture: picture))
        XCTAssertEqual(middle.midX, 0.5, accuracy: 0.005)
        XCTAssertEqual(middle.midY, 0.5, accuracy: 0.005)
        let right = try XCTUnwrap(ScanTapPictureSearch.region(around: SIMD2(900, 683), view: upright, picture: picture))
        XCTAssertEqual(right.midX, 0.5, accuracy: 0.01, "the view's right is the picture's top, not its right")
        XCTAssertLessThan(right.midY, 0.3)
        let top = try XCTUnwrap(ScanTapPictureSearch.region(around: SIMD2(512, 250), view: upright, picture: picture))
        XCTAssertLessThan(top.midX, 0.35, "the view's top is the picture's left")
        XCTAssertEqual(top.midY, 0.5, accuracy: 0.01)
    }

    /// Review 1, minor 8: a view that shows only the middle of the picture (it is cropped to fill the screen): its top
    /// edge is a quarter down the picture, and its square is a smaller share of it.
    func testAViewShowingPartOfThePictureMapsOntoThatPart() throws {
        let zoomed = ViewCamera(cameraToWorld: matrix_identity_float4x4, verticalFOVRadians: 2 * atan(360 / 1500), viewportSize: SIMD2(1366, 1024))
        let middle = try XCTUnwrap(ScanTapPictureSearch.region(around: SIMD2(683, 512), view: zoomed, picture: picture))
        let side = CGFloat(ScanTapPictureSearchConstants.regionSidePoints)
        XCTAssertEqual(middle.height, side / 1024 / 2, accuracy: 0.01, "half the picture's height fills the view")
        let atTheTop = try XCTUnwrap(ScanTapPictureSearch.area(around: SIMD2(683, 0), view: zoomed, picture: picture))
        XCTAssertEqual(atTheTop.tapImagePoint.y, 0.25, accuracy: 0.005)
        XCTAssertEqual(atTheTop.region.minY, 0.25, accuracy: 0.005)
    }

    func testTheAreaKnowsTheTapInThePictureAndTheFingersReachInPixels() throws {
        let area = try XCTUnwrap(ScanTapPictureSearch.area(around: SIMD2(683, 512), view: view, picture: picture))
        XCTAssertEqual(area.tapImagePoint.x, 0.5, accuracy: 0.002)
        XCTAssertEqual(area.tapImagePoint.y, 0.5, accuracy: 0.002)
        // 1440 pixels show on 1024 points.
        XCTAssertEqual(area.reachPixels, CGFloat(ScanTapBringUpConstants.reachPoints) * 1440 / 1024, accuracy: 0.5)
        XCTAssertEqual(area.imageSize, CGSize(width: 1920, height: 1440))
    }

    /// Review 1, important 2: of the rectangles all over the square, only the few at the finger reach the tracker, so a
    /// tap never pushes out what the vent search saw elsewhere.
    func testOnlyTheFewRectanglesAtTheFingerAreKept() throws {
        let area = try XCTUnwrap(ScanTapPictureSearch.area(around: SIMD2(683, 512), view: view, picture: picture))
        func box(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> HVACImageCandidate {
            HVACImageCandidate(topLeft: CGPoint(x: x0, y: y0), topRight: CGPoint(x: x1, y: y0), bottomRight: CGPoint(x: x1, y: y1), bottomLeft: CGPoint(x: x0, y: y1), visionConfidence: 0.9)
        }
        let vent = box(0.47, 0.47, 0.53, 0.53)
        // Its left edge 15 pixels right of the finger: within the reach of about 31.
        let beside = box(0.5 + 15.0 / 1920, 0.45, 0.6, 0.55)
        let tooFar = box(0.5 + 60.0 / 1920, 0.45, 0.6, 0.55)
        let elsewhere = [box(0.36, 0.36, 0.40, 0.40), box(0.60, 0.60, 0.64, 0.64), box(0.36, 0.60, 0.40, 0.64)]
        let kept = ScanTapPictureSearch.atTheFinger(elsewhere + [tooFar, beside, vent], in: area)
        XCTAssertEqual(kept, [vent, beside], "under the finger first, then beside it; nothing from elsewhere")
        // Many nested around the finger: only the few nearest.
        let nested = (1...12).map { step in box(0.5 - CGFloat(step) * 0.01, 0.5 - CGFloat(step) * 0.01, 0.5 + CGFloat(step) * 0.01, 0.5 + CGFloat(step) * 0.01) }
        XCTAssertEqual(ScanTapPictureSearch.atTheFinger(nested, in: area).count, ScanTapPictureSearchConstants.maximumRectanglesPerTap)
        XCTAssertLessThanOrEqual(ScanTapPictureSearchConstants.maximumRectanglesPerTap, 8)
        XCTAssertGreaterThanOrEqual(ScanTapPictureSearchConstants.maximumRectanglesPerTap, 4)
    }
}

/// Review 2, minor 3: on a scan again the room model's windows and doors are dropped before the few rectangles at the
/// finger are chosen, so a window's own rectangles never take the slots of a vent beside it.
final class ScanTapPictureSearchOpeningsTests: XCTestCase {
    /// The room of `HVACRectangleGateTests`: a window in the wall at z -1.5 (x -0.5 to 0.5, y 1 to 2), seen from
    /// (0, 1.5, 0) looking along -z with a focal length of 1000 pixels, so the window's right edge is at x 0.674.
    private func rules() throws -> HVACCandidateRoomRules {
        let window = try AirflowTestRooms.verticalSurface(.window, center: SIMD3(0, 1.5, -1.5), width: 1.0, height: 1.0, yaw: 0)
        let geometry = RoomGeometry(
            source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5) + [window],
            objects: [], capturedAt: AirflowTestRooms.date
        )
        return try XCTUnwrap(HVACCandidateRoomRules(geometry: geometry))
    }

    private var camera: CapturedCamera {
        var pose = matrix_identity_float4x4
        pose.columns.3 = SIMD4<Float>(0, 1.5, 0, 1)
        return CapturedCamera(
            cameraToWorld: pose, intrinsics: simd_float3x3(columns: (SIMD3(1000, 0, 0), SIMD3(0, 1000, 0), SIMD3(960, 720, 1))),
            imageResolution: SIMD2(1920, 1440)
        )
    }

    private func box(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> HVACImageCandidate {
        HVACImageCandidate(topLeft: CGPoint(x: x0, y: y0), topRight: CGPoint(x: x1, y: y0), bottomRight: CGPoint(x: x1, y: y1), bottomLeft: CGPoint(x: x0, y: y1), visionConfidence: 0.9)
    }

    func testAWindowsRectanglesNeverTakeTheSlotsOfAVentBesideIt() throws {
        // The finger on the wall just right of the window's edge.
        let area = ScanTapPictureSearchArea(
            region: CGRect(x: 0.55, y: 0.35, width: 0.3, height: 0.3), tapImagePoint: CGPoint(x: 0.69, y: 0.5),
            reachPixels: 31, imageSize: CGSize(width: 1920, height: 1440)
        )
        // Seven parts of the window's frame and panes, their middles on the window, all holding the finger.
        let window = (0..<7).map { step in box(0.62, 0.45 - CGFloat(step) * 0.005, 0.70, 0.55 + CGFloat(step) * 0.005) }
        // The vent on the wall, 10 pixels right of the finger.
        let vent = box(0.69 + 10.0 / 1920, 0.47, 0.75, 0.53)
        XCTAssertFalse(ScanTapPictureSearch.atTheFinger(window + [vent], in: area).contains(vent), "the limit alone fills with the window")
        let kept = ScanTapPictureSearch.atTheFinger(window + [vent], in: area, camera: camera, rules: try rules())
        XCTAssertEqual(kept.kept, [vent])
        XCTAssertEqual(kept.droppedOnOpenings, 7)
    }

    func testWithoutARoomModelNothingIsDroppedFirst() {
        let area = ScanTapPictureSearchArea(
            region: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), tapImagePoint: CGPoint(x: 0.5, y: 0.5),
            reachPixels: 31, imageSize: CGSize(width: 1920, height: 1440)
        )
        let vent = box(0.47, 0.47, 0.53, 0.53)
        let kept = ScanTapPictureSearch.atTheFinger([vent], in: area, camera: camera, rules: nil)
        XCTAssertEqual(kept.kept, [vent])
        XCTAssertEqual(kept.droppedOnOpenings, 0)
    }
}

final class ScanTapAfterPictureSearchTests: XCTestCase {
    private func square(_ x: Float, _ y: Float, side: Float = 100) -> [SIMD2<Float>] {
        [SIMD2(x, y), SIMD2(x + side, y), SIMD2(x + side, y + side), SIMD2(x, y + side)]
    }

    private func option(_ corners: [SIMD2<Float>], id: UUID = UUID()) -> ScanTapOption {
        ScanTapOption(candidateID: id, screenCorners: corners, screenCenter: corners.reduce(SIMD2(0, 0), +) / 4, roomCenter: SIMD3(0, 2.7, 0), seenByVentModel: 0, sightings: 1)
    }

    private func tap(_ x: Float, _ y: Float, at time: TimeInterval, room: SIMD3<Float>? = nil, facing: SIMD3<Float>? = nil) -> ScanTap {
        ScanTap(time: time, screenPoint: SIMD2(x, y), roomPoint: room, viewDirection: facing)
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
        let ahead = SIMD3<Float>(0, 0.3, -1)
        let first = ScanTapBringUpRule.after(tap(600, 600, at: 10, room: SIMD3(0, 2.7, 0), facing: ahead), earlier: [], options: [hidden])
        let second = ScanTapBringUpRule.after(tap(606, 603, at: 10.4, room: SIMD3(0, 2.7, -1.2), facing: ahead), earlier: first.taps, options: [hidden])
        XCTAssertEqual(second.broughtUp, hidden.candidateID)
    }

    /// Review 1, minor 5: the same point of the screen after the iPad turned is another place in the room.
    func testTapsOnTheSamePointOfTheScreenAfterATurnAreNotOnOneSpot() {
        let hidden = option(square(560, 560))
        let turn = (ScanTapBringUpConstants.maximumTurnDegrees + 10) * .pi / 180
        let first = ScanTapBringUpRule.after(tap(600, 600, at: 10, room: SIMD3(0, 2.7, 0), facing: SIMD3(0, 0, -1)), earlier: [], options: [hidden])
        let second = ScanTapBringUpRule.after(
            tap(600, 600, at: 10.4, room: SIMD3(1.5, 2.7, 0), facing: SIMD3(sin(turn), 0, -cos(turn))), earlier: first.taps, options: [hidden]
        )
        XCTAssertNil(second.broughtUp)
        XCTAssertEqual(second.repeatedTaps, 1)
        // A small wobble of the hand still counts.
        let wobble = (ScanTapBringUpConstants.maximumTurnDegrees / 2) * .pi / 180
        let steady = ScanTapBringUpRule.after(
            tap(600, 600, at: 10.4, room: SIMD3(1.5, 2.7, 0), facing: SIMD3(sin(wobble), 0, -cos(wobble))), earlier: first.taps, options: [hidden]
        )
        XCTAssertEqual(steady.broughtUp, hidden.candidateID)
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
            pictureSearch: .ran(found: 5, atFinger: 3, placed: 2)
        )
        XCTAssertEqual(
            ran.line,
            "vent taps found no candidate there taps=2 hidden=12 onScreen=4 nearestPoints=85 leftOutPoints=6 leftOutReason=sameAsAnother "
                + "pictureSearch=ran found=5 atFinger=3 placed=2"
        )
        // Review 1, minor 4: a search that failed says so, apart from one that found nothing.
        let failed = ScanTapNothingThere(taps: 2, hidden: 1, onScreen: 1, nearestPoints: 40, leftOutPoints: nil, leftOutReason: nil, pictureSearch: .notRun(.failed))
        XCTAssertTrue(failed.line.hasSuffix(" pictureSearch=failed"))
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
        XCTAssertEqual(reasons[besideTheOutlined.id], "partOfAnother", "a slat of the outlined vent stays out")
        XCTAssertEqual(reasons[saved.id], "savedVent")
        XCTAssertEqual(reasons[onTheWindow.id], "onWindowOrDoor")
        XCTAssertEqual(reasons[tiny.id], "tooSmall")
    }

    /// Review 1, minor 8: the widening never brings up what the list counts as the same thing as an outlined vent.
    func testTheSameThingAsAnOutlinedVentStaysOut() throws {
        let outlined = candidate(SIMD3(1.0, 2.2, -1.49), side: 0.3, model: 1, sightings: 20)
        // Smaller and off its line, so not a part of it: the same thing seen again, 10 cm from its middle.
        var secondLook = candidate(SIMD3(1.07, 2.27, -1.49), side: 0.2, model: 1, sightings: 2)
        secondLook.heightMeters = 0.12
        let result = HVACHiddenCandidatePool.explained(
            carried: [], tracked: [outlined, secondLook], dismissed: [], outlined: [outlined], ventSpots: [], rules: nil,
            liveOpenings: [try window()], broughtUp: []
        )
        XCTAssertTrue(result.kept.isEmpty)
        XCTAssertEqual(result.leftOut.first { $0.candidate.id == secondLook.id }?.reason, "sameAsAnother")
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
