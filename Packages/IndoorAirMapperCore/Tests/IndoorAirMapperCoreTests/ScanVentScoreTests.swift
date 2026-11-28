import XCTest
@testable import IndoorAirMapperCore

/// Task 126 with task 130: a scan's "vent score:" line, read apart from the camera visits, its vents table and its
/// Better, Same or Worse lines. Every line here is made up, with made-up room ids.
final class ScanVentScoreTests: XCTestCase {
    private let roomOne = "AAAA1111-0000-4000-8000-000000000001"
    private let roomTwo = "BBBB2222-0000-4000-8000-000000000002"

    private func line(_ second: Int, _ category: String, _ message: String) -> String {
        String(format: "2026-01-01T10:%02d:%02d.000Z", second / 60, second % 60) + " | \(category) | \(message)"
    }

    private func scanLines(room: String?, from start: Int, score: String) -> [String] {
        var lines: [String] = []
        if let room { lines.append(line(start, "ar", "beginRoom room=\(room) generation=1")) }
        lines.append(line(start + 1, "scan", "phase capturing"))
        lines.append(line(start + 50, "hvac", "vent score: \(score)"))
        lines.append(line(start + 52, "scan", "phase complete"))
        if let room { lines.append(line(start + 55, "ar", "endRoom room=\(room)")) }
        return lines
    }

    private func scan(_ room: String, kept: Int, shown: Int = 10, cameBack: Int = 0, seconds: Double = 1,
                      ended: String? = nil) -> ScanVentScore {
        var score = ScanVentScore()
        score.ended = ended
        score.roomID = room
        score.shown = shown
        score.kept = kept
        score.cameBack = cameBack
        score.secondsToOutline = seconds
        return score
    }

    func testAScansLineIsReadWithItsRoom() throws {
        let text = scanLines(room: roomOne, from: 0,
                             score: "shown=5 kept=3 rejected=1 takenBack=0 added=1 cameBack=2 secondsToOutline=1.4 secondsToOutlineMax=3.9")
            .joined(separator: "\n")
        let scan = try XCTUnwrap(ScanVentScorer.scans(inLog: text).first)
        XCTAssertEqual(scan.roomID, "AAAA1111")
        XCTAssertEqual(scan.shown, 5)
        XCTAssertEqual(scan.kept, 3)
        XCTAssertEqual(scan.rejected, 1)
        XCTAssertEqual(scan.takenBack, 0)
        XCTAssertEqual(scan.added, 1)
        XCTAssertEqual(scan.cameBack, 2)
        XCTAssertEqual(scan.secondsToOutline, 1.4)
        XCTAssertEqual(scan.secondsToOutlineMax, 3.9)
        XCTAssertEqual(try XCTUnwrap(scan.keptShare), 0.6, accuracy: 0.0001)
        XCTAssertTrue(VisitScorer.visits(inLog: text).isEmpty, "a scan is not a camera visit")
    }

    func testNoneAndOddValuesAreNotLogged() throws {
        let text = line(0, "hvac", "vent score: shown=0 kept=0 cameBack=lots secondsToOutline=none secondsToOutlineMax=none added=99999999999999999999")
        let scan = try XCTUnwrap(ScanVentScorer.scans(inLog: text).first)
        XCTAssertNil(scan.secondsToOutline)
        XCTAssertNil(scan.secondsToOutlineMax)
        XCTAssertNil(scan.cameBack)
        XCTAssertNil(scan.added)
        XCTAssertNil(scan.keptShare, "no outline shown, so no share")
        XCTAssertNil(scan.roomID)
    }

    func testTheRoomComesFromTheNextEndRoomWhenNoBeginRoomWasSeen() {
        let text = [
            line(0, "hvac", "vent score: shown=2 kept=1"),
            line(5, "ar", "endRoom room=\(roomTwo)"),
            line(10, "app", "launch version=0.1.0 build=1"),
            line(11, "hvac", "vent score: shown=3 kept=3"),
        ].joined(separator: "\n")
        XCTAssertEqual(ScanVentScorer.scans(inLog: text).map(\.roomID), ["BBBB2222", nil])
    }

    func testOnlyTheHvacAreaCountsAndScansStayApartFromVisits() {
        var lines = scanLines(room: roomOne, from: 0, score: "shown=4 kept=2")
        lines += [
            line(100, "annotate", "prepare roomActive=false comesBack=true"),
            line(101, "sensor", "vent score: shown=9 kept=9"),
            line(110, "annotate", "close"),
            line(110, "ar", "endRoom room=\(roomTwo)"),
        ]
        lines += scanLines(room: roomTwo, from: 200, score: "shown=6 kept=6")
        let text = lines.joined(separator: "\n")
        XCTAssertEqual(ScanVentScorer.scans(inLog: text).map(\.shown), [4, 6])
        XCTAssertEqual(ScanVentScorer.scans(inLog: text).map(\.roomID), ["AAAA1111", "BBBB2222"])
        XCTAssertEqual(VisitScorer.visits(inLog: text).count, 1)
        XCTAssertNil(VisitScorer.visits(inLog: text).first?.summary)
    }

    func testTheVentsTableNamesRoomsAndListsScansInOrder() {
        var rooms = VisitRoomNames()
        var unknown = ScanVentScore()
        unknown.shown = 3
        let card = VisitReportCard.markdown(title: "Build 1", visits: [], previous: nil, rooms: &rooms,
                                            scans: [scan("CCCC3333", kept: 5), unknown, scan("DDDD4444", kept: 7)])
        XCTAssertTrue(card.contains("| 1 | Room A | not logged | 10 | 5 |"), card)
        XCTAssertTrue(card.contains("| 2 | not logged | not logged | 3 | not logged |"), card)
        XCTAssertTrue(card.contains("| 3 | Room B | not logged | 10 | 7 |"), card)
        XCTAssertFalse(card.contains("CCCC3333"))
        XCTAssertFalse(card.contains("Vent outlines compared"), "no previous build, so no comparison")
        XCTAssertTrue(card.contains("Scans: 3."))
    }

    private func verdict(_ name: String, now: [ScanVentScore], before: [ScanVentScore]) -> VisitReportCard.Verdict {
        let feature = VisitReportCard.scanFeatures.first { $0.name == name }!
        return VisitReportCard.compare(feature, now: now, before: before).verdict
    }

    func testAHigherKeptShareInTwoRoomsIsBetter() {
        let kept = "Vent outlines kept (share of shown)"
        XCTAssertEqual(verdict(kept, now: [scan("A", kept: 8), scan("A", kept: 9), scan("B", kept: 8), scan("B", kept: 9)],
                               before: [scan("A", kept: 3), scan("A", kept: 4), scan("B", kept: 3), scan("B", kept: 4)]), .better)
        // One room alone, however clear, can't tell.
        XCTAssertEqual(verdict(kept, now: [scan("A", kept: 8), scan("A", kept: 9)],
                               before: [scan("A", kept: 3), scan("A", kept: 4)]), .cannotTell)
        // Two rooms inside their spread: the same.
        XCTAssertEqual(verdict(kept, now: [scan("A", kept: 5), scan("A", kept: 7), scan("B", kept: 5), scan("B", kept: 7)],
                               before: [scan("A", kept: 6), scan("A", kept: 8), scan("B", kept: 6), scan("B", kept: 8)]), .same)
        // One scan in each build in a room: can't tell.
        XCTAssertEqual(verdict(kept, now: [scan("A", kept: 8), scan("B", kept: 8)],
                               before: [scan("A", kept: 3), scan("B", kept: 3)]), .cannotTell)
    }

    func testFewerCameBackAndAShorterTimeAreBetter() {
        let cameBack = "Vent outlines that came back"
        XCTAssertEqual(verdict(cameBack, now: [scan("A", kept: 5, cameBack: 0), scan("A", kept: 5, cameBack: 1),
                                               scan("B", kept: 5, cameBack: 0), scan("B", kept: 5, cameBack: 1)],
                               before: [scan("A", kept: 5, cameBack: 5), scan("A", kept: 5, cameBack: 6),
                                        scan("B", kept: 5, cameBack: 5), scan("B", kept: 5, cameBack: 6)]), .better)
        let time = "Seconds to a vent outline"
        XCTAssertEqual(verdict(time, now: [scan("A", kept: 5, seconds: 4.0), scan("A", kept: 5, seconds: 4.2),
                                           scan("B", kept: 5, seconds: 4.0), scan("B", kept: 5, seconds: 4.2)],
                               before: [scan("A", kept: 5, seconds: 1.0), scan("A", kept: 5, seconds: 1.2),
                                        scan("B", kept: 5, seconds: 1.0), scan("B", kept: 5, seconds: 1.2)]), .worse)
    }

    func testTheCardHasAVentLinePerFeatureWithAPreviousBuild() {
        var rooms = VisitRoomNames()
        let card = VisitReportCard.markdown(title: "Build 2", visits: [], previous: [], rooms: &rooms,
                                            scans: [scan("A", kept: 8)], previousScans: [scan("A", kept: 3)])
        for feature in VisitReportCard.scanFeatures { XCTAssertTrue(card.contains("- \(feature.name): "), feature.name) }
        XCTAssertTrue(card.contains("one scan in each build"))
        XCTAssertTrue(card.contains("usually read Can't tell"), "the card says why, with frozen rooms")
    }

    func testTheLineWithItsBuildAndHowTheScanEnded() throws {
        let text = line(0, "hvac", "vent score: build=103 ended=cancelled shown=5 kept=3 rejected=1 takenBack=0 added=1 cameBack=2 secondsToOutline=1.4s secondsToOutlineMax=3.9s")
        let scan = try XCTUnwrap(ScanVentScorer.scans(inLog: text).first)
        XCTAssertEqual(scan.build, 103)
        XCTAssertEqual(scan.ended, "cancelled")
        XCTAssertFalse(scan.countsInComparisons)
        XCTAssertEqual(scan.secondsToOutline, 1.4, "seconds with the s")
        XCTAssertEqual(scan.secondsToOutlineMax, 3.9)
        let odd = try XCTUnwrap(ScanVentScorer.scans(inLog: line(0, "hvac", "vent score: build=lots ended=Kitchen shown=2")).first)
        XCTAssertNil(odd.build)
        XCTAssertNil(odd.ended, "only finished, cancelled or failed")
        XCTAssertTrue(odd.countsInComparisons)
    }

    func testCancelledAndFailedScansAreListedButLeftOutOfTheComparison() {
        let kept = "Vent outlines kept (share of shown)"
        let now = [scan("A", kept: 8, ended: "finished"), scan("A", kept: 9, ended: "finished"),
                   scan("B", kept: 8, ended: "finished"), scan("B", kept: 9, ended: "finished"),
                   scan("A", kept: 0, ended: "cancelled"), scan("B", kept: 0, ended: "failed")]
        let before = [scan("A", kept: 3), scan("A", kept: 4), scan("B", kept: 3), scan("B", kept: 4)]
        // Counted, the cancelled and failed scans would widen each room's spread into a Same.
        XCTAssertEqual(verdict(kept, now: now, before: before), .better)
        var rooms = VisitRoomNames()
        let card = VisitReportCard.markdown(title: "Build 2", visits: [], previous: nil, rooms: &rooms, scans: now)
        XCTAssertTrue(card.contains("| 5 | Room A | cancelled |"), card)
        XCTAssertTrue(card.contains("| 6 | Room B | failed |"), card)
    }

    func testAScanTakesTheLaunchLinesReleaseBuildWhenItsLineHasNone() {
        let text = [
            line(0, "app", "launch version=0.2.0 build=1 releaseBuild=103"),
            line(50, "hvac", "vent score: ended=finished shown=4 kept=2"),
            line(60, "hvac", "vent score: build=104 ended=finished shown=4 kept=2"),
        ].joined(separator: "\n")
        XCTAssertEqual(ScanVentScorer.scans(inLog: text).map(\.build), [103, 104])
    }

    func testFewerVentsAddedByHandIsBetter() {
        // Review 3, M4: a larger share of fewer outlines, with vents added by hand, is not a better build.
        func scanned(_ room: String, shown: Int, kept: Int, added: Int) -> ScanVentScore {
            var score = scan(room, kept: kept, shown: shown)
            score.added = added
            return score
        }
        let before = [scanned("A", shown: 4, kept: 2, added: 0), scanned("A", shown: 4, kept: 2, added: 1),
                      scanned("B", shown: 4, kept: 2, added: 0), scanned("B", shown: 4, kept: 2, added: 1)]
        let now = [scanned("A", shown: 1, kept: 1, added: 3), scanned("A", shown: 1, kept: 1, added: 4),
                   scanned("B", shown: 1, kept: 1, added: 3), scanned("B", shown: 1, kept: 1, added: 4)]
        XCTAssertEqual(verdict("Vent outlines kept (share of shown)", now: now, before: before), .better,
                       "the share alone calls it better")
        XCTAssertEqual(verdict("Vents added by hand", now: now, before: before), .worse)
    }
}
