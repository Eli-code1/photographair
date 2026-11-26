import IndoorAirMapperCore
import XCTest

/// Audit PRES-12: "every user text is an AppMessage with a kind" was not true of the package. These are the texts
/// the audit found outside the table (and the rest of their files), so the word tests read them and each has a kind.
final class AppMessageCoverageTests: XCTestCase {
    private let tableTexts = Set(AppMessage.allCases.flatMap(\.texts))

    private func assertInTheTable(_ texts: [String?], file: StaticString = #filePath, line: UInt = #line) {
        for text in texts {
            guard let text else { XCTFail("a text the test expected is missing", file: file, line: line); continue }
            XCTAssertTrue(tableTexts.contains(text), "not in AppMessage: \(text)", file: file, line: line)
        }
    }

    /// Task 102 (Eli, build 97: the count of walls, doors and windows "is kind of irrelevant because you have the 3D
    /// rendering"): the scan-finished screen no longer says what the scan found.
    func testNoScreenCountsWhatTheScanFound() {
        let counts = AppMessage.allCases.flatMap(\.texts).filter { $0.hasPrefix("The scan found") }
        XCTAssertEqual(counts, [], "the scan-finished screen has no line of walls, doors and windows")
    }

    func testEveryRefusalOfAPositionIsInTheTable() {
        assertInTheTable(PendingPositionRefusal.allCases.map(PendingPositionRule.message(for:)))
        XCTAssertEqual(AppMessage.annotateRefused.texts.suffix(PendingPositionRefusal.allCases.count),
                       PendingPositionRefusal.allCases.map(PendingPositionRule.message(for:)))
    }

    func testEveryFinishHintAndQuestionOfTheScanIsInTheTable() {
        let afterTheLock = ScanCaptureAdvice.longestFinishLockSeconds + 1
        assertInTheTable([
            ScanCaptureAdvice.finishHint(for: [.startingUp]),
            ScanCaptureAdvice.finishHint(for: [.positionLost], troubleSeconds: afterTheLock),
            ScanCaptureAdvice.finishHint(for: [.secondWallDirectionMissing]),
            ScanCaptureAdvice.finishHint(for: [.tooShort(secondsLeft: 8), .floorMissing]),
            ScanCaptureAdvice.finishQuestion(for: [.secondWallDirectionMissing, .floorMissing])?.message,
        ])
        let question = ScanCaptureAdvice.finishQuestion(for: [.floorMissing])
        assertInTheTable([question?.keepScanningTitle, question?.finishAnywayTitle])
    }

    func testTheFormsSayWhatToEnterThroughTheTable() {
        assertInTheTable([
            MeasurementSession.pointsTooCloseMessage,
            SamplerFormValidator.message(for: .samplerIDRequired),
            SamplerFormValidator.message(for: .duplicateSamplerID("AE-104")),
            RoomMetadataForm.message(for: .nameRequired),
            RoomMetadataForm.message(for: .occupancyNotAWholeNumber),
            ReviewPositionForm.issueMessage,
            ReviewPositionForm.farFromTheRoomMessage,
        ])
        for message in [AppMessage.roomFormIssues, .annotateFormIssues, .reviewPositionIssues] {
            XCTAssertEqual(message.kind, .mustAct, "\(message.rawValue): shown in red, nothing is saved until it is answered")
        }
    }

    func testTheWordsOfTheScreensAreInTheTable() {
        var steps = MeasurementSession()
        let first = steps.nextPointTitle
        _ = steps.setPoint(.zero)
        assertInTheTable([first, steps.nextPointTitle, MeasurementText.distance(0.612)])
        assertInTheTable([RoomMetadataForm.hvacQuestion, RoomMetadataForm.doorQuestion, RoomMetadataForm.windowQuestion])
        assertInTheTable([RoomResemblance.question(originalName: "Porch"), RoomResemblance.sameRoomTitle,
                          RoomResemblance.anotherRoomTitle, RoomResemblance.nameNotUsableMessage])
        assertInTheTable([HVACSeenCandidateText.question, HVACSeenCandidateText.use, HVACSeenCandidateText.decline, HVACSeenCandidateText.used])
        assertInTheTable(VentDirectionChoice.allCases.map(\.title))
        assertInTheTable(PlacementSurface.allCases.map(\.title))
        assertInTheTable([RoomModelPlacementText.adjustHint, RoomModelPlacementText.ceilingHint, RoomModelPlacementText.orbitHint]
            + [RoomModelPlacementGoal.sampler, .referencePoint, .moveSampler, .moveHVAC, .hvac(.unknown)].map(RoomModelPlacementText.instruction(for:)))
        assertInTheTable([ReviewAirflowText.heading, ReviewAirflowText.notEstimatedLegend, ReviewAirflowText.noLineLegend,
                          ReviewAirflowText.temperatureLegend, ReviewAirflowText.detailLabel]
            + AirflowDetail.allCases.map(ReviewAirflowText.detailTitle))
        assertInTheTable([
            AnnotateSaveFeedback.text(for: .sampler(samplerID: "A-01", samplerType: "Apollo")),
            AnnotateSaveFeedback.text(for: .hvac(.supply)),
            AnnotateSaveFeedback.text(for: .measurement(meters: 0.612)),
            AnnotateSaveFeedback.text(for: .referencePoint(label: "Door")),
            AnnotateSaveFeedback.text(for: .photo),
            AnnotateSaveFeedback.text(for: .changes(name: "supply vent")),
            AnnotateSaveFeedback.text(for: .deletion(name: "supply vent")),
        ])
    }

    /// The two notes the room screen stopped showing in task 73 left the table with their texts.
    func testMessagesTheAppNoLongerShowsAreGone() {
        XCTAssertNil(AppMessage(rawValue: "roomSessionActive"))
        XCTAssertNil(AppMessage(rawValue: "roomComeBack"))
    }
}
