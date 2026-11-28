import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 130 (plan A4, section 4e): the numbers that score the vent outlines of one scan, on made up sightings. The
/// outlines are drawn by the real planner from a made up camera, as the scan draws them.
final class VentOutlineScoreTests: XCTestCase {
    private func candidate(_ x: Float, _ z: Float, firstSeen: TimeInterval = 100, id: UUID = UUID()) -> HVACCandidate {
        HVACCandidate(
            id: id, center: CodableVector3(x: x, y: 2.7, z: z), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.4, heightMeters: 0.4, observationCount: 6, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.5, firstSeen: firstSeen, lastSeen: firstSeen + 1, status: .tracking,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    /// Low in the room, looking straight up at the ceiling: every candidate near the middle is in view.
    private let lookingUp = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 2.7, 0), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))
    /// Looking along the floor, away from the ceiling: no candidate is in view.
    private let lookingAway = ViewCamera.looking(from: SIMD3(0, 0.2, 0), at: SIMD3(0, 0.2, 5), verticalFOVRadians: 70 * .pi / 180, viewportSize: SIMD2(820, 1180))

    private func outlines(_ candidates: [HVACCandidate], camera: ViewCamera? = nil) -> [VentHighlight] {
        VentHighlightPlanner.highlights(candidates: candidates, camera: camera ?? lookingUp, marked: [])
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

    func testAScanWithNoOutlinesSaysSo() {
        let score = VentOutlineScore(startedAt: 90)
        XCTAssertEqual(
            score.recorderLine(marked: []),
            "vent score: shown=0 kept=0 rejected=0 takenBack=0 added=0 cameBack=0 secondsToOutline=none secondsToOutlineMax=none"
        )
    }

    func testEachOutlineCountsOnceAndTheTapsSayWhatHappenedToIt() {
        let a = candidate(0, 0), b = candidate(0.6, 0), c = candidate(-0.6, 0), d = candidate(0, 0.6)
        var score = VentOutlineScore(startedAt: 90)
        for step in 0..<5 {
            score.drawn(outlines([a, b, c, d]), candidates: [a, b, c, d], camera: lookingUp, broughtUp: [], at: 101 + Double(step) * 0.066)
        }
        // A is kept (tapped), B is tapped and its check takes the mark back, C is marked and then gets the X (the X
        // takes the mark with it), D is left alone.
        score.marked(a.id)
        score.marked(b.id)
        score.marked(c.id)
        score.dismissed(c.id)
        score.drawn(outlines([a, b, d]), candidates: [a, b, d], camera: lookingUp, broughtUp: [], at: 102)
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
        score.drawn(outlines([a]), candidates: [a], camera: lookingUp, broughtUp: [], at: 101)
        score.marked(a.id)
        score.marked(a.id)
        let summary = score.summary(marked: [a.id])
        XCTAssertEqual(summary.kept, 1)
        XCTAssertEqual(summary.takenBack, 0)
    }

    func testAVentBroughtUpByTapsIsAddedAndNotOneTheAppShowedByItself() {
        let own = candidate(0, 0), missed = candidate(0.6, 0.3)
        var score = VentOutlineScore(startedAt: 90)
        score.drawn(outlines([own]), candidates: [own], camera: lookingUp, broughtUp: [], at: 101)
        score.drawn(outlines([own, missed]), candidates: [own, missed], camera: lookingUp, broughtUp: [missed.id], at: 105)
        score.marked(missed.id)
        let summary = score.summary(marked: [missed.id])
        XCTAssertEqual(summary.shown, 1, "only what the app outlined by itself")
        XCTAssertEqual(summary.added, 1)
        XCTAssertEqual(summary.kept, 0, "kept counts the app's own outlines")
        XCTAssertEqual(summary.timed.count, 1, "a brought up outline is not timed: the taps decided when it showed")
    }

    func testAnOutlineTheAppHadShownAndTapsBroughtBackUpIsShownAndAdded() {
        let a = candidate(0, 0)
        var score = VentOutlineScore(startedAt: 90)
        score.drawn(outlines([a]), candidates: [a], camera: lookingUp, broughtUp: [], at: 101)
        score.drawn([], candidates: [a], camera: lookingUp, broughtUp: [], at: 102)
        score.drawn(outlines([a]), candidates: [a], camera: lookingUp, broughtUp: [a.id], at: 104)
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
        score.drawn(outlines([a, b, c]), candidates: [a, b, c], camera: lookingUp, broughtUp: [], at: 103.9)
        // Drawn again later: the first time it was outlined counts.
        score.drawn(outlines([a, b, c]), candidates: [a, b, c], camera: lookingUp, broughtUp: [], at: 110)
        let summary = score.summary(marked: [])
        assertClose(summary.timed.sorted(), [1.0, 1.4, 3.9])
        XCTAssertEqual(summary.secondsToOutline ?? -1, 1.4, accuracy: 0.0001)
        XCTAssertEqual(summary.secondsToOutlineMax ?? -1, 3.9, accuracy: 0.0001)
        let line = values(score.recorderLine(marked: []))
        XCTAssertEqual(line["secondsToOutline"], "1.4")
        XCTAssertEqual(line["secondsToOutlineMax"], "3.9")
        XCTAssertEqual(line["shown"], "3")
    }

    func testTheMedianOfAnEvenCountIsTheMiddleOfTheTwoMiddleOnes() {
        let a = candidate(0, 0, firstSeen: 100), b = candidate(0.6, 0, firstSeen: 100)
        var score = VentOutlineScore(startedAt: 90)
        score.drawn(outlines([a]), candidates: [a, b], camera: lookingUp, broughtUp: [], at: 101)
        score.drawn(outlines([a, b]), candidates: [a, b], camera: lookingUp, broughtUp: [], at: 102)
        let summary = score.summary(marked: [])
        XCTAssertEqual(summary.secondsToOutline ?? -1, 1.5, accuracy: 0.0001)
        XCTAssertEqual(summary.secondsToOutlineMax ?? -1, 2.0, accuracy: 0.0001)
    }

    func testAnOutlineWhoseFirstSightingIsNotOfThisScanIsShownButNotTimed() {
        // Seen before this scan started (a time of an earlier capture), and a time after the outline (not of this clock).
        let early = candidate(0, 0, firstSeen: 40), late = candidate(0.6, 0, firstSeen: 500)
        var score = VentOutlineScore(startedAt: 90)
        score.drawn(outlines([early, late]), candidates: [early, late], camera: lookingUp, broughtUp: [], at: 101)
        let summary = score.summary(marked: [])
        XCTAssertEqual(summary.shown, 2)
        XCTAssertTrue(summary.timed.isEmpty)
        XCTAssertNil(summary.secondsToOutline)
        XCTAssertNil(summary.secondsToOutlineMax)
        let line = values(score.recorderLine(marked: []))
        XCTAssertEqual(line["secondsToOutline"], "none")
        XCTAssertEqual(line["secondsToOutlineMax"], "none")
    }

    func testAnOutlineThatGoesWhileInViewAndComesBackCountsOnceHoweverOftenItFlickers() {
        let a = candidate(0, 0), b = candidate(0.6, 0)
        var score = VentOutlineScore(startedAt: 90)
        score.drawn(outlines([a, b]), candidates: [a, b], camera: lookingUp, broughtUp: [], at: 101)
        for step in 0..<4 {
            // A goes and comes back four times while the camera looks at it; B stays.
            score.drawn(outlines([b]), candidates: [a, b], camera: lookingUp, broughtUp: [], at: 102 + Double(step))
            score.drawn(outlines([a, b]), candidates: [a, b], camera: lookingUp, broughtUp: [], at: 102.5 + Double(step))
        }
        XCTAssertEqual(score.summary(marked: []).cameBack, 1)
        XCTAssertEqual(values(score.recorderLine(marked: []))["cameBack"], "1")
    }

    func testAnOutlineThatLeavesThePictureAndComesBackIsNotCounted() {
        let a = candidate(0, 0)
        var score = VentOutlineScore(startedAt: 90)
        score.drawn(outlines([a]), candidates: [a], camera: lookingUp, broughtUp: [], at: 101)
        // The iPad turns away: the outline goes because the vent is out of the picture.
        score.drawn(outlines([a], camera: lookingAway), candidates: [a], camera: lookingAway, broughtUp: [], at: 102)
        score.drawn(outlines([a]), candidates: [a], camera: lookingUp, broughtUp: [], at: 104)
        XCTAssertEqual(score.summary(marked: []).cameBack, 0)
    }

    func testAnOutlineWhoseCandidateLeftTheListIsJudgedAtItsLastPlace() {
        let a = candidate(0, 0)
        var score = VentOutlineScore(startedAt: 90)
        score.drawn(outlines([a]), candidates: [a], camera: lookingUp, broughtUp: [], at: 101)
        // The candidate is no longer handed in, while the camera still looks at where it was.
        score.drawn([], candidates: [], camera: lookingUp, broughtUp: [], at: 102)
        score.drawn(outlines([a]), candidates: [a], camera: lookingUp, broughtUp: [], at: 103)
        XCTAssertEqual(score.summary(marked: []).cameBack, 1)
    }

    func testTheLineIsOneSummaryOfKeyValueWordsInAFixedOrder() {
        let a = candidate(0, 0, firstSeen: 100)
        var score = VentOutlineScore(startedAt: 90)
        score.drawn(outlines([a]), candidates: [a], camera: lookingUp, broughtUp: [], at: 101.25)
        score.marked(a.id)
        let line = score.recorderLine(marked: [a.id])
        XCTAssertTrue(line.hasPrefix("vent score: "))
        XCTAssertFalse(line.contains("\n"))
        let keys = line.dropFirst(VentOutlineScore.linePrefix.count).split(separator: " ").map { String($0.split(separator: "=")[0]) }
        XCTAssertEqual(keys, ["shown", "kept", "rejected", "takenBack", "added", "cameBack", "secondsToOutline", "secondsToOutlineMax"])
        XCTAssertEqual(values(line)["kept"], "1")
        XCTAssertEqual(values(line)["secondsToOutline"], "1.2", "one decimal, with a point whatever the iPad's language")
    }
}

private func assertClose(_ a: [Double], _ b: [Double], accuracy: Double = 0.0001, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
