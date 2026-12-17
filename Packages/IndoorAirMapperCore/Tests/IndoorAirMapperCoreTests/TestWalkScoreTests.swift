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
    private func walkLine(visit: String? = "1", green: String = "partlyOff", sensor: String = "jumpy",
                          toBox1: String = "0.050m", toBox2: String = "0.120m", build: String = "103",
                          corner1: String = "(0.100,0.950,2.000)", corner2: String = "(0.500,0.950,2.100)",
                          box1: String = "CCCC3333", box2: String = "CCCC3333") -> String {
        "test walk: build=\(build) copy=dev room=AAAA1111 " + (visit.map { "visit=\($0) " } ?? "")
            + "step=questions green=\(green) sensor=\(sensor) "
            + "corner1=\(corner1) corner2=\(corner2) box1=\(box1) box2=\(box2) "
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
        walk.closedEarly = visit == nil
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
        // Review 1, M2: a missing visit= key is not logged, not closed early.
        let noKey = try XCTUnwrap(VisitScorer.visits(inLog: visitLog(walk: walkLine(visit: nil))).first?.walk)
        XCTAssertNil(noKey.visit)
        XCTAssertFalse(noKey.closedEarly)
        let odd = try XCTUnwrap(VisitScorer.visits(inLog: visitLog(walk: walkLine(visit: "lots"))).first?.walk)
        XCTAssertFalse(odd.closedEarly)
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
        let said = try XCTUnwrap(header.firstIndex(of: "Owner said"))
        let corner = try XCTUnwrap(header.firstIndex(of: "Mark to box"))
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
        // Review 1, I1: answers that differ within a room in one build can't judge that room.
        let mixed = [walkVisit("A", green: .onTheTop, sensor: .still), walkVisit("A", green: .off, sensor: .jumpy),
                     walkVisit("B", green: .onTheTop, sensor: .still), walkVisit("B", green: .off, sensor: .jumpy)]
        XCTAssertEqual(verdict(top, now: mixed, before: before), .cannotTell)
        // All On the Top before, half now: not Same.
        XCTAssertEqual(verdict(top, now: mixed, before: now), .cannotTell)
        // Every visit of two rooms agreeing, and matching across builds: Same.
        XCTAssertEqual(verdict(top, now: now, before: now), .same)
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

    /// A walk visit's log with its two corners at made-up points of the scan's frame, both on box CCCC3333.
    private func cornerLog(room: String, _ corner1: (Double, Double), _ corner2: (Double, Double), toBox: String = "0.080m",
                           visit: String = "1") -> String {
        func point(_ p: (Double, Double)) -> String { String(format: "(%.3f,0.950,%.3f)", p.0, p.1) }
        return visitLog(walk: walkLine(visit: visit, toBox1: toBox, toBox2: toBox, corner1: point(corner1), corner2: point(corner2)))
            .replacingOccurrences(of: roomOne, with: room)
    }

    private let roomA = "AAAA1111-0000-4000-8000-000000000001"
    private let roomB = "BBBB2222-0000-4000-8000-000000000002"

    private func visits(_ logs: [String]) -> [VisitScore] {
        logs.flatMap { VisitScorer.visits(inLog: $0) }
    }

    func testTheCornersArePairedAndTheirSpreadIsTheComeBacksVariation() throws {
        // Review 1, I2, the second failing input: corner 1 three cm east, then three cm west, of where it should be.
        // Both lie 3 cm from the box, but the marks landed 6 cm apart.
        let build = visits([cornerLog(room: roomA, (1.03, 2.0), (1.5, 2.0), toBox: "0.030m"),
                            cornerLog(room: roomA, (0.97, 2.0), (1.5, 2.0), toBox: "0.030m")])
        let spreads = VisitReportCard.cornerSpreads(build)
        XCTAssertEqual(try XCTUnwrap(spreads["AAAA1111"]), 6.0, accuracy: 0.001)
        var rooms = VisitRoomNames()
        let card = VisitReportCard.markdown(title: "Build 103", visits: build, previous: nil, rooms: &rooms)
        XCTAssertTrue(card.contains("How far the marked corners spread"), card)
        XCTAssertTrue(card.contains("Room A: 6.0 cm over 2 walk visits"), card)
        XCTAssertFalse(card.contains("CCCC3333"), "the box id only pairs the corners")
        // Corner 1 is never paired with corner 2: each lies still, so no spread, however far apart they are.
        let still = visits([cornerLog(room: roomA, (1.0, 2.0), (1.5, 2.0)), cornerLog(room: roomA, (1.0, 2.0), (1.5, 2.0))])
        XCTAssertEqual(try XCTUnwrap(VisitReportCard.cornerSpreads(still)["AAAA1111"]), 0, accuracy: 0.001)
        // Only from above: a mark 5 cm higher is the same place on the top.
        let higher = visitLog(walk: walkLine(corner1: "(1.000,1.000,2.000)", corner2: "(1.500,0.950,2.000)"))
        let fromAbove = visits([cornerLog(room: roomA, (1.0, 2.0), (1.5, 2.0)), higher])
        XCTAssertEqual(try XCTUnwrap(VisitReportCard.cornerSpreads(fromAbove)["AAAA1111"]), 0, accuracy: 0.001)
        // A corner on another box is another corner, so it isn't paired: corner 1 here is 30 cm away, on box DDDD4444.
        let otherBox = visitLog(walk: walkLine(corner1: "(1.300,0.950,2.000)", corner2: "(1.500,0.950,2.000)", box1: "DDDD4444"))
        let mixed = visits([cornerLog(room: roomA, (1.0, 2.0), (1.5, 2.0)), otherBox])
        XCTAssertEqual(try XCTUnwrap(VisitReportCard.cornerSpreads(mixed)["AAAA1111"]), 0, accuracy: 0.001)
    }

    func testTheSpreadIsComparedAndTheDistanceToTheBoxIsNot() {
        // Review 1, I2, the first failing input: the box is 8 cm off the real corner in every visit. In build N the
        // come back is exact (8 cm from the box), in build N+1 it is 6 cm off toward the box (2 cm from it), the same
        // in every visit. The distance to the box would call that better; the corners' spread doesn't move.
        func build(_ shift: Double, toBox: String) -> [VisitScore] {
            visits([roomA, roomA, roomB, roomB].map { cornerLog(room: $0, (1.0 + shift, 2.0), (1.5 + shift, 2.0), toBox: toBox) })
        }
        let before = build(0, toBox: "0.080m")
        let now = build(0.06, toBox: "0.020m")
        XCTAssertEqual(VisitReportCard.compareCornerSpread(now: now, before: before).verdict, .same)
        XCTAssertNil(VisitReportCard.features.first { $0.name == "Corner off the box" }, "the box's distance is shown, not compared")
        // Marks that scatter more in both rooms: worse; less: better; one room alone can't tell.
        let scattered = visits([cornerLog(room: roomA, (1.00, 2.0), (1.5, 2.0)), cornerLog(room: roomA, (1.10, 2.0), (1.5, 2.0)),
                                cornerLog(room: roomB, (1.00, 2.0), (1.5, 2.0)), cornerLog(room: roomB, (1.10, 2.0), (1.5, 2.0))])
        XCTAssertEqual(VisitReportCard.compareCornerSpread(now: scattered, before: before).verdict, .worse)
        XCTAssertEqual(VisitReportCard.compareCornerSpread(now: before, before: scattered).verdict, .better)
        XCTAssertEqual(VisitReportCard.compareCornerSpread(now: Array(scattered.prefix(2)), before: Array(before.prefix(2))).verdict,
                       .cannotTell)
        // A walk visit closed early marks nothing that counts.
        let closedEarly = visits([cornerLog(room: roomA, (1.5, 2.0), (1.5, 2.0), visit: "none")])
        XCTAssertEqual(VisitReportCard.cornerSpreads(before + closedEarly)["AAAA1111"], VisitReportCard.cornerSpreads(before)["AAAA1111"])
    }

    func testTheCardNotesHowWalkVisitsCount() {
        let walks = visits([cornerLog(room: roomA, (1.0, 2.0), (1.5, 2.0))])
        var rooms = VisitRoomNames()
        let card = VisitReportCard.markdown(title: "Build 103", visits: walks, previous: walks, rooms: &rooms)
        // Review 1, M1 and M3.
        XCTAssertTrue(card.contains("still count in Room found, the check and the ghost numbers"), card)
        XCTAssertTrue(card.contains("Walk and ordinary visits are pooled on every line but the time with no way shown"), card)
        XCTAssertTrue(card.contains("- Corner marks spread: "), card)
    }

    func testTheTwoCentimetreEdge() {
        // Review 2, M1: marks that lie together before, and 1.5 cm or 2.5 cm apart now, in two rooms.
        func build(_ apart: Double) -> [VisitScore] {
            visits([roomA, roomB].flatMap { room in
                [cornerLog(room: room, (1.0, 2.0), (1.5, 2.0)), cornerLog(room: room, (1.0 + apart, 2.0), (1.5, 2.0))]
            })
        }
        let before = build(0)
        XCTAssertEqual(VisitReportCard.compareCornerSpread(now: build(0.015), before: before).verdict, .same)
        XCTAssertEqual(VisitReportCard.compareCornerSpread(now: build(0.025), before: before).verdict, .worse)
    }

    func testTheSpreadIsComparedOnlyOverTheSameNumberOfWalkVisits() {
        // Review 2, M2: more visits give a spread more chances to grow, so a room is compared only on equal counts.
        let before = visits([roomA, roomA, roomB, roomB].map { cornerLog(room: $0, (1.0, 2.0), (1.5, 2.0)) })
        let now = visits([cornerLog(room: roomA, (1.0, 2.0), (1.5, 2.0)), cornerLog(room: roomA, (1.1, 2.0), (1.5, 2.0)),
                          cornerLog(room: roomA, (1.0, 2.0), (1.5, 2.0)),
                          cornerLog(room: roomB, (1.0, 2.0), (1.5, 2.0)), cornerLog(room: roomB, (1.1, 2.0), (1.5, 2.0))])
        let comparison = VisitReportCard.compareCornerSpread(now: now, before: before)
        XCTAssertEqual(comparison.verdict, .cannotTell, "Room B alone is worse; Room A's counts differ")
        XCTAssertTrue(comparison.line.contains("the counts of walk visits differ (3 and 2)"), comparison.line)
        XCTAssertEqual(VisitReportCard.cornerSpreadVisits(now)["AAAA1111"], 3)
    }
}
