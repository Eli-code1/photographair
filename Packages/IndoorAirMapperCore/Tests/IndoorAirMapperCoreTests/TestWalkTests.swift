import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 131 (B1 of the AR testing plan, section 5): the test walk of a dev copy. One step line through the walk, Mark
/// Corner for two corners of the top, two questions at the end, and one recorder line at close for the scorer.
final class TestWalkTests: XCTestCase {
    private let roomID = UUID(uuidString: "1A2B3C4D-0000-4000-8000-000000000001")!
    private let deskID = UUID(uuidString: "D35C0001-0000-4000-8000-000000000002")!
    private let sideTableID = UUID(uuidString: "5DE70002-0000-4000-8000-000000000003")!

    /// A box of `width` (x) by `depth` (z) and `height`, standing on the floor at (x, z), turned `degrees` about the
    /// vertical.
    private func box(x: Float, z: Float, width: Float, depth: Float, height: Float, degrees: Float = 0, id: UUID = UUID()) throws -> RoomObject {
        let turn = simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: SIMD3(0, 1, 0)))
        var matrix = turn
        matrix.columns.3 = SIMD4(x, height / 2, z, 1)
        return RoomObject(id: id, category: "table", transform: try SpatialTransform(validating: matrix),
                          dimensions: CodableVector3(SIMD3(width, height, depth)), confidence: .high)
    }

    /// Placing open, close by the guide's own stage, `away` from the top's edge, held still for `seconds` from `start`,
    /// 15 looks a second.
    private func hold(_ walk: inout TestWalk, from start: TimeInterval, seconds: TimeInterval, at camera: SIMD3<Float> = SIMD3(0, 1.3, 0),
                      away: (Int) -> Float? = { _ in 0.3 }) {
        var now = start
        var look = 0
        while now <= start + seconds + 1e-6 {
            walk.look(placingIsOpen: true, isClose: true, awayMeters: away(look), camera: camera, now: now)
            now += 1.0 / 15
            look += 1
        }
    }

    /// Into the hold step, from a standing start.
    private func atTheSpot() -> TestWalk {
        var walk = TestWalk()
        walk.look(placingIsOpen: true, isClose: true, awayMeters: 0.3, camera: SIMD3(0, 1.3, 0), now: 0)
        return walk
    }

    // MARK: - The steps

    func testTheWalkStartsByLookingAroundAndFollowsTheArrowsOncePlacingOpens() {
        var walk = TestWalk()
        XCTAssertEqual(walk.step, .lookAround)
        XCTAssertEqual(walk.line, "Look at the walls on your left, ahead and on your right, then the floor")
        walk.look(placingIsOpen: false, isClose: false, awayMeters: 4, camera: .zero, now: 0)
        XCTAssertEqual(walk.step, .lookAround, "the room isn't found yet")
        XCTAssertFalse(walk.countsAsAVisit, "a visit that never found the room isn't counted")
        walk.look(placingIsOpen: true, isClose: false, awayMeters: 4, camera: .zero, now: 1)
        XCTAssertEqual(walk.step, .followArrows)
        XCTAssertEqual(walk.line, "Follow the arrows")
        XCTAssertTrue(walk.countsAsAVisit)
        XCTAssertFalse(walk.showsMarkCorner, "no corners while walking")
        XCTAssertFalse(walk.asksTheQuestions)
    }

    func testTheGuidesOwnCloseStageStartsTheHoldAndOnlyFiveStillSecondsMoveOn() {
        var walk = TestWalk()
        walk.look(placingIsOpen: true, isClose: false, awayMeters: 1.0, camera: .zero, now: 0)
        XCTAssertEqual(walk.step, .followArrows, "near the top, but the guide still leads")
        walk.look(placingIsOpen: true, isClose: true, awayMeters: 0.9, camera: .zero, now: 0.1)
        XCTAssertEqual(walk.step, .holdStill)
        XCTAssertEqual(walk.line, "Hold the iPad still over the green for 5 seconds")
        XCTAssertTrue(walk.showsMarkCorner, "Mark Corner shows from the spot on")
        hold(&walk, from: 0.2, seconds: 4.5)
        XCTAssertEqual(walk.step, .holdStill, "4.5 s is not 5")
        hold(&walk, from: 4.8, seconds: 0.5)
        XCTAssertEqual(walk.step, .tapCorners)
    }

    /// Review 1, I1: a spot 1.2 m inside a big top. The guide is close from 1.6 m to the spot, and the person stands
    /// 0.3 m from the top's edge: the hold starts and finishes.
    func testASpotDeepInsideABigTopStillReachesTheHoldAndFinishesIt() throws {
        let island = try box(x: 0, z: 0, width: 2.4, depth: 2.4, height: 0.9)
        let person = SIMD3<Float>(0, 1.3, 1.5)
        XCTAssertEqual(TestWalk.distanceToTop(from: person, box: island), 0.3, accuracy: 1e-5)
        var walk = TestWalk()
        walk.look(placingIsOpen: true, isClose: true, awayMeters: TestWalk.distanceToTop(from: person, box: island), camera: person, now: 0)
        XCTAssertEqual(walk.step, .holdStill)
        hold(&walk, from: 0.1, seconds: 5.1, at: person)
        XCTAssertEqual(walk.step, .tapCorners)
    }

    /// Review 1, I1: readings that wobble round 1 m from the top's edge don't stop the hold; only clearly away does.
    func testReadingsThatWobbleNearTheTopDontStopTheHold() {
        var walk = atTheSpot()
        hold(&walk, from: 0.1, seconds: 5.1, away: { $0 % 2 == 0 ? 0.95 : 1.05 })
        XCTAssertEqual(walk.step, .tapCorners, "within 1.2 m of the top the hold goes on")
    }

    func testClearlyAwayFromTheTopTheHoldWaitsButNeverGoesBackAStep() {
        var walk = atTheSpot()
        hold(&walk, from: 0.1, seconds: 3)
        hold(&walk, from: 3.2, seconds: 3, away: { _ in TestWalkConstants.awayMeters + 0.1 })
        XCTAssertEqual(walk.step, .holdStill, "still the spot's step, waiting")
        walk.look(placingIsOpen: false, isClose: true, awayMeters: 0.3, camera: SIMD3(0, 1.3, 0), now: 6.3)
        XCTAssertEqual(walk.step, .holdStill, "the room lost for a moment: the step stays")
        hold(&walk, from: 6.4, seconds: 4.5)
        XCTAssertEqual(walk.step, .holdStill, "the wait starts the 5 s again")
        hold(&walk, from: 10.95, seconds: 0.6)
        XCTAssertEqual(walk.step, .tapCorners)
    }

    func testWithoutTheTopsEdgeTheGuidesStageDecidesWhetherTheHoldGoesOn() {
        var walk = TestWalk()
        walk.look(placingIsOpen: true, isClose: true, awayMeters: nil, camera: .zero, now: 0)
        XCTAssertEqual(walk.step, .holdStill)
        walk.look(placingIsOpen: true, isClose: false, awayMeters: nil, camera: .zero, now: 0.1)
        hold(&walk, from: 0.2, seconds: 4, at: .zero, away: { _ in nil })
        walk.look(placingIsOpen: true, isClose: false, awayMeters: nil, camera: .zero, now: 4.3)
        hold(&walk, from: 4.4, seconds: 4, at: .zero, away: { _ in nil })
        XCTAssertEqual(walk.step, .holdStill, "the guide said far in between, so the 5 s started again")
        hold(&walk, from: 8.45, seconds: 1.2, at: .zero, away: { _ in nil })
        XCTAssertEqual(walk.step, .tapCorners)
    }

    /// Review 1, M9: the still limit itself, 15 cm.
    func testAMoveOf14CentimetresHoldsAndOneOf16StartsTheHoldAgain() {
        var walk = atTheSpot()
        hold(&walk, from: 0, seconds: 3)
        hold(&walk, from: 3.05, seconds: 2.1, at: SIMD3(0.14, 1.3, 0))
        XCTAssertEqual(walk.step, .tapCorners, "14 cm is still")

        var moved = atTheSpot()
        hold(&moved, from: 0, seconds: 3)
        hold(&moved, from: 3.05, seconds: 2.1, at: SIMD3(0.16, 1.3, 0))
        XCTAssertEqual(moved.step, .holdStill, "16 cm starts the hold again")
        hold(&moved, from: 5.2, seconds: 3, at: SIMD3(0.16, 1.3, 0))
        XCTAssertEqual(moved.step, .tapCorners, "5 still seconds since the move")
    }

    func testAPauseInTheLooksStartsTheHoldAgain() {
        var walk = atTheSpot()
        hold(&walk, from: 0, seconds: 3)
        hold(&walk, from: 4.0, seconds: 3)
        XCTAssertEqual(walk.step, .holdStill, "3 s since the pause")
        hold(&walk, from: 7.05, seconds: 2.1)
        XCTAssertEqual(walk.step, .tapCorners)
    }

    func testARoomWithNoSpotGoesStraightToTheHold() {
        var walk = TestWalk()
        walk.look(placingIsOpen: true, isClose: true, awayMeters: nil, camera: .zero, now: 0)
        XCTAssertEqual(walk.step, .holdStill, "nothing to follow")
    }

    // MARK: - The corners

    func testTheNearLeftCornerThenTheNearRightThenTheQuestions() throws {
        let desk = try box(x: 0, z: 0, width: 1.0, depth: 0.6, height: 0.75, id: deskID)
        var walk = TestWalk()
        XCTAssertEqual(walk.markCorner(SIMD3(-0.5, 0.75, 0.3), box: desk), .notAskedFor, "no corner before the spot")
        XCTAssertTrue(walk.corners.isEmpty)
        walk = atTheSpot()
        hold(&walk, from: 0.1, seconds: 5.1)
        XCTAssertEqual(walk.line, "Aim at the near left corner of the top, then tap Mark Corner")
        XCTAssertEqual(walk.markCorner(SIMD3(-0.5, 0.75, 0.3), box: desk), .marked)
        XCTAssertEqual(walk.line, "Now aim at the near right corner, then tap Mark Corner")
        XCTAssertTrue(walk.showsMarkCorner)
        XCTAssertEqual(walk.markCorner(SIMD3(0.5, 0.75, 0.3), box: desk), .marked)
        XCTAssertEqual(walk.step, .questions)
        XCTAssertNil(walk.line, "the questions take the line's place")
        XCTAssertFalse(walk.showsMarkCorner)
        XCTAssertTrue(walk.asksTheQuestions)
        XCTAssertEqual(walk.markCorner(SIMD3(0.5, 0.75, -0.3), box: desk), .notAskedFor)
        XCTAssertEqual(walk.corners.map(\.point), [SIMD3(-0.5, 0.75, 0.3), SIMD3(0.5, 0.75, 0.3)])
        hold(&walk, from: 6, seconds: 6)
        XCTAssertEqual(walk.step, .questions, "the looks never take the questions away")
    }

    func testACornerMarkedDuringTheHoldCountsAndMovesOn() throws {
        var walk = atTheSpot()
        XCTAssertEqual(walk.markCorner(SIMD3(1, 0.9, 2), box: nil), .marked, "a corner may come before the 5 s are up")
        XCTAssertEqual(walk.step, .tapCorners)
    }

    /// Review 1, M1 and review 2, I4: aimed a little past the edge, the ray meets the floor behind the table; that
    /// isn't a corner.
    func testTheFloorBehindTheTableIsNotACorner() throws {
        let desk = try box(x: 0, z: 0, width: 1.0, depth: 0.6, height: 0.75, id: deskID)
        var walk = atTheSpot()
        XCTAssertEqual(walk.markCorner(SIMD3(-0.5, 0.02, -1.0), box: desk, topY: 0.74), .belowTheTop, "the floor, judged on the live top")
        XCTAssertEqual(walk.markCorner(SIMD3(-0.5, 0.02, -1.0), box: desk, topY: nil), .belowTheTop, "the floor, judged on the box")
        XCTAssertTrue(walk.corners.isEmpty)
        XCTAssertEqual(walk.step, .holdStill, "the step stays")
    }

    /// Review 2, I4: the scan drew the desk's box 15 cm too tall (the live tops accept up to 20 cm). A mark on the real
    /// corner is judged against the live top the green stands on, and counts.
    func testABoxDrawnTooTallStillTakesARealCorner() throws {
        let tooTall = try box(x: 0, z: 0, width: 1.0, depth: 0.6, height: 0.90, id: deskID)
        var walk = atTheSpot()
        XCTAssertEqual(walk.markCorner(SIMD3(-0.5, 0.75, -0.3), box: tooTall, topY: 0.75), .marked)
        XCTAssertEqual(walk.corners.count, 1)
        // With no live top read, the box's top decides, within 25 cm.
        XCTAssertEqual(walk.markCorner(SIMD3(0.5, 0.75, -0.3), box: tooTall, topY: nil), .marked, "15 cm under the box's top")
        XCTAssertEqual(TestWalkConstants.cornerBelowTheTopMeters, 0.25)
    }

    func testTheAnswersCanBeChangedUntilTheScreenCloses() {
        var walk = TestWalk()
        walk.answer(.partlyOff)
        walk.answer(.jumpy)
        walk.answer(.onTheTop)
        XCTAssertEqual(walk.green, .onTheTop)
        XCTAssertEqual(walk.sensor, .jumpy)
    }

    // MARK: - The texts

    func testTheQuestionsAndTheirButtonsInTitleCase() {
        XCTAssertEqual(TestWalkText.greenQuestion, "The green was:")
        XCTAssertEqual(TestWalkGreenAnswer.allCases.map(\.title), ["On the Top", "Partly Off", "Off"])
        XCTAssertEqual(TestWalkText.sensorQuestion, "The white sensor was:")
        XCTAssertEqual(TestWalkSensorAnswer.allCases.map(\.title), ["Still", "Jumpy"])
        XCTAssertEqual(TestWalkText.markCorner, "Mark Corner")
        XCTAssertEqual(TestWalkGreenAnswer.allCases.map(\.rawValue), ["onTheTop", "partlyOff", "off"])
        XCTAssertEqual(TestWalkSensorAnswer.allCases.map(\.rawValue), ["still", "jumpy"])
    }

    func testTheWalksTextsAreMessagesOfTheTableWithAKind() {
        let table = Set(AppMessage.annotateTestWalk.texts)
        for text in TestWalkText.screenTexts { XCTAssertTrue(table.contains(text), text) }
        XCTAssertEqual(AppMessage.annotateTestWalk.kind, .information)
        XCTAssertEqual(AppMessage.annotateTestWalk.place, .annotationScreen)
        let settings = Set(AppMessage.settingsTestWalk.texts)
        for text in TestWalkText.settingsTexts { XCTAssertTrue(settings.contains(text), text) }
        XCTAssertEqual(AppMessage.settingsTestWalk.kind, .information)
        XCTAssertEqual(AppMessage.settingsTestWalk.place, .settings)
        for text in TestWalkText.screenTexts + TestWalkText.settingsTexts {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.contains("!"), text)
        }
    }

    func testTheSwitchIsOffUntilTurnedOnAndHasAShortLine() {
        XCTAssertFalse(TestWalkText.isOnByDefault)
        XCTAssertEqual(TestWalkText.switchSection, "Test walk")
        XCTAssertEqual(TestWalkText.switchTitle, "Show the Steps")
        XCTAssertEqual(TestWalkText.switchFooter, "Shows the steps of a short walk on the CO2 sensor's camera screen, so builds can be compared fairly.")
    }

    // MARK: - The corners against the box

    func testTheTopCornersOfABoxSeenFromAbove() throws {
        let table = try box(x: 1, z: 2, width: 1.0, depth: 0.5, height: 0.75)
        let corners = TestWalk.topCorners(of: table)
        XCTAssertEqual(corners.count, 4)
        let expected: [SIMD2<Float>] = [SIMD2(0.5, 1.75), SIMD2(1.5, 1.75), SIMD2(1.5, 2.25), SIMD2(0.5, 2.25)]
        for point in expected {
            XCTAssertTrue(corners.contains { simd_distance(SIMD2($0.x, $0.z), point) < 1e-5 }, "\(point)")
        }
        for corner in corners { XCTAssertEqual(corner.y, 0.75, accuracy: 1e-5, "on the top") }
    }

    func testCornerToBoxIsTheDistanceToTheNearestTopCornerSeenFromAbove() throws {
        let table = try box(x: 0, z: 0, width: 1.0, depth: 0.6, height: 0.75)
        // 3 cm and 4 cm off the near left corner (-0.5, -0.3), and 20 cm higher: 5 cm seen from above.
        XCTAssertEqual(TestWalk.cornerToBox(SIMD3(-0.47, 0.95, -0.34), box: table), 0.05, accuracy: 1e-5)
        // On the right far corner.
        XCTAssertEqual(TestWalk.cornerToBox(SIMD3(0.5, 0.75, 0.3), box: table), 0, accuracy: 1e-5)
    }

    /// Review 1, M9: 30 degrees, so a turn the wrong way round can't pass (a quarter turn could).
    func testCornerToBoxFollowsABoxTurned30Degrees() throws {
        let turned = try box(x: 2, z: -1, width: 1.0, depth: 0.4, height: 0.9, degrees: 30)
        // Its local corner (+0.5, +0.2) turned 30 degrees about the vertical: x' = x cos + z sin, z' = -x sin + z cos.
        let angle = Float(30) * .pi / 180
        let corner = SIMD3<Float>(2 + 0.5 * cos(angle) + 0.2 * sin(angle), 0.9, -1 - 0.5 * sin(angle) + 0.2 * cos(angle))
        XCTAssertEqual(TestWalk.cornerToBox(corner, box: turned), 0, accuracy: 1e-4)
        XCTAssertEqual(TestWalk.cornerToBox(corner + SIMD3(0.03, 0, 0.04), box: turned), 0.05, accuracy: 1e-4)
        let wrongWay = try box(x: 2, z: -1, width: 1.0, depth: 0.4, height: 0.9, degrees: -30)
        XCTAssertGreaterThan(TestWalk.cornerToBox(corner, box: wrongWay), 0.1, "turned the other way it is off")
    }

    func testDistanceToTheTopIsSeenFromAboveAndNoneInside() throws {
        let table = try box(x: 0, z: 0, width: 1.8, depth: 1.0, height: 0.75)
        XCTAssertEqual(TestWalk.distanceToTop(from: SIMD3(0, 1.3, 0.8), box: table), 0.3, accuracy: 1e-5)
        XCTAssertEqual(TestWalk.distanceToTop(from: SIMD3(1.2, 1.3, 0.9), box: table), simd_length(SIMD2<Float>(0.3, 0.4)), accuracy: 1e-5)
        XCTAssertEqual(TestWalk.distanceToTop(from: SIMD3(0.2, 1.3, 0.1), box: table), 0, "over the top")
    }

    // MARK: - The recorder line

    func testTheRecorderLineHasEveryKeyInOrder() throws {
        let desk = try box(x: 0, z: 0, width: 1.0, depth: 0.6, height: 0.75, id: deskID)
        var walk = atTheSpot()
        walk.markCorner(SIMD3(-0.47, 0.751, -0.34), box: desk)
        walk.markCorner(SIMD3(0.5, 0.75, 0.3), box: desk)
        walk.answer(.partlyOff)
        walk.answer(.still)
        XCTAssertEqual(walk.recordLine(build: 103, copy: .dev, roomID: roomID, visit: 2),
                       "test walk: build=103 copy=dev room=1A2B3C4D visit=2 step=questions green=partlyOff sensor=still "
                       + "corner1=(-0.470,0.751,-0.340) corner2=(0.500,0.750,0.300) box1=D35C0001 box2=D35C0001 "
                       + "cornerToBox1=0.050m cornerToBox2=0.000m")
    }

    /// Review 1, I2: the target changed after the corners (Another Spot, or a rest on another green); each corner is
    /// still measured against the box it was marked on.
    func testEachCornerKeepsTheBoxItWasMarkedOn() throws {
        let desk = try box(x: 0, z: 0, width: 1.0, depth: 0.6, height: 0.75, id: deskID)
        let sideTable = try box(x: 1.5, z: 0, width: 0.5, depth: 0.5, height: 0.6, id: sideTableID)
        var walk = atTheSpot()
        walk.markCorner(SIMD3(-0.47, 0.75, -0.34), box: desk)
        walk.markCorner(SIMD3(1.25, 0.6, 0.25), box: sideTable)
        let line = walk.recordLine(build: 103, copy: .dev, roomID: roomID, visit: 1)
        XCTAssertTrue(line.contains("box1=D35C0001 box2=5DE70002 cornerToBox1=0.050m cornerToBox2=0.000m"), line)
    }

    func testWhatWasNotDoneIsNone() {
        let walk = TestWalk()
        XCTAssertEqual(walk.recordLine(build: nil, copy: nil, roomID: roomID, visit: nil),
                       "test walk: build=none copy=none room=1A2B3C4D visit=none step=lookAround green=none sensor=none corner1=none corner2=none "
                       + "box1=none box2=none cornerToBox1=none cornerToBox2=none")
        XCTAssertTrue(walk.recordLine(build: nil, copy: nil, roomID: roomID, visit: nil).hasPrefix(TestWalkText.linePrefix))
    }

    func testAMarkedCornerWithNoBoxHasNoDistance() {
        var walk = atTheSpot()
        walk.markCorner(SIMD3(1, 1, 1), box: nil)
        let line = walk.recordLine(build: 103, copy: .dev, roomID: roomID, visit: 1)
        XCTAssertTrue(line.contains("corner1=(1.000,1.000,1.000) corner2=none box1=none box2=none cornerToBox1=none cornerToBox2=none"), line)
    }

    /// The coordinator, review 1: the visit score line says when the walk was on, so walk visits are told apart.
    func testTheVisitLineSaysWhenTheWalkWasOn() {
        XCTAssertEqual(TestWalk.visitLine("visit score: build=103 copy=dev ghostMoves=2", walkIsOn: true),
                       "visit score: build=103 copy=dev ghostMoves=2 testWalk=on")
        XCTAssertEqual(TestWalk.visitLine("visit score: build=103 copy=dev ghostMoves=2", walkIsOn: false),
                       "visit score: build=103 copy=dev ghostMoves=2")
    }

    // MARK: - Which visit

    /// Review 2, m1: counted by the build, the copy (a dev copy or the archive) and the room.
    func testVisitsCountPerBuildCopyAndRoom() {
        var visits = TestWalkVisits()
        XCTAssertEqual(visits.next(build: 103, copy: .dev, roomID: roomID), 1)
        XCTAssertEqual(visits.next(build: 103, copy: .dev, roomID: roomID), 2)
        XCTAssertEqual(visits.next(build: 103, copy: .dev, roomID: UUID()), 1, "another room starts at 1")
        XCTAssertEqual(visits.next(build: 104, copy: .dev, roomID: roomID), 1, "a new build starts at 1")
        XCTAssertEqual(visits.next(build: 103, copy: .release, roomID: roomID), 1, "the archive of the build starts at 1")
        XCTAssertEqual(visits.next(build: nil, copy: nil, roomID: roomID), 1)
    }

    func testVisitsSurviveBeingSavedAndReadBack() throws {
        var visits = TestWalkVisits()
        _ = visits.next(build: 103, copy: .dev, roomID: roomID)
        let data = try JSONEncoder().encode(visits)
        var read = try JSONDecoder().decode(TestWalkVisits.self, from: data)
        XCTAssertEqual(read.next(build: 103, copy: .dev, roomID: roomID), 2)
    }
}
