import XCTest
@testable import IndoorAirMapperCore

/// Task 126: the report card prints the visit scores as a plain Markdown table and says, per feature, whether a build
/// did better, the same or worse than the one before. All scores here are made up.
final class VisitReportCardTests: XCTestCase {
    private func visit(room: String?, found: Double? = nil, ghost: Int? = nil, summary: [String: String] = [:]) -> VisitScore {
        var score = VisitScore()
        score.kind = .comeBack
        score.roomID = room
        score.isComplete = true
        score.roomFoundSeconds = found
        score.ghostMoves = ghost
        score.ghostMostIn10Seconds = ghost
        score.summary = summary
        return score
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
        // The names hold across cards, so Room A is the same room in the next build.
        XCTAssertEqual(rooms.name(for: "DDDD4444"), "Room B")
        XCTAssertEqual(rooms.name(for: "EEEE5555"), "Room C")
    }

    func testMissingNumbersSayNotLoggedAndTheSummaryKeysAreColumns() {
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
        XCTAssertTrue(card.contains("later=x"), "keys the card doesn't know yet still show")
        XCTAssertFalse(card.contains("\u{2014}"))
        XCTAssertFalse(card.contains("Better"), "no previous build, so no comparison")
    }

    func testBetterSameAndWorseUseTheSpreadOfOneBuild() {
        let found = VisitReportCard.features.first { $0.name == "Room found" }!
        // Clearly faster than the spread of either build: better.
        XCTAssertEqual(VisitReportCard.compare(found, now: [visit(room: "A", found: 3), visit(room: "A", found: 4)],
                                               before: [visit(room: "A", found: 10), visit(room: "A", found: 11)]).verdict, .better)
        // A difference inside the spread of one build: the same.
        XCTAssertEqual(VisitReportCard.compare(found, now: [visit(room: "A", found: 10), visit(room: "A", found: 12)],
                                               before: [visit(room: "A", found: 11), visit(room: "A", found: 13)]).verdict, .same)
        // Slower by more than the spread: worse.
        XCTAssertEqual(VisitReportCard.compare(found, now: [visit(room: "A", found: 20), visit(room: "A", found: 21)],
                                               before: [visit(room: "A", found: 10), visit(room: "A", found: 11)]).verdict, .worse)
        // One visit in each build: no spread to judge by.
        XCTAssertEqual(VisitReportCard.compare(found, now: [visit(room: "A", found: 3)],
                                               before: [visit(room: "A", found: 10)]).verdict, .cannotTell)
        // One build walked twice is enough for the spread.
        XCTAssertEqual(VisitReportCard.compare(found, now: [visit(room: "A", found: 3)],
                                               before: [visit(room: "A", found: 10), visit(room: "A", found: 12)]).verdict, .better)
        // Nothing logged in one of the builds.
        XCTAssertEqual(VisitReportCard.compare(found, now: [visit(room: "A")],
                                               before: [visit(room: "A", found: 10)]).verdict, .notLogged)
    }

    func testHigherIsBetterForTheGreensSupport() {
        let support = VisitReportCard.features.first { $0.name == "Green support" }!
        let now = [visit(room: "A", summary: ["greenSupport": "0.9"]), visit(room: "A", summary: ["greenSupport": "1.0"])]
        let before = [visit(room: "A", summary: ["greenSupport": "0.3"]), visit(room: "A", summary: ["greenSupport": "0.4"])]
        XCTAssertEqual(VisitReportCard.compare(support, now: now, before: before).verdict, .better)
    }

    func testTheCardHasALinePerFeatureWhenAPreviousBuildIsGiven() {
        var rooms = VisitRoomNames()
        let card = VisitReportCard.markdown(
            title: "Build 2",
            visits: [visit(room: "A", found: 3, ghost: 0), visit(room: "A", found: 4, ghost: 1)],
            previous: [visit(room: "A", found: 10, ghost: 30), visit(room: "A", found: 11, ghost: 40)],
            rooms: &rooms
        )
        for feature in VisitReportCard.features { XCTAssertTrue(card.contains("- \(feature.name): "), feature.name) }
        XCTAssertTrue(card.contains("- Room found: Better"))
        XCTAssertTrue(card.contains("- Ghost moves: Better"))
        XCTAssertTrue(card.contains("- Green support: Not logged"))
    }
}
