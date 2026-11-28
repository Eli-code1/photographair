import XCTest
@testable import IndoorAirMapperCore

/// Task 134: the scorer reads task 131's test walk: `testWalk=on` on the visit line, and the walk's own line written
/// at close, next to it. Every line here is made up, with made-up room and box ids.
final class TestWalkScoreTests: XCTestCase {
    private let roomOne = "AAAA1111-0000-4000-8000-000000000001"

    private func line(_ second: Int, _ category: String, _ message: String) -> String {
        String(format: "2026-01-01T10:%02d:%02d.000Z", second / 60, second % 60) + " | \(category) | \(message)"
    }

    /// A walk line in `TestWalk.recordLine`'s form.
    private func walkLine(visit: String = "1", green: String = "partlyOff", sensor: String = "jumpy",
                          toBox1: String = "0.050m", toBox2: String = "0.120m", build: String = "103") -> String {
        "test walk: build=\(build) copy=dev room=AAAA1111 visit=\(visit) step=questions green=\(green) sensor=\(sensor) "
            + "corner1=(0.100,0.950,2.000) corner2=(0.500,0.950,2.100) box1=CCCC3333 box2=CCCC3333 "
            + "cornerToBox1=\(toBox1) cornerToBox2=\(toBox2)"
    }

    /// One closed come back visit with the app's close order: close, the visit line, the walk line, endRoom.
    private func visitLog(visitLine: String? = "visit score: build=103 copy=dev noWayShown=2.0s testWalk=on",
                          walk: String? = nil) -> String {
        var lines = [
            line(0, "annotate", "prepare roomActive=false comesBack=true"),
            line(1, "ar", "come back: start from the saved map room=\(roomOne)"),
            line(30, "annotate", "close"),
        ]
        if let visitLine { lines.append(line(30, "sensor", visitLine)) }
        if let walk { lines.append(line(30, "sensor", walk)) }
        lines.append(line(30, "ar", "endRoom room=\(roomOne)"))
        return lines.joined(separator: "\n")
    }

    private func walkVisit(_ room: String, green: TestWalkGreenAnswer?, sensor: TestWalkSensorAnswer?, visit: Int? = 1,
                           noWay: String? = nil) -> VisitScore {
        var score = VisitScore()
        score.kind = .comeBack
        score.roomID = room
        score.isComplete = true
        var summary = ["testWalk": "on"]
        if let noWay { summary["noWayShown"] = noWay }
        score.summary = summary
        var walk = VisitScore.TestWalkAnswers()
        walk.visit = visit
        walk.green = green
        walk.sensor = sensor
        score.walk = walk
        return score
    }

    private func verdict(_ name: String, now: [VisitScore], before: [VisitScore]) -> VisitReportCard.Verdict {
        let feature = VisitReportCard.features.first { $0.name == name }!
        return VisitReportCard.compare(feature, now: now, before: before).verdict
    }

    func testTestWalkOnIsKeptAsItsOneWord() throws {
        XCTAssertEqual(VisitScorer.summaryValues("visit score: build=103 testWalk=on")["testWalk"], "on")
        XCTAssertNil(VisitScorer.summaryValues("visit score: build=103 testWalk=yes")["testWalk"], "only on")
        let visit = try XCTUnwrap(VisitScorer.visits(inLog: visitLog()).first)
        XCTAssertTrue(visit.isTestWalk)
        let ordinary = try XCTUnwrap(VisitScorer.visits(inLog: visitLog(visitLine: "visit score: build=103 noWayShown=2.0s")).first)
        XCTAssertFalse(ordinary.isTestWalk)
    }

    func testTheWalkLineJoinsItsVisit() throws {
        let visit = try XCTUnwrap(VisitScorer.visits(inLog: visitLog(walk: walkLine())).first)
        let walk = try XCTUnwrap(visit.walk)
        XCTAssertEqual(walk.visit, 1)
        XCTAssertFalse(walk.closedEarly)
        XCTAssertEqual(walk.step, "questions")
        XCTAssertEqual(walk.green, .partlyOff)
        XCTAssertEqual(walk.sensor, .jumpy)
        XCTAssertEqual(try XCTUnwrap(walk.cornerOffTheBoxMeters), 0.12, accuracy: 0.0001, "the larger of the two")
        XCTAssertEqual(walk.build, 103)
        XCTAssertEqual(walk.copy, "dev")
        XCTAssertEqual(visit.saidText, "Partly Off, Jumpy")
    }

    func testOddAndMissingAnswers() throws {
        let line = walkLine(visit: "none", green: "Kitchen", sensor: "none", toBox1: "none", toBox2: "none", build: "none")
        let visit = try XCTUnwrap(VisitScorer.visits(inLog: visitLog(visitLine: nil, walk: line)).first)
        let walk = try XCTUnwrap(visit.walk)
        XCTAssertTrue(walk.closedEarly)
        XCTAssertNil(walk.visit)
        XCTAssertNil(walk.green, "only the three answers")
        XCTAssertNil(walk.sensor)
        XCTAssertNil(walk.cornerOffTheBoxMeters)
        XCTAssertNil(walk.build)
        XCTAssertNil(visit.saidText)
        XCTAssertTrue(visit.isTestWalk, "a walk line says the walk was on")
        let oneAnswer = try XCTUnwrap(VisitScorer.visits(inLog: visitLog(walk: walkLine(green: "onTheTop", sensor: "none"))).first)
        XCTAssertEqual(oneAnswer.saidText, "On the Top")
    }

    func testAWalkLineOutsideAVisitIsSkipped() {
        let text = [line(0, "sensor", walkLine()), line(5, "ar", "endRoom room=\(roomOne)")].joined(separator: "\n")
        XCTAssertTrue(VisitScorer.visits(inLog: text).isEmpty)
    }

    func testTheWalkLinesBuildNamesAVisitWithNoVisitLine() throws {
        let visit = try XCTUnwrap(VisitScorer.visits(inLog: visitLog(visitLine: nil, walk: walkLine(visit: "none", build: "103"))).first)
        XCTAssertEqual(visit.build, 103)
        XCTAssertEqual(visit.copy, "dev")
        let cards = VisitLogCards.cards([
            VisitLogCards.Folder(name: "b103", logs: []),
            VisitLogCards.Folder(name: "b102", logs: [VisitLogCards.Log(name: "flight-1.log",
                                                                         text: visitLog(visitLine: nil, walk: walkLine(visit: "none", build: "103")))]),
        ])
        XCTAssertEqual(cards[0].visits.count, 1)
        XCTAssertTrue(cards[1].notes.contains("Visits moved to build 103, which their test walk line names: 1."), "\(cards[1].notes)")
    }

    func testTheCardShowsTheWalkAndNeverAnId() throws {
        let visits = VisitScorer.visits(inLog: visitLog(walk: walkLine()))
            + VisitScorer.visits(inLog: visitLog(walk: walkLine(visit: "none", green: "none", sensor: "none")))
            + VisitScorer.visits(inLog: visitLog(visitLine: "visit score: build=103 noWayShown=1.0s"))
        var rooms = VisitRoomNames()
        let card = VisitReportCard.markdown(title: "Build 103", visits: visits, previous: nil, rooms: &rooms)
        let header = try XCTUnwrap(card.split(separator: "\n").first { $0.hasPrefix("| Room |") })
            .split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let rows = card.split(separator: "\n").filter { $0.hasPrefix("| Room A |") }.prefix(3)
            .map { $0.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) } }
        let walkColumn = try XCTUnwrap(header.firstIndex(of: "Test walk"))
        let said = try XCTUnwrap(header.firstIndex(of: "Eli said"))
        let corner = try XCTUnwrap(header.firstIndex(of: "Corner off the box"))
        XCTAssertEqual(rows.map { $0[walkColumn] }, ["visit 1", "visit none", "off"])
        XCTAssertEqual(rows.map { $0[said] }, ["Partly Off, Jumpy", "not logged", "not logged"])
        XCTAssertEqual(rows[0][corner], "12.0 cm")
        for id in ["AAAA1111", "CCCC3333"] { XCTAssertFalse(card.contains(id), id) }
    }

    func testOnTheTopAndStillShareNeedTwoRoomsThatAgree() {
        let top = "Green on the Top (share of walk visits)"
        let still = "Sensor Still (share of walk visits)"
        let before = [walkVisit("A", green: .off, sensor: .jumpy), walkVisit("A", green: .partlyOff, sensor: .jumpy),
                      walkVisit("B", green: .off, sensor: .jumpy), walkVisit("B", green: .off, sensor: .jumpy)]
        let now = [walkVisit("A", green: .onTheTop, sensor: .still), walkVisit("A", green: .onTheTop, sensor: .still),
                   walkVisit("B", green: .onTheTop, sensor: .still), walkVisit("B", green: .onTheTop, sensor: .still)]
        XCTAssertEqual(verdict(top, now: now, before: before), .better)
        XCTAssertEqual(verdict(still, now: now, before: before), .better)
        XCTAssertEqual(verdict(top, now: before, before: now), .worse)
        // One room alone can't tell.
        XCTAssertEqual(verdict(top, now: Array(now.prefix(2)), before: Array(before.prefix(2))), .cannotTell)
        // Answers that differ within a room in one build are the luck of the visit: inside the band.
        let mixed = [walkVisit("A", green: .onTheTop, sensor: .still), walkVisit("A", green: .off, sensor: .jumpy),
                     walkVisit("B", green: .onTheTop, sensor: .still), walkVisit("B", green: .off, sensor: .jumpy)]
        XCTAssertEqual(verdict(top, now: mixed, before: before), .same)
    }

    func testTheShareIsTheShareNotTheMiddleVisit() {
        let top = "Green on the Top (share of walk visits)"
        let feature = VisitReportCard.features.first { $0.name == top }!
        let three = [walkVisit("A", green: .onTheTop, sensor: nil), walkVisit("A", green: .off, sensor: nil),
                     walkVisit("A", green: .off, sensor: nil)]
        let change = VisitReportCard.compare(feature, now: three, before: three).rooms.first
        XCTAssertEqual(try XCTUnwrap(change?.now), 1.0 / 3.0, accuracy: 0.0001)
    }

    func testAWalkVisitClosedEarlyIsListedButNotCompared() {
        let top = "Green on the Top (share of walk visits)"
        let before = [walkVisit("A", green: .off, sensor: nil), walkVisit("A", green: .off, sensor: nil),
                      walkVisit("B", green: .off, sensor: nil), walkVisit("B", green: .off, sensor: nil)]
        var now = [walkVisit("A", green: .onTheTop, sensor: nil), walkVisit("A", green: .onTheTop, sensor: nil),
                   walkVisit("B", green: .onTheTop, sensor: nil), walkVisit("B", green: .onTheTop, sensor: nil)]
        // Closed before placing opened: counted, they would widen each room's band into a Same.
        now += [walkVisit("A", green: .off, sensor: nil, visit: nil), walkVisit("B", green: .off, sensor: nil, visit: nil)]
        XCTAssertEqual(verdict(top, now: now, before: before), .better)
    }

    func testWalkVisitsAreComparedOnlyWithWalkVisitsOnTheWayShown() {
        let walkLine = "Time with no way shown, walk visits"
        let otherLine = "Time with no way shown, other visits"
        func ordinary(_ room: String, _ noWay: String) -> VisitScore {
            var score = VisitScore()
            score.roomID = room
            score.summary = ["noWayShown": noWay]
            return score
        }
        let walks = [walkVisit("A", green: nil, sensor: nil, noWay: "1.0s"), walkVisit("A", green: nil, sensor: nil, noWay: "1.1s"),
                     walkVisit("B", green: nil, sensor: nil, noWay: "1.0s"), walkVisit("B", green: nil, sensor: nil, noWay: "1.1s")]
        let others = [ordinary("A", "9.0s"), ordinary("A", "9.1s"), ordinary("B", "9.0s"), ordinary("B", "9.1s")]
        // A walk build against an ordinary one: nothing to compare on either line.
        XCTAssertEqual(verdict(walkLine, now: walks, before: others), .notLogged)
        XCTAssertEqual(verdict(otherLine, now: walks, before: others), .notLogged)
        // Walk against walk, ordinary against ordinary.
        XCTAssertEqual(verdict(walkLine, now: walks, before: walks), .same)
        XCTAssertEqual(verdict(otherLine, now: walks + others, before: others), .same)
        XCTAssertNil(VisitReportCard.features.first { $0.name == "Time with no way shown" }, "never the two mixed")
    }

    private func cornerVisit(_ room: String, _ meters: Double?, visit: Int? = 1) -> VisitScore {
        var score = walkVisit(room, green: nil, sensor: nil, visit: visit)
        score.walk?.cornerOffTheBoxMeters = meters
        return score
    }

    func testTheCornerOffTheBoxIsComparedLowerIsBetter() throws {
        // In a frozen room the box never changes, so the corner's distance from it is the come back's own error.
        let corner = "Corner off the box"
        let before = [cornerVisit("A", 0.10), cornerVisit("A", 0.12), cornerVisit("B", 0.09), cornerVisit("B", 0.11)]
        let now = [cornerVisit("A", 0.02), cornerVisit("A", 0.03), cornerVisit("B", 0.02), cornerVisit("B", 0.04)]
        XCTAssertEqual(verdict(corner, now: now, before: before), .better)
        XCTAssertEqual(verdict(corner, now: before, before: now), .worse)
        XCTAssertEqual(verdict(corner, now: Array(now.prefix(2)), before: Array(before.prefix(2))), .cannotTell, "one room alone")
        // A walk visit closed early is left out.
        XCTAssertEqual(verdict(corner, now: now + [cornerVisit("A", 0.50, visit: nil)], before: before), .better)
        let feature = VisitReportCard.features.first { $0.name == corner }!
        XCTAssertEqual(try XCTUnwrap(feature.value(cornerVisit("A", 0.05))), 5, accuracy: 0.0001, "in cm")
    }

    func testTheCardSaysHowMuchFindingTheRoomVaries() {
        let text = [
            visitLog(walk: walkLine(toBox1: "0.020m", toBox2: "0.010m")),
            visitLog(walk: walkLine(toBox1: "0.050m", toBox2: "0.030m")),
        ].joined(separator: "\n")
        let other = "BBBB2222-0000-4000-8000-000000000002"
        let lone = visitLog(walk: walkLine(toBox1: "0.070m", toBox2: "none")).replacingOccurrences(of: roomOne, with: other)
        let visits = VisitScorer.visits(inLog: text) + VisitScorer.visits(inLog: lone)
        var rooms = VisitRoomNames()
        let card = VisitReportCard.markdown(title: "Build 103", visits: visits, previous: nil, rooms: &rooms)
        XCTAssertTrue(card.contains("How much finding the room varies"), card)
        XCTAssertTrue(card.contains("Room A: 3.0 cm (2.0 to 5.0 cm over 2 walk visits)"), card)
        XCTAssertTrue(card.contains("Room B: one walk visit, so no spread yet (7.0 cm)"), card)
        // No corner marked on any visit: no such lines.
        var fresh = VisitRoomNames()
        let none = VisitReportCard.markdown(title: "Build 102", visits: VisitScorer.visits(inLog: visitLog()), previous: nil, rooms: &fresh)
        XCTAssertFalse(none.contains("How much finding the room varies"))
    }
}
