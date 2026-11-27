import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 115 (the owner: "if someone repeatedly taps in a spot where rectangle finder says something might be ... pop up
/// the vent thing if you can detect it there"): taps again and again on one spot of the camera view during the scan
/// bring up the outline of a candidate the scan keeps hidden there.
final class ScanTapBringUpTests: XCTestCase {
    private func square(_ x: Float, _ y: Float, side: Float = 100) -> [SIMD2<Float>] {
        [SIMD2(x, y), SIMD2(x + side, y), SIMD2(x + side, y + side), SIMD2(x, y + side)]
    }

    private func option(
        _ corners: [SIMD2<Float>], id: UUID = UUID(), room: SIMD3<Float> = SIMD3(0, 2.7, 0), model: Int = 0, sightings: Int = 5
    ) -> ScanTapOption {
        ScanTapOption(
            candidateID: id, screenCorners: corners, screenCenter: corners.reduce(SIMD2(0, 0), +) / 4, roomCenter: room,
            seenByVentModel: model, sightings: sightings
        )
    }

    private func tap(_ x: Float, _ y: Float, at time: TimeInterval, room: SIMD3<Float>? = nil) -> ScanTap {
        ScanTap(time: time, screenPoint: SIMD2(x, y), roomPoint: room)
    }

    func testOneTapBringsUpNothing() {
        let hidden = option(square(100, 100))
        let outcome = ScanTapBringUpRule.after(tap(150, 150, at: 10), earlier: [], options: [hidden])
        XCTAssertNil(outcome.broughtUp)
        XCTAssertEqual(outcome.repeatedTaps, 1)
        XCTAssertEqual(outcome.taps.count, 1, "the tap is kept for the next one")
    }

    func testASecondTapOnTheSameSpotBringsUpTheCandidateThere() {
        let hidden = option(square(100, 100))
        let first = ScanTapBringUpRule.after(tap(150, 150, at: 10), earlier: [], options: [hidden])
        let second = ScanTapBringUpRule.after(tap(160, 145, at: 11.5), earlier: first.taps, options: [hidden])
        XCTAssertEqual(second.broughtUp, hidden.candidateID)
        XCTAssertEqual(second.repeatedTaps, 2)
        XCTAssertTrue(second.taps.isEmpty, "once one is brought up the taps start over, so the next tap keeps it")
    }

    func testTapsTooFarApartInTimeDoNotCount() {
        let hidden = option(square(100, 100))
        let first = ScanTapBringUpRule.after(tap(150, 150, at: 10), earlier: [], options: [hidden])
        let late = ScanTapBringUpRule.after(tap(150, 150, at: 10 + ScanTapBringUpConstants.withinSeconds + 0.1), earlier: first.taps, options: [hidden])
        XCTAssertNil(late.broughtUp)
        XCTAssertEqual(late.repeatedTaps, 1)
        XCTAssertEqual(late.taps.count, 1, "the old tap is let go")
    }

    func testTapsInDifferentPlacesDoNotCount() {
        let hidden = option(square(100, 100))
        let elsewhere = ScanTapBringUpRule.after(tap(600, 700, at: 10), earlier: [], options: [hidden])
        let here = ScanTapBringUpRule.after(tap(150, 150, at: 11), earlier: elsewhere.taps, options: [hidden])
        XCTAssertNil(here.broughtUp)
        XCTAssertEqual(here.repeatedTaps, 1)
    }

    func testTheSamePlaceInTheRoomCountsWhenTheCameraMovedBetweenTaps() {
        let hidden = option(square(400, 400), room: SIMD3(1, 2.7, 0))
        // The iPad turned: the same spot of the ceiling is now somewhere else on the screen.
        let first = ScanTapBringUpRule.after(tap(150, 150, at: 10, room: SIMD3(1.05, 2.7, 0)), earlier: [], options: [hidden])
        let second = ScanTapBringUpRule.after(tap(450, 440, at: 11, room: SIMD3(1.0, 2.7, 0.05)), earlier: first.taps, options: [hidden])
        XCTAssertEqual(second.broughtUp, hidden.candidateID)
    }

    func testNothingThereBringsUpNothingAndKeepsTheTaps() {
        let hidden = option(square(100, 100))
        let first = ScanTapBringUpRule.after(tap(600, 600, at: 10), earlier: [], options: [hidden])
        let second = ScanTapBringUpRule.after(tap(605, 600, at: 11), earlier: first.taps, options: [hidden])
        XCTAssertNil(second.broughtUp)
        XCTAssertEqual(second.repeatedTaps, 2)
        XCTAssertEqual(second.taps.count, 2)
        // A rectangle found there a moment later comes up with the next tap.
        let found = option(square(560, 560))
        let third = ScanTapBringUpRule.after(tap(602, 598, at: 12), earlier: second.taps, options: [hidden, found])
        XCTAssertEqual(third.broughtUp, found.candidateID)
    }

    func testATapJustBesideASmallOutlineReachesIt() {
        let small = option(square(100, 100, side: 20))
        let first = ScanTapBringUpRule.after(tap(130, 110, at: 10), earlier: [], options: [small])
        let second = ScanTapBringUpRule.after(tap(132, 112, at: 10.5), earlier: first.taps, options: [small])
        XCTAssertEqual(second.broughtUp, small.candidateID, "a finger is wider than a far vent")
        let tooFar = ScanTapBringUpRule.candidate(at: tap(100 + 20 + ScanTapBringUpConstants.reachPoints + 5, 110, at: 0), among: [small])
        XCTAssertNil(tooFar)
    }

    /// Review 2, minor 6: the outline that comes up sits under the finger. A candidate whose middle is near where the
    /// tap landed in the room, but whose outline is far from the finger on the screen, doesn't come up.
    func testOnlyAnOutlineUnderTheFingerComesUp() {
        let far = option(square(500, 500), room: SIMD3(0, 2.7, 0))
        XCTAssertNil(ScanTapBringUpRule.candidate(at: tap(150, 150, at: 0, room: SIMD3(0.05, 2.7, 0)), among: [far]))
    }

    func testTheOneUnderTheTapWinsThenTheOneTheVentModelSawThenTheNearest() {
        let tapPoint = tap(150, 150, at: 0)
        let beside = option(square(160, 100), model: 5)
        let under = option(square(100, 100), model: 0)
        XCTAssertEqual(ScanTapBringUpRule.candidate(at: tapPoint, among: [beside, under]), under.candidateID, "under the finger first")

        let rectanglesOnly = option(square(120, 120), model: 0, sightings: 30)
        let modelSaw = option(square(90, 90, side: 120), model: 1, sightings: 3)
        XCTAssertEqual(ScanTapBringUpRule.candidate(at: tapPoint, among: [rectanglesOnly, modelSaw]), modelSaw.candidateID)

        let near = option(square(110, 110, side: 80))
        let off = option(square(60, 60, side: 100))
        XCTAssertEqual(ScanTapBringUpRule.candidate(at: tapPoint, among: [off, near]), near.candidateID, "the nearer middle")
    }

    func testOldTapsAreLetGoAndTheListStaysShort() {
        var taps: [ScanTap] = []
        for index in 0..<40 {
            taps = ScanTapBringUpRule.after(tap(Float(index * 50), 900, at: 10 + Double(index) * 0.05), earlier: taps, options: []).taps
        }
        XCTAssertLessThanOrEqual(taps.count, ScanTapBringUpConstants.maximumKept)
    }

    func testTheOptionsAreTheCandidatesTheCameraShowsLeavingOutTheOutlinedOnes() throws {
        func candidate(_ x: Float, _ z: Float, model: Int = 0) -> HVACCandidate {
            var c = HVACCandidate(
                center: CodableVector3(x: x, y: 2.7, z: z), normal: CodableVector3(x: 0, y: -1, z: 0),
                widthMeters: 0.4, heightMeters: 0.3, observationCount: 6, positionSpreadMeters: 0.02,
                meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 1, status: .tracking,
                widthDirection: CodableVector3(x: 1, y: 0, z: 0)
            )
            c.seenByDetector = model
            return c
        }
        let camera = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))
        let hidden = candidate(0.2, 0, model: 1), outlined = candidate(-0.5, 0), outOfView = candidate(9, 0)
        let options = ScanTapBringUpRule.options(candidates: [hidden, outlined, outOfView], camera: camera, excluding: [outlined.id])
        XCTAssertEqual(options.map(\.candidateID), [hidden.id])
        let only = try XCTUnwrap(options.first)
        XCTAssertEqual(only.screenCorners.count, 4)
        XCTAssertEqual(only.seenByVentModel, 1)
        XCTAssertEqual(only.sightings, 6)
        XCTAssertEqual(only.roomCenter, hidden.center.simd)
        // A double tap on its middle brings it up.
        let first = ScanTapBringUpRule.after(ScanTap(time: 1, screenPoint: only.screenCenter, roomPoint: nil), earlier: [], options: options)
        let second = ScanTapBringUpRule.after(ScanTap(time: 1.4, screenPoint: only.screenCenter, roomPoint: nil), earlier: first.taps, options: options)
        XCTAssertEqual(second.broughtUp, hidden.id)
    }

    func testTheFlightRecorderLineSaysWhatWasFound() {
        var c = HVACCandidate(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000115") ?? UUID(),
            center: CodableVector3(x: 1, y: 2.5, z: -0.5), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.4, heightMeters: 0.25, observationCount: 7, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 1, status: .tracking
        )
        c.seenByDetector = 1
        c.detectorConfidence = 0.55
        XCTAssertEqual(
            ScanTapBringUpRule.recorderLine(c, taps: 2),
            "vent tap brought up a candidate candidate=00000000-0000-4000-8000-000000000115 taps=2 source=rectangle status=tracking "
                + "sightings=7 seenByDetector=1 detectorConfidence=0.55 size=0.40x0.25"
        )
        XCTAssertEqual(ScanTapBringUpRule.nothingThereLine(taps: 2), "vent taps found no candidate there taps=2")
    }
}

final class ScanTapBringUpPlannerTests: XCTestCase {
    private let camera = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))

    private func candidate(_ x: Float, sightings: Int) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: x, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.4, heightMeters: 0.3, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 1, status: .tracking,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    func testABroughtUpCandidateIsOutlinedFullyDrawnAndATapMarksItAsAnyOutline() throws {
        let hidden = candidate(0.1, sightings: 2)
        let none = VentHighlightPlanner.scanHighlights(candidates: [hidden], isSure: { _ in false }, level: { _ in .low }, camera: camera, marked: [])
        XCTAssertTrue(none.isEmpty, "hidden as before")
        let shown = VentHighlightPlanner.scanHighlights(
            candidates: [hidden], isSure: { _ in false }, level: { _ in .low }, camera: camera, marked: [], broughtUp: [hidden.id]
        )
        let outline = try XCTUnwrap(shown.first)
        XCTAssertEqual(outline.candidateID, hidden.id)
        XCTAssertEqual(outline.style, .likely, "drawn as a found vent is")
        XCTAssertEqual(outline.opacity, 1, "fully drawn: the person asked for it")
        XCTAssertFalse(outline.isMarked, "brought up is not kept: one more tap keeps it")
        let marked = VentHighlightPlanner.scanHighlights(
            candidates: [hidden], isSure: { _ in false }, level: { _ in .low }, camera: camera, marked: [hidden.id], broughtUp: [hidden.id]
        )
        XCTAssertEqual(marked.first?.isMarked, true)
    }
}

final class HVACCandidateBroughtUpByTapsTests: XCTestCase {
    func testTheFactIsWrittenOnlyWhenTrueAndOlderFilesStillRead() throws {
        var candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.4, heightMeters: 0.3, observationCount: 3, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 1, status: .tracking
        )
        let plain = String(decoding: try JSONEncoder().encode(candidate), as: UTF8.self)
        XCTAssertFalse(plain.contains("broughtUpByTaps"))
        XCTAssertNil(try JSONDecoder().decode(HVACCandidate.self, from: Data(plain.utf8)).broughtUpByTaps)
        candidate.broughtUpByTaps = true
        let data = try JSONEncoder().encode(candidate)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"broughtUpByTaps\":true"))
        XCTAssertEqual(try JSONDecoder().decode(HVACCandidate.self, from: data), candidate)
    }

    func testTheMarkIsCarriedOntoTheSearchsOwnCopies() {
        let a = UUID(), b = UUID()
        func make(_ id: UUID) -> HVACCandidate {
            HVACCandidate(
                id: id, center: CodableVector3(x: 0, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
                widthMeters: 0.4, heightMeters: 0.3, observationCount: 3, positionSpreadMeters: 0.02,
                meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 1, status: .tracking
            )
        }
        let stamped = HVACBroughtUpByTaps.stamp([make(a), make(b)], with: [b])
        XCTAssertNil(stamped[0].broughtUpByTaps)
        XCTAssertEqual(stamped[1].broughtUpByTaps, true)
    }

    func testAVentSavedFromSuchACandidateSaysSoInItsProvenance() throws {
        let record = VentDetectionRecord(source: .rectangle, candidateID: UUID(), broughtUpByTaps: true)
        let data = try JSONEncoder().encode(record)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"broughtUpByTaps\":true"))
        XCTAssertEqual(try JSONDecoder().decode(VentDetectionRecord.self, from: data), record)
        let plain = VentDetectionRecord(source: .detector, candidateID: UUID())
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("broughtUpByTaps"))
    }
}
