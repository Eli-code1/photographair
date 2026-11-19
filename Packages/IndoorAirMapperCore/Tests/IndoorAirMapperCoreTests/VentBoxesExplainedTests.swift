import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b107. The owner (2026-11-18): someone might see a dashed box during the scan and not know
/// what it means, so the first box gets a short callout with an arrow; and after the scan
/// "Vents Found (4)" read as four vents found, when it meant four possible vents still to answer
/// (the ones tapped as vents during the scan were already kept).
final class VentBoxesExplainedTests: XCTestCase {
    private let first = UUID()
    private let second = UUID()
    private let roomID = UUID(uuidString: "00000000-0000-4000-8000-0000000000B7") ?? UUID()
    private let scanEnd = Date(timeIntervalSince1970: 10_000)

    // MARK: - Ruling 1: the first-box hint, its words

    func testTheHintSaysWhatTheBoxesAreAndWhatToDo() {
        XCTAssertEqual(VentBoxHintText.text, "Boxes show possible vents. Tap one if it's a vent.")
        XCTAssertEqual(AppMessage.captureVentBoxHint.kind, .information)
        XCTAssertEqual(AppMessage.captureVentBoxHint.place, .captureScreen)
        XCTAssertEqual(AppMessage.captureVentBoxHint.texts, [VentBoxHintText.text])
    }

    func testTheHintIsCalmAndNeverSaysHowAVentWasChosen() {
        let text = VentBoxHintText.text.lowercased()
        for word in ["tracking", "frame", "coordinate", "relocalize", "features", "score", "points", "detector", "look", "please", "!", "\u{2014}"] {
            XCTAssertFalse(text.contains(word), word)
        }
    }

    // MARK: - Ruling 1: shown once on this iPad

    func testTheHintWaitsForTheFirstBoxAndPointsAtIt() {
        var hint = VentBoxHint(shownBefore: false)
        XCTAssertFalse(hint.shows, "no box yet")
        hint.update(drawn: [])
        XCTAssertFalse(hint.shows)
        hint.update(drawn: [first])
        XCTAssertTrue(hint.shows)
        XCTAssertEqual(hint.anchorID, first)
        hint.update(drawn: [second, first])
        XCTAssertEqual(hint.anchorID, first, "it stays with the box it first pointed at")
        hint.update(drawn: [second])
        XCTAssertEqual(hint.anchorID, second, "that box is gone: the next one drawn")
        hint.update(drawn: [])
        XCTAssertFalse(hint.shows, "no box, no hint")
        XCTAssertFalse(hint.isOver, "it comes back with the next box")
    }

    func testATapOnAnyBoxOrItsXWhileItShowsEndsItAndIsRemembered() {
        var hint = VentBoxHint(shownBefore: false)
        hint.update(drawn: [first])
        hint.appeared(at: 100)
        hint.outlineTouched(at: 100.5)
        XCTAssertTrue(hint.isOver)
        XCTAssertFalse(hint.shows)
        XCTAssertTrue(hint.isSeen, "it was on the screen when the box was tapped")
        hint.update(drawn: [first, second])
        XCTAssertFalse(hint.shows, "never again in this scan")
    }

    func testItGoesAfterEightSecondsOnTheScreen() {
        XCTAssertEqual(VentBoxHint.seconds, 8)
        var hint = VentBoxHint(shownBefore: false)
        hint.update(drawn: [first])
        hint.appeared(at: 100)
        hint.tick(at: 107.9)
        XCTAssertFalse(hint.isOver)
        hint.tick(at: 108)
        XCTAssertTrue(hint.isOver)
        XCTAssertFalse(hint.shows)
        XCTAssertTrue(hint.isSeen)
    }

    /// Review finding 1: during a quick sweep the box leaves the picture; the seconds count only
    /// while the hint is on the screen, and a glimpse doesn't use it up.
    func testOnlyTheSecondsOnTheScreenCount() {
        var hint = VentBoxHint(shownBefore: false)
        hint.update(drawn: [first])
        hint.appeared(at: 100)
        hint.disappeared(at: 100.5)
        hint.update(drawn: [])
        hint.tick(at: 130)
        XCTAssertFalse(hint.isOver, "30 seconds without a box on the screen use nothing up")
        XCTAssertFalse(hint.isSeen, "half a second is too short to read")
        XCTAssertEqual(hint.visibleSeconds(at: 130), 0.5, accuracy: 0.001)
        hint.update(drawn: [second])
        XCTAssertTrue(hint.shows, "back with the next box")
        hint.appeared(at: 131)
        hint.tick(at: 138.4)
        XCTAssertFalse(hint.isOver, "7.9 seconds on the screen so far")
        XCTAssertTrue(hint.isSeen, "long enough to read")
        hint.tick(at: 138.5)
        XCTAssertTrue(hint.isOver, "8 seconds on the screen in all")
    }

    func testItIsRememberedOnlyOnceItWasOnTheScreenLongEnoughToRead() {
        XCTAssertEqual(VentBoxHint.readSeconds, 2)
        var hint = VentBoxHint(shownBefore: false)
        hint.update(drawn: [first])
        XCTAssertFalse(hint.isSeen, "a box alone is not a hint seen: it may not fit on the screen")
        hint.appeared(at: 10)
        hint.tick(at: 11.9)
        XCTAssertFalse(hint.isSeen)
        hint.tick(at: 12)
        XCTAssertTrue(hint.isSeen, "stored once it was readable")
        XCTAssertFalse(hint.isOver)

        var later = VentBoxHint(shownBefore: true)
        later.update(drawn: [first])
        XCTAssertFalse(later.shows)
        later.appeared(at: 0)
        later.tick(at: 20)
        XCTAssertFalse(later.shows)
    }

    func testATapBeforeTheHintShowedEndsItForThisScanOnly() {
        var hint = VentBoxHint(shownBefore: false)
        hint.update(drawn: [first])
        hint.outlineTouched(at: 5)
        XCTAssertTrue(hint.isOver, "the person found the boxes on their own in this scan")
        XCTAssertFalse(hint.isSeen, "never on the screen: the next scan may still show it")
    }

    func testTheStoredFlagAndTheArguments() {
        XCTAssertEqual(VentBoxHint.storedKey, "ventBoxHintShown")
        XCTAssertEqual(VentBoxHint.resetArgument, "-resetVentBoxHint")
        XCTAssertEqual(VentBoxHint.storedFlagArgument, "-ventBoxHintStored")
    }

    // MARK: - Ruling 1: where it sits

    private let screen = VentHighlightBadgeLayout.ScreenRect(minimum: SIMD2(0, 0), maximum: SIMD2(1024, 1366))

    private func quad(_ x: Float, _ y: Float, _ w: Float, _ h: Float) -> [SIMD2<Float>] {
        [SIMD2(x, y), SIMD2(x + w, y), SIMD2(x + w, y + h), SIMD2(x, y + h)]
    }

    private func bounds(_ corners: [SIMD2<Float>]) -> VentHighlightBadgeLayout.ScreenRect {
        VentHighlightBadgeLayout.ScreenRect(
            minimum: corners.reduce(SIMD2(Float.infinity, .infinity), simd_min),
            maximum: corners.reduce(SIMD2(-Float.infinity, -.infinity), simd_max)
        )
    }

    private func badgeArea(_ center: SIMD2<Float>) -> VentHighlightBadgeLayout.ScreenRect {
        let half = VentHighlightBadgeLayout.hitDiameter / 2
        return VentHighlightBadgeLayout.ScreenRect(minimum: center - SIMD2(repeating: half), maximum: center + SIMD2(repeating: half))
    }

    private func isInside(_ rect: VentHighlightBadgeLayout.ScreenRect, _ outer: VentHighlightBadgeLayout.ScreenRect) -> Bool {
        rect.minimum.x >= outer.minimum.x && rect.minimum.y >= outer.minimum.y && rect.maximum.x <= outer.maximum.x && rect.maximum.y <= outer.maximum.y
    }

    func testItSitsUnderTheBoxWithTheArrowPointingUpAtIt() throws {
        let box = quad(400, 300, 200, 150)
        let badge = SIMD2<Float>(600, 300)
        let placement = try XCTUnwrap(VentBoxHintLayout.place(outline: box, badgeCenter: badge, in: screen))
        XCTAssertEqual(placement.side, .below)
        XCTAssertFalse(placement.rect.meets(bounds(box)), "never over the box")
        XCTAssertFalse(placement.rect.meets(badgeArea(badge)), "never over its X")
        XCTAssertTrue(isInside(placement.rect, screen))
        XCTAssertEqual(placement.arrowTip.y, 450 + VentBoxHintLayout.gap, accuracy: 0.01, "the arrow points at the box")
        XCTAssertGreaterThanOrEqual(placement.arrowTip.x, 400)
        XCTAssertLessThanOrEqual(placement.arrowTip.x, 600)
    }

    func testABoxAtTheBottomGetsTheHintAboveIt() throws {
        let box = quad(400, 1200, 200, 140)
        let placement = try XCTUnwrap(VentBoxHintLayout.place(outline: box, badgeCenter: SIMD2(600, 1200), in: screen))
        XCTAssertEqual(placement.side, .above)
        XCTAssertFalse(placement.rect.meets(bounds(box)))
        XCTAssertFalse(placement.rect.meets(badgeArea(SIMD2(600, 1200))))
        XCTAssertTrue(isInside(placement.rect, screen))
    }

    func testTheScreensOwnBarsAndOtherBoxesAreKeptClear() throws {
        let box = quad(400, 300, 200, 150)
        let bar = VentHighlightBadgeLayout.ScreenRect(minimum: SIMD2(0, 440), maximum: SIMD2(1024, 560))
        let placement = try XCTUnwrap(VentBoxHintLayout.place(outline: box, badgeCenter: SIMD2(600, 300), in: screen, keptClear: [bar]))
        XCTAssertFalse(placement.rect.meets(bar))
        XCTAssertNotEqual(placement.side, .below)
        let other = VentHighlightBadgeLayout.ScreenRect(minimum: SIMD2(300, 470), maximum: SIMD2(700, 600))
        let besideOther = try XCTUnwrap(VentBoxHintLayout.place(outline: box, badgeCenter: SIMD2(600, 300), in: screen, otherOutlines: [other]))
        XCTAssertFalse(besideOther.rect.meets(other), "another box is not covered while there is room elsewhere")
    }

    func testItStaysOnTheScreenBesideABoxAtTheEdge() throws {
        let box = quad(-40, 300, 120, 100)
        let placement = try XCTUnwrap(VentBoxHintLayout.place(outline: box, badgeCenter: SIMD2(80, 300), in: screen))
        XCTAssertTrue(isInside(placement.rect, screen))
        XCTAssertFalse(placement.rect.meets(bounds(box)))
        XCTAssertGreaterThanOrEqual(placement.arrowTip.x, -40)
        XCTAssertLessThanOrEqual(placement.arrowTip.x, 80, "the arrow still points into the box")
    }

    /// Review finding 7: a box that moves a little keeps its callout on the same side.
    func testItKeepsItsSideWhileItStillFits() throws {
        let box = quad(400, 300, 200, 150)
        let first = try XCTUnwrap(VentBoxHintLayout.place(outline: box, badgeCenter: SIMD2(600, 300), in: screen))
        XCTAssertEqual(first.side, .below)
        let above = try XCTUnwrap(VentBoxHintLayout.place(
            outline: quad(400, 1200, 200, 140), badgeCenter: SIMD2(600, 1200), in: screen
        ))
        XCTAssertEqual(above.side, .above)
        let kept = try XCTUnwrap(VentBoxHintLayout.place(outline: box, badgeCenter: SIMD2(600, 300), in: screen, previous: above))
        XCTAssertEqual(kept.side, .above, "above still fits, so it stays there")
        XCTAssertEqual(kept.slide, above.slide)
        let low = quad(400, 60, 200, 150)
        let moved = try XCTUnwrap(VentBoxHintLayout.place(outline: low, badgeCenter: SIMD2(600, 60), in: screen, previous: above))
        XCTAssertNotEqual(moved.side, .above, "no room above any more")
    }

    func testNoHintWhenItCannotFitWithoutCoveringTheBox() {
        // An iPhone held upright with a box filling most of the camera picture.
        let phone = VentHighlightBadgeLayout.ScreenRect(minimum: SIMD2(0, 60), maximum: SIMD2(390, 800))
        XCTAssertNil(VentBoxHintLayout.place(outline: quad(20, 80, 350, 700), badgeCenter: SIMD2(370, 80), in: phone))
    }

    func testItFitsBesideAnOrdinaryBoxOnAnIPhone() throws {
        let phone = VentHighlightBadgeLayout.ScreenRect(minimum: SIMD2(0, 60), maximum: SIMD2(390, 800))
        let box = quad(120, 250, 150, 110)
        let placement = try XCTUnwrap(VentBoxHintLayout.place(outline: box, badgeCenter: SIMD2(270, 250), in: phone))
        XCTAssertTrue(isInside(placement.rect, phone))
        XCTAssertFalse(placement.rect.meets(bounds(box)))
    }

    // MARK: - Ruling 2: one name for the list

    func testTheListIsPossibleVentsEverywhere() {
        XCTAssertEqual(HVACCandidateText.title, "Possible Vents")
        XCTAssertEqual(RoomFirstButtonRule.candidatesTitle, HVACCandidateText.title, "the room screen's row")
        XCTAssertEqual(AppWords.ventsFoundTool, HVACCandidateText.title, "the camera screen's tool")
        XCTAssertEqual(RoomScreenRules.title(of: .vents), "Possible Vents")
        XCTAssertEqual(AnnotateToolbarPolicy.ventsFoundTitle(count: 2), "Possible Vents (2)")
        XCTAssertEqual(HVACCandidateText.listTitle(count: 4), "Possible Vents (4)")
        XCTAssertEqual(HVACCandidateText.othersTitle(count: 4), "Others (4)", "the folded group keeps its name")
        XCTAssertEqual(HVACCandidateText.confirmSheetTitle, "Is This a Vent?")
        XCTAssertEqual(HVACCandidateText.ventButton, "Vent")
        XCTAssertEqual(HVACCandidateText.notAVentButton, "Not a Vent")
        for message in AppMessage.allCases {
            for text in message.texts {
                XCTAssertFalse(text.contains("Vents Found"), "\(message.rawValue): \(text)")
            }
        }
    }

    /// Review finding 9: the other places that still said "vents found" on the list's screens.
    func testTheListsOtherWordsSayPossibleVents() {
        XCTAssertEqual(HVACCandidateText.alignmentWarning,
                       "The room model may not line up with the camera view, so the possible vents from this scan may sit in the wrong place.")
        XCTAssertEqual(AppWords.roomModelLabel, "3D room model with the possible vents")
    }

    // MARK: - Ruling 2: Vents Kept on the scan-finished screen

    private func vent(markedDuringScan: Bool, createdAt: Date) -> HVACAnnotation {
        HVACAnnotation(
            type: .unknown, transform: .identity, detectionMethod: .visionAutomatic, userConfirmed: true,
            createdAt: createdAt, updatedAt: createdAt,
            provenance: AnnotationProvenance(
                placementMethod: .visionProjection, classificationMethod: .userConfirmed, detectionMethod: .visionRectangle, estimated: true,
                markedDuringScan: markedDuringScan ? true : nil
            )
        )
    }

    private func handPlaced(createdAt: Date) -> HVACAnnotation {
        HVACAnnotation(
            type: .supply, transform: .identity, detectionMethod: .manual, userConfirmed: true,
            createdAt: createdAt, updatedAt: createdAt,
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }

    /// Fix round 1 (review finding 2, the controller): every vent kept for this scan counts, the ones
    /// tapped during the scan and the ones saved with Vent (or from Show in Room) afterwards.
    func testVentsKeptCountsEveryVentKeptForThisScan() {
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.hvac = [
            vent(markedDuringScan: true, createdAt: scanEnd.addingTimeInterval(3)),
            vent(markedDuringScan: true, createdAt: scanEnd.addingTimeInterval(4)),
            vent(markedDuringScan: false, createdAt: scanEnd.addingTimeInterval(30)),
            vent(markedDuringScan: true, createdAt: scanEnd.addingTimeInterval(-86_400)),
            handPlaced(createdAt: scanEnd.addingTimeInterval(40)),
        ]
        XCTAssertEqual(ScanCompletionVents.keptCount(annotations: annotations, scanCompletedAt: scanEnd), 3,
                       "tapped during the scan or saved with Vent after it; not one of a scan before, not one placed by hand")
        XCTAssertEqual(ScanCompletionVents.keptCount(annotations: annotations, scanCompletedAt: nil), 4, "no scan time: every kept one")
        XCTAssertEqual(ScanCompletionVents.keptCount(annotations: RoomAnnotations(roomID: roomID), scanCompletedAt: scanEnd), 0)
    }

    /// Review finding 4: while placing waits for the room's check, the vents tapped during the scan
    /// wait unsaved; they are kept as soon as placing opens, so they count now.
    func testVentsTappedDuringTheScanThatWaitToBeSavedCountToo() {
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.hvac = [vent(markedDuringScan: false, createdAt: scanEnd.addingTimeInterval(30))]
        XCTAssertEqual(ScanCompletionVents.keptCount(annotations: annotations, scanCompletedAt: scanEnd, waitingToBeKept: 2), 3)
        XCTAssertEqual(ScanCompletionVents.keptCount(annotations: RoomAnnotations(roomID: roomID), scanCompletedAt: scanEnd, waitingToBeKept: 0), 0)
    }

    /// Review finding 3: a mark of a scan before (never saved, because placing was blocked) is not
    /// carried into a new capture of the room.
    func testAMarkOfAScanBeforeIsDroppedWhenANewCaptureStarts() {
        let start = scanEnd.addingTimeInterval(600)
        let old = HVACScanMark(candidateID: first, markedAt: scanEnd.addingTimeInterval(-60))
        let new = HVACScanMark(candidateID: second, markedAt: start.addingTimeInterval(5))
        XCTAssertEqual(HVACScanMarks.ofCapture([old, new], startedAt: start), [new])
        XCTAssertEqual(HVACScanMarks.ofCapture([HVACScanMark(candidateID: first, markedAt: start)], startedAt: start).count, 1, "a tap at the very start counts")
    }

    func testTheKeptRowShowsOnlyAboveZeroAndSitsAboveTheList() throws {
        XCTAssertEqual(ScanCompletionVents.keptLabel, "Vents Kept")
        let candidates = HVACCandidatesDocument.demo(roomID: roomID).candidates
        let list = HVACCandidateListBuilder.build(
            candidates: candidates, context: RoomSpatialContext(floorY: 0, ceilingY: 3), annotations: RoomAnnotations(roomID: roomID)
        )
        let mark = HVACScanMark(candidateID: candidates[1].id, markedAt: scanEnd)

        let withKept = try XCTUnwrap(ScanCompletionVents.section(list: list, marks: [mark], keptCount: 2))
        XCTAssertEqual(withKept.keptValue, "2")
        XCTAssertEqual(withKept.title, "Possible Vents (2)", "rows still to answer, as before")

        let noneKept = try XCTUnwrap(ScanCompletionVents.section(list: list, marks: [], keptCount: 0))
        XCTAssertNil(noneKept.keptValue, "no row at zero")
        XCTAssertEqual(noneKept.title, "Possible Vents (3)")

        let allAnswered = try XCTUnwrap(ScanCompletionVents.section(list: HVACCandidateList(), marks: [], keptCount: 1),
                                        "every vent kept and nothing left to answer: the kept row alone")
        XCTAssertEqual(allAnswered.keptValue, "1")
        XCTAssertNil(allAnswered.title, "no list title over no rows")
        XCTAssertNil(ScanCompletionVents.section(list: HVACCandidateList(), marks: [], keptCount: 0))
    }

    func testVentsKeptIsAScreenWord() {
        XCTAssertTrue(AppMessage.scanCompleteLines.texts.contains("Vents Kept"))
    }
}
