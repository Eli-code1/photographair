import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 131 (B1 of ar-testing-plan.md, section 5): the test walk of a dev copy. One step line through the walk, Mark
/// Corner for two corners of the top, two questions at the end, and one recorder line at close for the scorer.
final class TestWalkTests: XCTestCase {
    private let roomID = UUID(uuidString: "1A2B3C4D-0000-4000-8000-000000000001")!

    /// A box of `width` (x) by `depth` (z) and `height`, standing on the floor at (x, z), turned `degrees` about the
    /// vertical.
    private func box(x: Float, z: Float, width: Float, depth: Float, height: Float, degrees: Float = 0) throws -> RoomObject {
        let turn = simd_float4x4(simd_quatf(angle: degrees * .pi / 180, axis: SIMD3(0, 1, 0)))
        var matrix = turn
        matrix.columns.3 = SIMD4(x, height / 2, z, 1)
        return RoomObject(category: "table", transform: try SpatialTransform(validating: matrix),
                          dimensions: CodableVector3(SIMD3(width, height, depth)), confidence: .high)
    }

    /// Placing open, at the spot, held still for `seconds` from `start`, 15 looks a second.
    private func hold(_ walk: inout TestWalk, from start: TimeInterval, seconds: TimeInterval, at camera: SIMD3<Float> = SIMD3(0, 1.3, 0)) {
        var now = start
        while now <= start + seconds + 1e-6 {
            walk.look(placingIsOpen: true, spotMeters: 0.6, camera: camera, now: now)
            now += 1.0 / 15
        }
    }

    // MARK: - The steps

    func testTheWalkStartsByLookingAroundAndFollowsTheArrowsOncePlacingOpens() {
        var walk = TestWalk()
        XCTAssertEqual(walk.step, .lookAround)
        XCTAssertEqual(walk.line, "Look at the walls on your left, ahead and on your right, then the floor")
        walk.look(placingIsOpen: false, spotMeters: 4, camera: .zero, now: 0)
        XCTAssertEqual(walk.step, .lookAround, "the room isn't found yet")
        walk.look(placingIsOpen: true, spotMeters: 4, camera: .zero, now: 1)
        XCTAssertEqual(walk.step, .followArrows)
        XCTAssertEqual(walk.line, "Follow the arrows")
        XCTAssertFalse(walk.showsMarkCorner, "no corners while walking")
        XCTAssertFalse(walk.asksTheQuestions)
    }

    func testAtTheSpotItAsksToHoldStillAndOnlyFiveStillSecondsMoveOn() {
        var walk = TestWalk()
        walk.look(placingIsOpen: true, spotMeters: 3, camera: .zero, now: 0)
        walk.look(placingIsOpen: true, spotMeters: TestWalkConstants.nearMeters + 0.05, camera: .zero, now: 0.1)
        XCTAssertEqual(walk.step, .followArrows, "not yet within a metre of the spot")
        walk.look(placingIsOpen: true, spotMeters: 0.8, camera: .zero, now: 0.2)
        XCTAssertEqual(walk.step, .holdStill)
        XCTAssertEqual(walk.line, "Hold still at the spot for 5 seconds")
        XCTAssertTrue(walk.showsMarkCorner, "Mark Corner shows from the spot on")
        hold(&walk, from: 0.3, seconds: 4.5)
        XCTAssertEqual(walk.step, .holdStill, "4.5 s is not 5")
        hold(&walk, from: 4.9, seconds: 0.5)
        XCTAssertEqual(walk.step, .tapCorners)
        XCTAssertEqual(walk.line, "Tap two corners of the top")
    }

    func testMovingAwayOrAPauseInTheLooksStartsTheHoldAgain() {
        var walk = TestWalk()
        walk.look(placingIsOpen: true, spotMeters: 0.6, camera: .zero, now: 0)
        XCTAssertEqual(walk.step, .holdStill)
        hold(&walk, from: 0, seconds: 3)
        // A step of 20 cm: the hold starts again there.
        hold(&walk, from: 3.1, seconds: 3, at: SIMD3(0.2, 0, 0))
        XCTAssertEqual(walk.step, .holdStill, "3 s since the move")
        // A pause of a second in the looks (the screen was busy): the hold starts again.
        hold(&walk, from: 7.2, seconds: 3, at: SIMD3(0.2, 0, 0))
        XCTAssertEqual(walk.step, .holdStill, "3 s since the pause")
        hold(&walk, from: 10.25, seconds: 2.5, at: SIMD3(0.2, 0, 0))
        XCTAssertEqual(walk.step, .tapCorners, "5 still seconds on end")
    }

    func testWalkingAwayFromTheSpotStopsTheHoldButNeverGoesBackAStep() {
        var walk = TestWalk()
        walk.look(placingIsOpen: true, spotMeters: 0.6, camera: .zero, now: 0)
        hold(&walk, from: 0, seconds: 3)
        for step in 0..<60 {
            walk.look(placingIsOpen: true, spotMeters: 2.5, camera: .zero, now: 3.1 + Double(step) / 15)
        }
        XCTAssertEqual(walk.step, .holdStill, "still the spot's step")
        walk.look(placingIsOpen: false, spotMeters: 0.6, camera: .zero, now: 7.2)
        XCTAssertEqual(walk.step, .holdStill, "the room lost for a moment: the step stays")
        hold(&walk, from: 7.3, seconds: 5.1)
        XCTAssertEqual(walk.step, .tapCorners)
    }

    func testARoomWithNoSpotGoesStraightToTheHold() {
        var walk = TestWalk()
        walk.look(placingIsOpen: true, spotMeters: nil, camera: .zero, now: 0)
        XCTAssertEqual(walk.step, .holdStill, "nothing to follow")
    }

    func testTwoCornersThenTheQuestionsAndNoThirdCorner() {
        var walk = TestWalk()
        XCTAssertFalse(walk.markCorner(SIMD3(1, 0.9, 2)), "no corner before the spot")
        XCTAssertTrue(walk.corners.isEmpty)
        walk.look(placingIsOpen: true, spotMeters: 0.6, camera: .zero, now: 0)
        XCTAssertTrue(walk.markCorner(SIMD3(1, 0.9, 2)), "a corner may come before the 5 s are up")
        XCTAssertEqual(walk.step, .tapCorners)
        XCTAssertEqual(walk.line, "Tap one more corner of the top")
        XCTAssertTrue(walk.showsMarkCorner)
        XCTAssertTrue(walk.markCorner(SIMD3(2, 0.9, 2)))
        XCTAssertEqual(walk.step, .questions)
        XCTAssertNil(walk.line, "the questions take the line's place")
        XCTAssertFalse(walk.showsMarkCorner)
        XCTAssertTrue(walk.asksTheQuestions)
        XCTAssertFalse(walk.markCorner(SIMD3(3, 0.9, 2)))
        XCTAssertEqual(walk.corners, [SIMD3(1, 0.9, 2), SIMD3(2, 0.9, 2)])
        hold(&walk, from: 1, seconds: 6)
        XCTAssertEqual(walk.step, .questions, "the looks never take the questions away")
    }

    func testTheAnswersCanBeChangedUntilTheScreenCloses() {
        var walk = TestWalk()
        walk.answer(.partlyOff)
        walk.answer(.jumpy)
        walk.answer(.onTheTop)
        XCTAssertEqual(walk.green, .onTheTop)
        XCTAssertEqual(walk.sensor, .jumpy)
    }

    // MARK: - The questions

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

    func testTheSwitchIsOffUntilTurnedOn() {
        XCTAssertFalse(TestWalkText.isOnByDefault)
        XCTAssertEqual(TestWalkText.switchTitle, "Test Walk")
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

    func testCornerToBoxFollowsATurnedBox() throws {
        let turned = try box(x: 2, z: -1, width: 1.0, depth: 0.4, height: 0.9, degrees: 90)
        // Turned a quarter: its width lies along z, so a corner is at (2 - 0.2, -1 - 0.5) or the like.
        XCTAssertEqual(TestWalk.cornerToBox(SIMD3(1.8, 0.9, -1.5), box: turned), 0, accuracy: 1e-4)
        XCTAssertEqual(TestWalk.cornerToBox(SIMD3(1.5, 0.9, -1.0), box: turned), simd_distance(SIMD2(1.5, -1.0), SIMD2(1.8, -1.5)), accuracy: 1e-4)
    }

    // MARK: - The recorder line

    func testTheRecorderLineHasEveryKeyInOrder() throws {
        var walk = TestWalk()
        walk.look(placingIsOpen: true, spotMeters: 0.6, camera: .zero, now: 0)
        walk.markCorner(SIMD3(-0.47, 0.751, -0.34))
        walk.markCorner(SIMD3(0.5, 0.75, 0.3))
        walk.answer(.partlyOff)
        walk.answer(.still)
        let table = try box(x: 0, z: 0, width: 1.0, depth: 0.6, height: 0.75)
        XCTAssertEqual(walk.recordLine(build: 103, copy: "dev", roomID: roomID, visit: 2, box: table),
                       "test walk: build=103 copy=dev room=1A2B3C4D visit=2 green=partlyOff sensor=still corner1=(-0.470,0.751,-0.340) "
                       + "corner2=(0.500,0.750,0.300) cornerToBox1=0.050m cornerToBox2=0.000m")
    }

    func testWhatWasNotDoneIsNone() {
        let walk = TestWalk()
        XCTAssertEqual(walk.recordLine(build: nil, copy: nil, roomID: roomID, visit: 1, box: nil),
                       "test walk: build=none copy=none room=1A2B3C4D visit=1 green=none sensor=none corner1=none corner2=none "
                       + "cornerToBox1=none cornerToBox2=none")
        XCTAssertTrue(walk.recordLine(build: nil, copy: nil, roomID: roomID, visit: 1, box: nil).hasPrefix(TestWalkText.linePrefix))
    }

    func testAMarkedCornerWithNoBoxHasNoDistance() {
        var walk = TestWalk()
        walk.look(placingIsOpen: true, spotMeters: nil, camera: .zero, now: 0)
        walk.markCorner(SIMD3(1, 1, 1))
        let line = walk.recordLine(build: 103, copy: "dev", roomID: roomID, visit: 1, box: nil)
        XCTAssertTrue(line.contains("corner1=(1.000,1.000,1.000) corner2=none cornerToBox1=none cornerToBox2=none"), line)
    }

    // MARK: - Which visit

    func testVisitsCountPerBuildAndRoom() {
        var visits = TestWalkVisits()
        XCTAssertEqual(visits.next(build: 103, roomID: roomID), 1)
        XCTAssertEqual(visits.next(build: 103, roomID: roomID), 2)
        let other = UUID()
        XCTAssertEqual(visits.next(build: 103, roomID: other), 1, "another room starts at 1")
        XCTAssertEqual(visits.next(build: 104, roomID: roomID), 1, "a new build starts at 1")
        XCTAssertEqual(visits.next(build: nil, roomID: roomID), 1)
    }

    func testVisitsSurviveBeingSavedAndReadBack() throws {
        var visits = TestWalkVisits()
        _ = visits.next(build: 103, roomID: roomID)
        let data = try JSONEncoder().encode(visits)
        var read = try JSONDecoder().decode(TestWalkVisits.self, from: data)
        XCTAssertEqual(read.next(build: 103, roomID: roomID), 2)
    }
}
