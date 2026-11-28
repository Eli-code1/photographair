import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 130 (plan A4, section 4e): the numbers that score the vent outlines of one scan, on made up sightings. The
/// outlines are drawn by the real scan planner (`VentHighlightPlanner.scanHighlights`, so one outline per spot and the
/// cap of six run too) from a made up camera, as the scan draws them.
final class VentOutlineScoreTests: XCTestCase {
    private func candidate(
        _ x: Float, _ z: Float, size: Float = 0.4, sightings: Int = 6, firstSeen: TimeInterval = 100, id: UUID = UUID()
    ) -> HVACCandidate {
        HVACCandidate(
            id: id, center: CodableVector3(x: x, y: 2.7, z: z), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: size, heightMeters: size, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.5, firstSeen: firstSeen, lastSeen: firstSeen + 1, status: .tracking,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    /// Low in the room, looking straight up at the ceiling: every candidate near the middle is in view.
    private let lookingUp = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))
    /// Looking along the floor, away from the ceiling: no candidate is in view.
    private let lookingAway = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 0.2, 5), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))

    /// The scan's outlines, every candidate sure, as the scan draws them.
    private func outlines(_ candidates: [HVACCandidate], camera: ViewCamera? = nil, broughtUp: Set<UUID> = []) -> [VentHighlight] {
        VentHighlightPlanner.scanHighlights(
            candidates: candidates, isSure: { _ in true }, level: { _ in .high }, camera: camera ?? lookingUp, marked: [], broughtUp: broughtUp
        )
    }

    /// One refresh: the scan's outlines of the candidates, handed to the score.
    private func refresh(_ score: inout VentOutlineScore, _ candidates: [HVACCandidate], camera: ViewCamera? = nil, broughtUp: Set<UUID> = [], at time: TimeInterval) {
        let camera = camera ?? lookingUp
        score.drawn(outlines(candidates, camera: camera, broughtUp: broughtUp), candidates: candidates, camera: camera, broughtUp: broughtUp, at: time)
    }

    private func values(_ line: String) -> [String: String] {
        var result: [String: String] = [:]
        for token in line.dropFirst(VentOutlineScore.linePrefix.count).split(separator: " ") {
            let parts = token.split(separator: "=", maxSplits: 1)
            XCTAssertEqual(parts.count, 2, "every word after the prefix is key=value: \(token)")
            if parts.count == 2 { result[String(parts[0])] = String(parts[1]) }
        }
        return result
    }

    func testAScanWithNoOutlinesSaysSoAndLeavesOutTheTimes() {
        let score = VentOutlineScore(startedAt: 90)
        XCTAssertEqual(
            score.recorderLine(marked: [], build: 103, copy: .release, ended: .finished),
            "vent score: build=103 copy=release ended=finished shown=0 kept=0 rejected=0 takenBack=0 added=0 cameBack=0"
        )
        XCTAssertEqual(
            score.recorderLine(marked: [], build: nil, copy: .dev, ended: .cancelled),
            "vent score: copy=dev ended=cancelled shown=0 kept=0 rejected=0 takenBack=0 added=0 cameBack=0",
            "a build the app can't tell is left out, as in the visit score line"
        )
        XCTAssertEqual(values(score.recorderLine(marked: [], build: 103, copy: .release, ended: .failed))["ended"], "failed")
    }

    func testTheBuildIsTheArchivesOwnOrElseTheNewestReleaseNotesEntrys() {
        XCTAssertEqual(CO2GuideVisitMeasures.buildNumber(bundleBuild: "103", newestNotesBuild: 102), 103, "an archive")
        XCTAssertEqual(CO2GuideVisitMeasures.buildNumber(bundleBuild: "1", newestNotesBuild: 102), 102, "a dev copy says 1")
        XCTAssertEqual(CO2GuideVisitMeasures.buildNumber(bundleBuild: nil, newestNotesBuild: 102), 102)
        XCTAssertNil(CO2GuideVisitMeasures.buildNumber(bundleBuild: "x", newestNotesBuild: nil))
        XCTAssertEqual(CO2GuideVisitMeasures.buildNumber(bundleBuild: "1", newestNotesBuild: nil), 1)
    }

    func testADevCopyIsMarkedSoItIsNeverTakenForTheArchiveOfItsBuild() {
        // Review 2, minor 1: task 127's rule. A dev copy says build 1 and takes the newest release notes entry's number.
        // Review 2 of task 131, m1: by the build's configuration, the same rule as the visit line's.
        XCTAssertEqual(CO2GuideVisitMeasures.copy(isDebugBuild: true), .dev)
        XCTAssertEqual(CO2GuideVisitMeasures.copy(isDebugBuild: false), .release)
        let line = VentOutlineScore(startedAt: 90).recorderLine(marked: [], build: 102, copy: .dev, ended: .finished)
        XCTAssertTrue(line.hasPrefix("vent score: build=102 copy=dev ended=finished "), line)
    }

    func testEachOutlineCountsOnceAndTheTapsSayWhatHappenedToIt() {
        let a = candidate(0, 0), b = candidate(0.6, 0), c = candidate(-0.6, 0), d = candidate(0, 0.6)
        var score = VentOutlineScore(startedAt: 90)
        for step in 0..<5 { refresh(&score, [a, b, c, d], at: 101 + Double(step) * 0.066) }
        // A is kept (tapped), B is tapped and its check takes the mark back, C is marked and then gets the X (the X
        // takes the mark with it), D is left alone.
        score.marked(a.id)
        score.marked(b.id)
        score.unmarked(b.id)
        score.marked(c.id)
        score.dismissed(c.id)
        refresh(&score, [a, b, d], at: 102)
        let summary = score.summary(marked: [a.id])
        XCTAssertEqual(summary.shown, 4)
        XCTAssertEqual(summary.kept, 1)
        XCTAssertEqual(summary.rejected, 1)
        XCTAssertEqual(summary.takenBack, 1)
        XCTAssertEqual(summary.added, 0)
        XCTAssertEqual(summary.cameBack, 0, "the X took C away; it did not go by itself")
    }

    func testAMarkTakenBackAndGivenAgainIsKept() {
        let a = candidate(0, 0)
        var score = VentOutlineScore(startedAt: 90)
        refresh(&score, [a], at: 101)
        score.marked(a.id)
        score.unmarked(a.id)
        score.marked(a.id)
        let summary = score.summary(marked: [a.id])
        XCTAssertEqual(summary.kept, 1)
        XCTAssertEqual(summary.takenBack, 0)
    }

    func testAnOutlineThatGoesBecauseItsMarkWasTakenBackDidNotComeAndGo() {
        // A marked outline stays drawn when it stops being sure or likely; taking the mark back lets it go, by the
        // person's tap, as the X does.
        let a = candidate(0, 0)
        var score = VentOutlineScore(startedAt: 90)
        refresh(&score, [a], at: 101)
        score.marked(a.id)
        score.unmarked(a.id)
        refresh(&score, [], at: 102)
        refresh(&score, [a], at: 104)
        XCTAssertEqual(score.summary(marked: []).cameBack, 0)
        XCTAssertEqual(score.summary(marked: []).takenBack, 1)
    }

    func testAVentBroughtUpByTapsIsAddedAndNotOneTheAppShowedByItself() {
        let own = candidate(0, 0), missed = candidate(0.6, 0.3)
        var score = VentOutlineScore(startedAt: 90)
        refresh(&score, [own], at: 101)
        score.broughtUp(missed.id)
        refresh(&score, [own, missed], broughtUp: [missed.id], at: 105)
        score.marked(missed.id)
        let summary = score.summary(marked: [missed.id])
        XCTAssertEqual(summary.shown, 1, "only what the app outlined by itself")
        XCTAssertEqual(summary.added, 1)
        XCTAssertEqual(summary.kept, 0, "kept counts the app's own outlines")
        XCTAssertEqual(summary.timed.count, 1, "a brought up outline is not timed: the taps decided when it showed")
    }

    func testABringUpCountsEvenWhenNoRefreshDrewItBeforeTheScanEnded() {
        var score = VentOutlineScore(startedAt: 90)
        score.broughtUp(UUID())
        XCTAssertEqual(score.summary(marked: []).added, 1)
    }

    func testAnOutlineTheAppHadShownAndTapsBroughtBackUpIsShownAndAdded() {
        let a = candidate(0, 0)
        var score = VentOutlineScore(startedAt: 90)
        refresh(&score, [a], at: 101)
        refresh(&score, [], at: 102)
        score.broughtUp(a.id)
        refresh(&score, [a], broughtUp: [a.id], at: 104)
        let summary = score.summary(marked: [])
        XCTAssertEqual(summary.shown, 1)
        XCTAssertEqual(summary.added, 1)
        XCTAssertEqual(summary.cameBack, 1, "it went while in view, and came back")
    }

    func testSecondsFromFirstSeenToOutlinedWithTheMedianAndTheLargest() {
        let a = candidate(0, 0, firstSeen: 100), b = candidate(0.6, 0, firstSeen: 100), c = candidate(-0.6, 0, firstSeen: 101)
        var score = VentOutlineScore(startedAt: 90)
        score.drawn(outlines([a]), candidates: [a, b, c], camera: lookingUp, broughtUp: [], at: 101.4)
        score.drawn(outlines([a, c]), candidates: [a, b, c], camera: lookingUp, broughtUp: [], at: 102)
        refresh(&score, [a, b, c], at: 103.9)
        // Drawn again later: the first time it was outlined counts.
        refresh(&score, [a, b, c], at: 110)
        let summary = score.summary(marked: [])
        assertClose(summary.timed.sorted(), [1.0, 1.4, 3.9])
        XCTAssertEqual(summary.secondsToOutline ?? -1, 1.4, accuracy: 0.0001)
        XCTAssertEqual(summary.secondsToOutlineMax ?? -1, 3.9, accuracy: 0.0001)
        let line = values(score.recorderLine(marked: [], build: 103, copy: .release, ended: .finished))
        XCTAssertEqual(line["secondsToOutline"], "1.4s")
        XCTAssertEqual(line["secondsToOutlineMax"], "3.9s")
        XCTAssertEqual(line["shown"], "3")
    }

    func testTheMedianOfAnEvenCountIsTheMiddleOfTheTwoMiddleOnes() {
        let a = candidate(0, 0, firstSeen: 100), b = candidate(0.6, 0, firstSeen: 100)
        var score = VentOutlineScore(startedAt: 90)
        score.drawn(outlines([a]), candidates: [a, b], camera: lookingUp, broughtUp: [], at: 101)
        refresh(&score, [a, b], at: 102)
        let summary = score.summary(marked: [])
        XCTAssertEqual(summary.secondsToOutline ?? -1, 1.5, accuracy: 0.0001)
        XCTAssertEqual(summary.secondsToOutlineMax ?? -1, 2.0, accuracy: 0.0001)
    }

    func testAnOutlineWhoseFirstSightingIsNotOfThisScanCountsInNothing() {
        // Review 1, important 1: seen before this scan started (a candidate of the capture before, on a Scan Again),
        // or at a time after the outline (another launch's clock, from a file).
        let early = candidate(0, 0, firstSeen: 40), late = candidate(0.6, 0, firstSeen: 500)
        var score = VentOutlineScore(startedAt: 90)
        refresh(&score, [early, late], at: 101)
        score.marked(early.id)
        score.unmarked(late.id)
        score.dismissed(late.id)
        refresh(&score, [], at: 102)
        refresh(&score, [early, late], at: 103)
        let summary = score.summary(marked: [early.id])
        XCTAssertEqual(summary.shown, 0)
        XCTAssertEqual(summary.kept, 0)
        XCTAssertEqual(summary.rejected, 0)
        XCTAssertEqual(summary.takenBack, 0)
        XCTAssertEqual(summary.cameBack, 0)
        XCTAssertTrue(summary.timed.isEmpty)
        let line = values(score.recorderLine(marked: [early.id], build: 103, copy: .release, ended: .finished))
        XCTAssertNil(line["secondsToOutline"])
        XCTAssertNil(line["secondsToOutlineMax"])
    }

    func testOutlinesShowOnlyWhileThisRoomsVentSearchRuns() {
        // Review 1: on a Scan Again the vent search starts again only once the new capture has room data; until then
        // the room's memory still holds the capture before, whose places mean nothing in the new session.
        let room = UUID(), other = UUID()
        XCTAssertTrue(VentHighlightPlanner.scanOutlinesMayShow(searchIsRunning: true, searchRoomID: room, roomID: room))
        XCTAssertFalse(VentHighlightPlanner.scanOutlinesMayShow(searchIsRunning: false, searchRoomID: room, roomID: room))
        XCTAssertFalse(VentHighlightPlanner.scanOutlinesMayShow(searchIsRunning: true, searchRoomID: other, roomID: room))
        XCTAssertFalse(VentHighlightPlanner.scanOutlinesMayShow(searchIsRunning: true, searchRoomID: nil, roomID: room))
    }

    func testAnOutlineThatGoesWhileInViewAndComesBackCountsOnceHoweverOftenItFlickers() {
        let a = candidate(0, 0), b = candidate(0.6, 0)
        var score = VentOutlineScore(startedAt: 90)
        refresh(&score, [a, b], at: 101)
        for step in 0..<4 {
            // A leaves the list and comes back four times while the camera looks at it; B stays.
            score.drawn(outlines([b]), candidates: [a, b], camera: lookingUp, broughtUp: [], at: 102 + Double(step))
            refresh(&score, [a, b], at: 102.5 + Double(step))
        }
        XCTAssertEqual(score.summary(marked: []).cameBack, 1)
        XCTAssertEqual(values(score.recorderLine(marked: [], build: 103, copy: .release, ended: .finished))["cameBack"], "1")
    }

    func testAnOutlineSwappedForAnotherOnTheSameSpotDidNotComeAndGo() {
        // Review 1, important 2: one grille gives a slat and the whole grille. The planner draws one outline per spot
        // (the bigger), and the selection flips between them, so an outline stands on the grille the whole time.
        let slat = candidate(0, 0, size: 0.2), whole = candidate(0.02, 0, size: 0.5)
        var score = VentOutlineScore(startedAt: 90)
        refresh(&score, [slat], at: 101)
        XCTAssertEqual(outlines([slat, whole]).map(\.candidateID), [whole.id], "one outline per spot, the bigger")
        for step in 0..<2 {
            refresh(&score, [slat, whole], at: 102 + Double(step) * 2)
            refresh(&score, [slat], at: 103 + Double(step) * 2)
        }
        let summary = score.summary(marked: [])
        XCTAssertEqual(summary.shown, 2, "two candidates, both outlined by the app")
        XCTAssertEqual(summary.cameBack, 0)
    }

    func testAnOutlinePushedOutByTheCapOfSixAndBackCameAndWent() {
        // Six outlines across the ceiling, then a seventh nearer the middle of the picture takes the place of the
        // farthest one, which still shows in the picture with no outline.
        let six = [candidate(-0.6, -0.5), candidate(0, -0.5), candidate(0.6, -0.5), candidate(-0.6, 0.5), candidate(0, 0.5), candidate(0.85, 0.75)]
        let seventh = candidate(0, 0)
        var score = VentOutlineScore(startedAt: 90)
        refresh(&score, six, at: 101)
        XCTAssertEqual(outlines(six).count, 6)
        let withSeventh = outlines(six + [seventh])
        XCTAssertEqual(withSeventh.count, VentHighlightPlanner.maximumShown)
        XCTAssertFalse(withSeventh.contains { $0.candidateID == six[5].id }, "the farthest from the middle is left out")
        refresh(&score, six + [seventh], at: 102)
        refresh(&score, six, at: 103)
        XCTAssertEqual(score.summary(marked: []).cameBack, 1)
        XCTAssertEqual(score.summary(marked: []).shown, 7)
    }

    func testAnOutlineThatLeavesThePictureAndComesBackIsNotCounted() {
        let a = candidate(0, 0)
        var score = VentOutlineScore(startedAt: 90)
        refresh(&score, [a], at: 101)
        // The iPad turns away: the outline goes because the vent is out of the picture.
        refresh(&score, [a], camera: lookingAway, at: 102)
        refresh(&score, [a], at: 104)
        XCTAssertEqual(score.summary(marked: []).cameBack, 0)
    }

    func testAnOutlineThatGoesBecauseACornerIsBehindTheCameraIsNotCounted() throws {
        // Review 1, minor 3: standing right under the edge of a ceiling vent, its middle in the picture and its near
        // corners behind the camera. The planner draws no outline then, so its going is not a flicker.
        let a = candidate(0, 0)
        let underItsEdge = ViewCamera.looking(from: SIMD3(0, 2.55, 0.15), at: SIMD3(0, 2.7, -0.5), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))
        let middle = try XCTUnwrap(underItsEdge.project(a.center.simd))
        XCTAssertTrue(middle.x >= 0 && middle.y >= 0 && middle.x <= 820 && middle.y <= 1180, "its middle is in the picture")
        XCTAssertTrue(outlines([a], camera: underItsEdge).isEmpty, "a corner is behind the camera, so no outline")
        XCTAssertFalse(VentHighlightPlanner.isDrawable(a, camera: underItsEdge))
        XCTAssertTrue(VentHighlightPlanner.isDrawable(a, camera: lookingUp))
        var score = VentOutlineScore(startedAt: 90)
        refresh(&score, [a], at: 101)
        refresh(&score, [a], camera: underItsEdge, at: 102)
        refresh(&score, [a], at: 103)
        XCTAssertEqual(score.summary(marked: []).cameBack, 0)
    }

    func testAnOutlineWhoseCandidateLeftTheListIsJudgedAtItsLastPlace() {
        let a = candidate(0, 0)
        var score = VentOutlineScore(startedAt: 90)
        refresh(&score, [a], at: 101)
        // The candidate is no longer handed in, while the camera still looks at where it was.
        refresh(&score, [], at: 102)
        refresh(&score, [a], at: 103)
        XCTAssertEqual(score.summary(marked: []).cameBack, 1)
    }

    func testTheLineIsOneSummaryOfKeyValueWordsInAFixedOrderWithUnits() {
        let a = candidate(0, 0, firstSeen: 100)
        var score = VentOutlineScore(startedAt: 90)
        refresh(&score, [a], at: 101.25)
        score.marked(a.id)
        let line = score.recorderLine(marked: [a.id], build: 103, copy: .release, ended: .finished)
        XCTAssertTrue(line.hasPrefix("vent score: "))
        XCTAssertFalse(line.contains("\n"))
        let keys = line.dropFirst(VentOutlineScore.linePrefix.count).split(separator: " ").map { String($0.split(separator: "=")[0]) }
        XCTAssertEqual(keys, ["build", "copy", "ended", "shown", "kept", "rejected", "takenBack", "added", "cameBack", "secondsToOutline", "secondsToOutlineMax"])
        XCTAssertEqual(values(line)["build"], "103")
        XCTAssertEqual(values(line)["kept"], "1")
        XCTAssertEqual(values(line)["secondsToOutline"], "1.2s", "one decimal, with a point whatever the iPad's language, and the unit")
    }
}

private func assertClose(_ a: [Double], _ b: [Double], accuracy: Double = 0.0001, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
