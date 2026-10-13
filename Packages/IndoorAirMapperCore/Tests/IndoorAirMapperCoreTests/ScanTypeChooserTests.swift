import XCTest
@testable import IndoorAirMapperCore

/// Design batch A, point 4 (review D, change 22). A tap on an outline during the scan marks it
/// and shows a small chooser near it with the same three tiles and a close X. A tap on a tile
/// stores the answer with the mark; the list after the scan shows it set, one tap to change.
final class ScanTypeChooserTests: XCTestCase {
    private let id = UUID()
    private let other = UUID()
    private let now = Date(timeIntervalSince1970: 1_000)

    // MARK: The mark with and without an answer

    func testAMarkWithoutAnAnswerReadsAsBefore() throws {
        let old = #"{"schemaVersion":1,"roomID":"\#(UUID().uuidString)","marks":[{"candidateID":"\#(id.uuidString)","markedAt":"2026-10-12T10:00:00Z"}]}"#
        let document = try HVACScanMarksDocument.decode(from: Data(old.utf8))
        XCTAssertEqual(document.marks.first?.candidateID, id)
        XCTAssertNil(document.marks.first?.answer, "a mark of task 66 has no answer")
    }

    func testTheAnswerIsStoredWithTheMarkAndReadBack() throws {
        let marks = HVACScanMarks.answering([HVACScanMark(candidateID: id, markedAt: now)], id, .airComesOut, at: now)
        XCTAssertEqual(marks, [HVACScanMark(candidateID: id, markedAt: now, answer: .airComesOut)])
        let room = UUID()
        let data = try JSONCoding.encoder().encode(HVACScanMarksDocument(roomID: room, marks: marks))
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"answer\""))
        XCTAssertEqual(try HVACScanMarksDocument.decode(from: data).marks(of: room), marks)
        XCTAssertEqual(HVACScanMarksDocument.currentSchemaVersion, 1, "an older app reads the file and leaves the answer out")
    }

    func testAnsweringAgainChangesTheAnswerAndAnsweringAnUnmarkedOneMarksIt() {
        var marks = HVACScanMarks.answering([HVACScanMark(candidateID: id, markedAt: now)], id, .airComesOut, at: now)
        marks = HVACScanMarks.answering(marks, id, .airGoesIn, at: now.addingTimeInterval(5))
        XCTAssertEqual(marks, [HVACScanMark(candidateID: id, markedAt: now, answer: .airGoesIn)], "kept in its place, time of the mark kept")
        marks = HVACScanMarks.answering(marks, other, .cannotTell, at: now)
        XCTAssertEqual(marks.map(\.candidateID), [id, other])
        XCTAssertEqual(marks.last?.answer, .cannotTell)
    }

    func testUnmarkingTakesTheAnswerAway() {
        let marks = HVACScanMarks.answering([HVACScanMark(candidateID: id, markedAt: now)], id, .airComesOut, at: now)
        XCTAssertEqual(HVACScanMarks.toggled(marks, id, at: now), [])
        XCTAssertEqual(HVACScanMarks.toggled([], id, at: now), [HVACScanMark(candidateID: id, markedAt: now)], "a new mark has no answer")
    }

    // MARK: The chooser

    func testATapThatMarksOpensTheChooserAndOneThatUnmarksClosesIt() {
        XCTAssertEqual(ScanTypeChooserRule.afterTap(on: id, isMarkedNow: true, open: nil), id)
        XCTAssertEqual(ScanTypeChooserRule.afterTap(on: other, isMarkedNow: true, open: id), other, "one chooser at a time")
        XCTAssertNil(ScanTypeChooserRule.afterTap(on: id, isMarkedNow: false, open: id))
        XCTAssertEqual(ScanTypeChooserRule.afterTap(on: other, isMarkedNow: false, open: id), id, "unmarking another leaves it open")
    }

    func testTheChooserGoesWhenItsOutlineGoes() {
        XCTAssertEqual(ScanTypeChooserRule.stillOpen(id, shown: [id, other]), id)
        XCTAssertNil(ScanTypeChooserRule.stillOpen(id, shown: [other]))
        XCTAssertNil(ScanTypeChooserRule.stillOpen(nil, shown: [id]))
    }

    func testTheChooserHasTheSameThreeTilesAndAClose() {
        XCTAssertEqual(ScanTypeChooserRule.tiles, VentAirAnswer.asked)
        XCTAssertEqual(ScanTypeChooserRule.closeLabel, "Close")
        XCTAssertGreaterThanOrEqual(ScanTypeChooserRule.tileSide, 44)
    }

    func testTheChooserSitsUnderTheOutlineOrAboveItInsideTheView() {
        let size = SIMD2<Float>(ScanTypeChooserRule.width, ScanTypeChooserRule.height)
        let safe = VentHighlightBadgeLayout.ScreenRect(minimum: SIMD2(0, 20), maximum: SIMD2(1000, 1300))
        // Room under the outline: centered under it, a gap away.
        let under = ScanTypeChooserRule.center(outlineMinimum: SIMD2(400, 300), outlineMaximum: SIMD2(600, 450), in: safe)
        XCTAssertEqual(under.x, 500, accuracy: 0.01)
        XCTAssertEqual(under.y, 450 + ScanTypeChooserRule.gap + size.y / 2, accuracy: 0.01)
        // No room under it: above it.
        let above = ScanTypeChooserRule.center(outlineMinimum: SIMD2(400, 1150), outlineMaximum: SIMD2(600, 1280), in: safe)
        XCTAssertEqual(above.y, 1150 - ScanTypeChooserRule.gap - size.y / 2, accuracy: 0.01)
        // At the edge: moved in, the whole chooser inside the view.
        let edge = ScanTypeChooserRule.center(outlineMinimum: SIMD2(-50, 300), outlineMaximum: SIMD2(40, 400), in: safe)
        XCTAssertEqual(edge.x, size.x / 2, accuracy: 0.01)
        // An outline as tall as the view: inside the view all the same.
        let tall = ScanTypeChooserRule.center(outlineMinimum: SIMD2(400, 0), outlineMaximum: SIMD2(600, 1300), in: safe)
        XCTAssertGreaterThanOrEqual(tall.y - size.y / 2, 20)
        XCTAssertLessThanOrEqual(tall.y + size.y / 2, 1300)
    }

    // MARK: The group after the scan

    private func row(_ candidateID: UUID) -> HVACCandidateRow {
        let candidate = HVACCandidate(
            id: candidateID, center: CodableVector3(SIMD3(0, 2.98, 0)), normal: CodableVector3(SIMD3(0, -1, 0)), widthMeters: 0.6, heightMeters: 0.6,
            observationCount: 6, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.8,
            firstSeen: 0, lastSeen: 3, status: .stable
        )
        return HVACCandidateRow(candidate: candidate, score: HVACCandidateScorer().score(candidate, context: RoomSpatialContext(floorY: 0, ceilingY: 3)),
                                contextText: "Ceiling", placeAndSizeText: "Ceiling, 0.6 by 0.6 m", confidenceText: "Likely")
    }

    func testTheRowOfAnAnsweredMarkShowsTheAnswerSet() {
        let marks = [HVACScanMark(candidateID: id, markedAt: now, answer: .airGoesIn), HVACScanMark(candidateID: other, markedAt: now)]
        XCTAssertEqual(HVACScanMarks.rowState(of: row(id), marks: marks, likely: .airComesOut), .answered(.airGoesIn))
        XCTAssertEqual(HVACScanMarks.rowState(of: row(other), marks: marks, likely: .airComesOut), .asks(preselected: .airComesOut))
        XCTAssertEqual(HVACScanMarks.rowState(of: row(other), marks: marks, likely: nil), .asks(preselected: nil))
        XCTAssertEqual(HVACMarkedRowState.answered(.airGoesIn).shownChoice, VentAirChoice(answer: .airGoesIn))
        XCTAssertEqual(HVACMarkedRowState.asks(preselected: nil).shownChoice, VentAirChoice())
        XCTAssertEqual(HVACMarkedRowState.asks(preselected: .airComesOut).shownChoice.answer, .airComesOut)
        XCTAssertTrue(HVACMarkedRowState.asks(preselected: .airComesOut).shownChoice.isPreselected)
        // An older "system is off" shows as Not sure.
        XCTAssertEqual(HVACScanMarks.rowState(of: row(id), marks: [HVACScanMark(candidateID: id, markedAt: now, answer: .systemOff)], likely: nil), .answered(.cannotTell))
    }

    func testTheAnswerOfTheMarkIsTheAnswerOfTheGroup() {
        let marks = [HVACScanMark(candidateID: id, markedAt: now, answer: .airComesOut)]
        XCTAssertEqual(HVACScanMarks.answer(of: id, in: marks), .airComesOut)
        XCTAssertNil(HVACScanMarks.answer(of: other, in: marks))
    }
}
