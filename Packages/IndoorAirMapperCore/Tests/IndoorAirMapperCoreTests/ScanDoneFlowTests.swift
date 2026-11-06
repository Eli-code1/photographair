import XCTest
@testable import IndoorAirMapperCore

/// Task b85. The owner (2026-11-06): once samplers and vents are placed, "Place Samplers and
/// Vents" moves into the rows above Scan Again; a vent confirmed during the scan is taken as it
/// was, with no question; the scan-finished screen shows the other vent candidates instead of a
/// "Looking for vents" spinner, and Place stays its big button.
final class ScanDoneFlowTests: XCTestCase {
    private let roomID = UUID(uuidString: "00000000-0000-4000-8000-0000000000B8") ?? UUID()
    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func layout(offers: Bool = true, lists: Bool = true, samplers: Bool) -> RoomActionsLayout {
        RoomFirstButtonRule.layout(isScanned: true, offersAnnotateInAR: offers, listsCandidates: lists, hasSamplers: samplers)
    }

    private func list(_ candidates: [HVACCandidate], annotations: RoomAnnotations? = nil) -> HVACCandidateList {
        HVACCandidateListBuilder.build(
            candidates: candidates, context: RoomSpatialContext(floorY: 0, ceilingY: 3), annotations: annotations ?? RoomAnnotations(roomID: roomID)
        )
    }

    private func mark(_ candidate: HVACCandidate, _ answer: VentAirAnswer? = nil) -> HVACScanMark {
        HVACScanMark(candidateID: candidate.id, markedAt: t0, answer: answer)
    }

    // MARK: - Ruling 1: the room screen after placing

    func testPlaceIsTheBigButtonUntilASamplerIsPlaced() {
        let before = layout(samplers: false)
        XCTAssertEqual(before.first, .annotateInAR)
        XCTAssertFalse(before.showsPlaceRow)
        XCTAssertEqual(RoomScreenRules.rows(of: before), [.reviewIn3D, .vents, .scanAgain], "today's layout before any sampler")
    }

    func testOnceASamplerIsPlacedReviewIsTheBigButtonAndPlaceIsARowAboveScanAgain() {
        let after = layout(samplers: true)
        XCTAssertEqual(after.first, .reviewIn3D)
        XCTAssertTrue(after.showsAnnotateInAR, "placing is still offered, as a row")
        XCTAssertTrue(after.showsPlaceRow)
        XCTAssertFalse(after.showsReviewRow, "Review in 3D is the big button, not a row too")
        XCTAssertEqual(RoomScreenRules.rows(of: after), [.vents, .placeSamplersAndVents, .scanAgain])
        XCTAssertEqual(RoomScreenRules.rows(of: layout(lists: false, samplers: true)), [.placeSamplersAndVents, .scanAgain])
        XCTAssertEqual(RoomScreenRules.title(of: .placeSamplersAndVents), "Place Samplers and Vents")
        XCTAssertEqual(RoomScreenRules.title(of: .placeSamplersAndVents), RoomFirstButtonRule.title(of: .annotateInAR), "the same words as the big button")
    }

    func testARoomThatCannotBePlacedInHasNoPlaceRow() {
        let cannot = layout(offers: false, samplers: true)
        XCTAssertEqual(cannot.first, .reviewIn3D)
        XCTAssertFalse(cannot.showsPlaceRow)
        XCTAssertEqual(RoomScreenRules.rows(of: cannot), [.vents, .scanAgain])
    }

    func testARoomNotScannedIsUnchanged() {
        let unscanned = RoomFirstButtonRule.layout(isScanned: false, offersAnnotateInAR: true, listsCandidates: true, hasSamplers: true)
        XCTAssertEqual(unscanned.first, .scanRoom)
        XCTAssertFalse(unscanned.showsPlaceRow)
        XCTAssertEqual(RoomScreenRules.rows(of: unscanned), [])
    }

    func testTheRoomHasSamplersOnlyWithAtLeastOneSampler() throws {
        let demo = try DemoClassroom.makeAnnotations(roomID: roomID, now: t0)
        XCTAssertTrue(RoomFirstButtonRule.hasSamplers(demo))
        var ventsOnly = demo
        ventsOnly.samplers = []
        XCTAssertFalse(RoomFirstButtonRule.hasSamplers(ventsOnly), "vents alone do not move the button")
        XCTAssertFalse(RoomFirstButtonRule.hasSamplers(nil))
    }

    // MARK: - Ruling 2: confirmed vents are taken as they were

    func testAVentMarkedDuringTheScanIsKeptAsItWasWithNoQuestion() {
        var candidates = HVACCandidatesDocument.demo(roomID: roomID).candidates
        candidates[2].shape = .fan
        let marks = [mark(candidates[0], .airComesOut), mark(candidates[1]), mark(candidates[2], .airGoesIn), HVACScanMark(candidateID: UUID(), markedAt: t0, answer: .airComesOut)]
        let kept = HVACScanMarks.keptAsTheyWere(list(candidates), marks: marks)
        XCTAssertEqual(kept.map(\.row.id), [candidates[0].id, candidates[1].id, candidates[2].id], "in the order marked; a mark with no row keeps nothing")
        XCTAssertEqual(kept.map(\.type), [.supply, .unknown, .exhaust])
        XCTAssertEqual(kept.map(\.airAnswer), [.airComesOut, nil, .airGoesIn])
    }

    func testAnAnswerOfNotSureIsKeptAsNotSure() {
        let candidates = HVACCandidatesDocument.demo(roomID: roomID).candidates
        let kept = HVACScanMarks.keptAsTheyWere(list(candidates), marks: [mark(candidates[2], .cannotTell), mark(candidates[1], .airGoesIn)])
        XCTAssertEqual(kept.map(\.type), [.unknown, .returnAir])
        XCTAssertEqual(kept.map(\.airAnswer), [.cannotTell, .airGoesIn])
    }

    func testTheGuessIsNeverStoredAsTheAnswer() {
        // A ceiling diffuser is likely to blow air out, but the person did not say so: the type
        // waits, unknown, for the question in Review in 3D.
        var candidates = HVACCandidatesDocument.demo(roomID: roomID).candidates
        candidates[0].shape = .square
        let kept = HVACScanMarks.keptAsTheyWere(list(candidates), marks: [mark(candidates[0])])
        XCTAssertEqual(kept.first?.type, .unknown)
        XCTAssertNil(kept.first?.airAnswer)
    }

    func testNothingIsKeptWithoutMarks() {
        XCTAssertEqual(HVACScanMarks.keptAsTheyWere(list(HVACCandidatesDocument.demo(roomID: roomID).candidates), marks: []), [])
    }

    // MARK: - Ruling 3: the other candidates on the scan-finished screen

    func testTheScanFinishedScreenShowsTheCandidatesNotConfirmedDuringTheScan() throws {
        let candidates = HVACCandidatesDocument.demo(roomID: roomID).candidates
        let whole = list(candidates)
        let section = try XCTUnwrap(ScanCompletionVents.section(list: whole, marks: [mark(candidates[1])]))
        let shown = section.likely + section.others
        XCTAssertEqual(Set(shown.map(\.id)), [candidates[0].id, candidates[2].id], "the marked one is kept, not asked")
        XCTAssertEqual(section.title, "Vents Found (2)", "the words of the room screen's row")
        // The same rows as the Vents Found list without the marked group.
        let rest = HVACScanMarks.group(whole, marks: [mark(candidates[1])]).rest
        XCTAssertEqual(section.likely, rest.likely)
        XCTAssertEqual(section.others, rest.lessLikely)
    }

    func testNothingToAskSaysNothingAtAll() {
        let candidates = HVACCandidatesDocument.demo(roomID: roomID).candidates
        XCTAssertNil(ScanCompletionVents.section(list: list([]), marks: []), "no candidates: no section, no message")
        XCTAssertNil(ScanCompletionVents.section(list: list(candidates), marks: candidates.map { mark($0) }), "every one confirmed during the scan")
    }

    func testNoSpinnerLineIsLeft() {
        XCTAssertEqual(AppMessage.scanCompleteLines.texts, ["Room Scanned", "2 notes", "Place Samplers and Vents", "Later"])
        for message in AppMessage.allCases {
            for text in message.texts {
                XCTAssertFalse(text.lowercased().contains("looking for vents"), message.rawValue)
            }
        }
    }

    // MARK: - Ruling 4: Place stays the big button of that screen

    func testPlaceStaysTheBigButtonAndLaterStaysUnderIt() {
        let screen = ScanCompletionScreen.of(
            choiceError: nil, verdict: .aligned, notChecked: nil, result: nil, positionIsConfirmed: true, canCheckPosition: true, warnings: []
        )
        XCTAssertEqual(screen.actions.map(\.title), ["Place Samplers and Vents", "Later"])
    }
}
