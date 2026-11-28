import XCTest
@testable import IndoorAirMapperCore

/// Task 126: the report card prints the visit scores as a plain Markdown table and says, per feature, whether a build
/// did better, the same or worse than the one before, room by room. All scores here are made up.
final class VisitReportCardTests: XCTestCase {
    private func visit(room: String?, found: Double? = nil, ghost: Int? = nil, summary: [String: String]? = nil,
                       hidden: [String]? = nil) -> VisitScore {
        var score = VisitScore()
        score.kind = .comeBack
        score.roomID = room
        score.isComplete = true
        score.roomFoundSeconds = found
        score.ghostMoves = ghost
        score.ghostMostIn10Seconds = ghost
        score.summary = summary
        score.hiddenBecause = hidden
        return score
    }

    private var found: VisitReportCard.Feature { VisitReportCard.features.first { $0.name == "Room found" }! }

    private func verdict(now: [(String, Double)], before: [(String, Double)]) -> VisitReportCard.Verdict {
        VisitReportCard.compare(found, now: now.map { visit(room: $0.0, found: $0.1) },
                                before: before.map { visit(room: $0.0, found: $0.1) }).verdict
    }

    /// The cells of the first visit row of a card's main table.
    private func firstRow(_ card: String) -> [String] {
        let row = card.split(separator: "\n").first { $0.hasPrefix("| Room ") && !$0.hasPrefix("| Room |") } ?? ""
        return row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    func testRoomsAreNamedByFirstAppearanceAndTheirIdsNeverShow() {
        var rooms = VisitRoomNames()
        let card = VisitReportCard.markdown(
            title: "Build 1",
            visits: [visit(room: "CCCC3333"), visit(room: "DDDD4444"), visit(room: "CCCC3333"), visit(room: nil)],
            previous: nil,
            rooms: &rooms
        )
        XCTAssertFalse(card.contains("CCCC3333"))
        XCTAssertFalse(card.contains("DDDD4444"))
        let rows = card.split(separator: "\n").filter { $0.hasPrefix("| Room ") && !$0.hasPrefix("| Room |") }
        XCTAssertTrue(rows[0].hasPrefix("| Room A | 1 |"), String(rows[0]))
        XCTAssertTrue(rows[1].hasPrefix("| Room B | 1 |"), String(rows[1]))
        XCTAssertTrue(rows[2].hasPrefix("| Room A | 2 |"), String(rows[2]))
        XCTAssertTrue(card.contains("| Not logged | 1 |"))
        XCTAssertTrue(card.contains("Visits: 4. Come backs: 4. Cut off before they closed: 0."))
        // The names hold across cards, so Room A is the same room in the next build.
        XCTAssertEqual(rooms.name(for: "DDDD4444"), "Room B")
        XCTAssertEqual(rooms.name(for: "EEEE5555"), "Room C")
    }

    func testMissingNumbersSayNotLoggedAndOnlyKnownKeysAreColumns() {
        var rooms = VisitRoomNames()
        let card = VisitReportCard.markdown(
            title: "Build 1",
            visits: [visit(room: "CCCC3333", summary: ["greenSupport": "0.44", "spotError": "0.13m", "later": "x"])],
            previous: nil,
            rooms: &rooms
        )
        XCTAssertTrue(card.contains("not logged"))
        for key in VisitReportCard.summaryKeys { XCTAssertTrue(card.contains(key), key) }
        XCTAssertTrue(card.contains("0.44"))
        XCTAssertTrue(card.contains("0.13m"))
        XCTAssertFalse(card.contains("later"), "a key the card doesn't know never shows")
        XCTAssertFalse(card.contains("\u{2014}"))
        XCTAssertFalse(card.contains("Better"), "no previous build, so no comparison")
    }

    func testHiddenBecauseSaysNotLoggedWithoutStripLines() {
        var rooms = VisitRoomNames()
        let header = VisitReportCard.markdown(title: "", visits: [], previous: nil, rooms: &rooms)
            .split(separator: "\n").first { $0.hasPrefix("| Room |") }!
            .split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let column = header.firstIndex(of: "Hidden because")!
        let none = VisitReportCard.markdown(title: "", visits: [visit(room: "A")], previous: nil, rooms: &rooms)
        XCTAssertEqual(firstRow(none)[column], "not logged")
        let quiet = VisitReportCard.markdown(title: "", visits: [visit(room: "A", hidden: [])], previous: nil, rooms: &rooms)
        XCTAssertEqual(firstRow(quiet)[column], "none")
        let some = VisitReportCard.markdown(title: "", visits: [visit(room: "A", hidden: ["noRoute"])], previous: nil, rooms: &rooms)
        XCTAssertEqual(firstRow(some)[column], "noRoute")
    }

    func testBetterOrWorseNeedsTwoRoomsThatAgree() {
        // Both rooms clearly faster than the spread of their own visits: better.
        XCTAssertEqual(verdict(now: [("A", 3), ("A", 4), ("B", 5), ("B", 6)],
                               before: [("A", 10), ("A", 11), ("B", 12), ("B", 13)]), .better)
        // Both slower: worse.
        XCTAssertEqual(verdict(now: [("A", 20), ("A", 21), ("B", 22), ("B", 23)],
                               before: [("A", 10), ("A", 11), ("B", 12), ("B", 13)]), .worse)
        // Both inside their spread: the same.
        XCTAssertEqual(verdict(now: [("A", 10), ("A", 12), ("B", 12), ("B", 14)],
                               before: [("A", 11), ("A", 13), ("B", 13), ("B", 15)]), .same)
        // Only one room moved past its spread: that may be luck, and it isn't the same either.
        XCTAssertEqual(verdict(now: [("A", 3), ("A", 4), ("B", 12), ("B", 14)],
                               before: [("A", 10), ("A", 11), ("B", 13), ("B", 15)]), .cannotTell)
        // The rooms disagree.
        XCTAssertEqual(verdict(now: [("A", 3), ("A", 4), ("B", 22), ("B", 23)],
                               before: [("A", 10), ("A", 11), ("B", 12), ("B", 13)]), .cannotTell)
        // One room, however clear: not two rooms.
        XCTAssertEqual(verdict(now: [("A", 3), ("A", 4)], before: [("A", 10), ("A", 11)]), .cannotTell)
    }

    func testSameNeedsTwoRoomsToo() {
        // Review 2, M1: one room inside its band is as thin as one room past it.
        XCTAssertEqual(verdict(now: [("A", 10), ("A", 12)], before: [("A", 11), ("A", 13)]), .cannotTell)
        XCTAssertEqual(verdict(now: [("A", 10), ("A", 12), ("B", 12), ("B", 14)],
                               before: [("A", 11), ("A", 13), ("B", 13), ("B", 15)]), .same)
    }

    func testTwoRoomsThatAgreeStillCountBesideAThirdRoom() {
        // A third room with one visit in each build doesn't stop Better.
        XCTAssertEqual(verdict(now: [("A", 3), ("A", 4), ("B", 5), ("B", 6), ("C", 9)],
                               before: [("A", 10), ("A", 11), ("B", 12), ("B", 13), ("C", 8)]), .better)
        // Nor does a third room inside its band.
        XCTAssertEqual(verdict(now: [("A", 3), ("A", 4), ("B", 5), ("B", 6), ("C", 10), ("C", 12)],
                               before: [("A", 10), ("A", 11), ("B", 12), ("B", 13), ("C", 11), ("C", 13)]), .better)
    }

    func testTheBandIsTheSpreadOfOneRoomNotTheGapBetweenRooms() {
        // Review 1, I1: Room A 2.0 s and Room B 2.2 s before; only Room B now, walked once in each build.
        XCTAssertEqual(verdict(now: [("B", 11)], before: [("A", 2.0), ("B", 2.2)]), .cannotTell)
        // A room with one visit in each build can't be judged, even when the other room could.
        XCTAssertEqual(verdict(now: [("A", 10), ("A", 12), ("B", 5)], before: [("A", 11), ("A", 13), ("B", 6)]), .cannotTell)
        // No room in both builds.
        XCTAssertEqual(verdict(now: [("A", 3)], before: [("B", 10)]), .cannotTell)
        // Nothing logged in one of the builds.
        XCTAssertEqual(verdict(now: [], before: [("A", 10)]), .notLogged)
    }

    func testAOneRoomOutlierWidensOnlyItsOwnRoom() {
        // Room A has a slow odd visit; Room B and Room C still speak for themselves.
        XCTAssertEqual(verdict(now: [("A", 5), ("A", 70), ("B", 3), ("B", 4), ("C", 3), ("C", 4)],
                               before: [("A", 6), ("A", 7), ("B", 10), ("B", 11), ("C", 10), ("C", 11)]), .better)
    }

    func testARoomSetByCornersIsLeftOutOfRoomFoundAndPlacingOpen() {
        let placing = VisitReportCard.features.first { $0.name == "Placing open" }!
        var corners = visit(room: "A", found: 72.7)
        corners.placingOpenSeconds = 75.1
        corners.roomFoundByCorners = true
        XCTAssertNil(found.value(corners))
        XCTAssertNil(placing.value(corners))
        var usual = visit(room: "A", found: 3)
        usual.placingOpenSeconds = 13.9
        XCTAssertEqual(found.value(usual), 3)
        XCTAssertEqual(placing.value(usual), 13.9)
        // Review 2, I2: a corner visit's long time no longer widens the room's band into a Same.
        var before = visit(room: "A")
        before.placingOpenSeconds = 25.7
        XCTAssertEqual(VisitReportCard.compare(placing, now: [corners, usual], before: [before]).verdict, .cannotTell)
    }

    func testHigherIsBetterForTheGreensSupport() {
        let support = VisitReportCard.features.first { $0.name == "Green support" }!
        func green(_ room: String, _ value: String) -> VisitScore { visit(room: room, summary: ["greenSupport": value]) }
        let now = [green("A", "0.9"), green("A", "1.0"), green("B", "0.9"), green("B", "1.0")]
        let before = [green("A", "0.3"), green("A", "0.4"), green("B", "0.3"), green("B", "0.4")]
        XCTAssertEqual(VisitReportCard.compare(support, now: now, before: before).verdict, .better)
    }

    func testTheCardHasALinePerFeatureWhenAPreviousBuildIsGiven() {
        var rooms = VisitRoomNames()
        let card = VisitReportCard.markdown(
            title: "Build 2",
            visits: [visit(room: "A", found: 3, ghost: 0), visit(room: "A", found: 4, ghost: 1),
                     visit(room: "B", found: 3, ghost: 0), visit(room: "B", found: 4, ghost: 1)],
            previous: [visit(room: "A", found: 10, ghost: 30), visit(room: "A", found: 11, ghost: 40),
                       visit(room: "B", found: 10, ghost: 30), visit(room: "B", found: 11, ghost: 40)],
            rooms: &rooms
        )
        for feature in VisitReportCard.features { XCTAssertTrue(card.contains("- \(feature.name): "), feature.name) }
        XCTAssertTrue(card.contains("- Room found: Better (Room A 3.50 s, was 10.50 s, spread 1.00 s, better; Room B"), card)
        XCTAssertTrue(card.contains("- Ghost moves: Better"))
        XCTAssertTrue(card.contains("- Green support: Not logged"))
        XCTAssertFalse(card.contains("Distance at the closest phase change:"), "not a feature to judge a build by")
    }
}
