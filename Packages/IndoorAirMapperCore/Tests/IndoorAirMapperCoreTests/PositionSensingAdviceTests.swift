import XCTest
@testable import IndoorAirMapperCore

/// What the user is told when the iPad has trouble knowing where it is in the room.
///
/// From the owner: people will not know what "tracking quality reduced" means. So a message is
/// shown only when the user can do something about it, it says what to do in one short
/// sentence, and it names no cause in technical words.
final class PositionSensingAdviceTests: XCTestCase {
    private let every: [TrackingCondition] = [
        .normal, .initializing, .relocalizing, .excessiveMotion, .insufficientFeatures,
        .limitedForUnknownReason, .notAvailable, .noFrame,
    ]
    private let durations: [TimeInterval] = [0, 1, 1.5, 1.6, 3, 3.1, 10, 600]

    // MARK: - The texts

    func testTheRuledTexts() {
        XCTAssertEqual(PositionSensingAdvice.message(for: .excessiveMotion, lastingSeconds: 2), "Move the iPad more slowly.")
        XCTAssertEqual(
            PositionSensingAdvice.message(for: .insufficientFeatures, lastingSeconds: 2),
            "Point the iPad at something with more detail, like furniture or a doorway."
        )
        for condition in [TrackingCondition.relocalizing, .notAvailable] {
            XCTAssertEqual(
                PositionSensingAdvice.message(for: condition, lastingSeconds: 2),
                "The iPad lost its place in the room. Point it at a part of the room you already scanned.",
                "\(condition)"
            )
        }
        XCTAssertEqual(
            PositionSensingAdvice.message(for: .initializing, lastingSeconds: 4),
            "Getting ready. Move the iPad slowly from side to side."
        )
    }

    func testNothingIsShownWhileEverythingIsFine() {
        for seconds in durations {
            XCTAssertNil(PositionSensingAdvice.message(for: .normal, lastingSeconds: seconds))
            // The camera is off. There is nothing the user could do by moving the iPad.
            XCTAssertNil(PositionSensingAdvice.message(for: .noFrame, lastingSeconds: seconds))
        }
    }

    func testAShortLimitationShowsNothing() {
        for condition in [TrackingCondition.excessiveMotion, .insufficientFeatures, .relocalizing, .notAvailable, .limitedForUnknownReason] {
            XCTAssertNil(PositionSensingAdvice.message(for: condition, lastingSeconds: 0), "\(condition)")
            XCTAssertNil(PositionSensingAdvice.message(for: condition, lastingSeconds: 1.5), "\(condition)")
            XCTAssertNotNil(PositionSensingAdvice.message(for: condition, lastingSeconds: 1.6), "\(condition)")
        }
    }

    func testStartingUpShowsNothingForTheFirstThreeSeconds() {
        XCTAssertNil(PositionSensingAdvice.message(for: .initializing, lastingSeconds: 1.6))
        XCTAssertNil(PositionSensingAdvice.message(for: .initializing, lastingSeconds: 3))
        XCTAssertNotNil(PositionSensingAdvice.message(for: .initializing, lastingSeconds: 3.1))
    }

    func testTheLimits() {
        XCTAssertEqual(PositionSensingAdvice.momentSeconds, 1.5)
        XCTAssertEqual(PositionSensingAdvice.startUpQuietSeconds, 3)
    }

    // MARK: - How long it has lasted

    func testTheWatchShowsNothingUntilTheLimitationHasLasted() {
        var watch = PositionSensingWatch()
        XCTAssertNil(watch.observe(.normal, at: 100))
        XCTAssertNil(watch.observe(.excessiveMotion, at: 101))
        XCTAssertNil(watch.observe(.excessiveMotion, at: 102))
        XCTAssertEqual(watch.observe(.excessiveMotion, at: 102.6), "Move the iPad more slowly.")
    }

    func testALimitationThatGoesAwayByItselfShowsNothingAndStartsAfresh() {
        var watch = PositionSensingWatch()
        XCTAssertNil(watch.observe(.excessiveMotion, at: 100))
        XCTAssertNil(watch.observe(.normal, at: 101))
        XCTAssertNil(watch.observe(.excessiveMotion, at: 101.2))
        // 1.4 s after the second one began, 2.6 s after the first.
        XCTAssertNil(watch.observe(.excessiveMotion, at: 102.6))
        XCTAssertNotNil(watch.observe(.excessiveMotion, at: 102.8))
    }

    func testTheTextFollowsWhatIsWrongNow() {
        var watch = PositionSensingWatch()
        _ = watch.observe(.excessiveMotion, at: 100)
        XCTAssertEqual(watch.observe(.excessiveMotion, at: 102), "Move the iPad more slowly.")
        XCTAssertEqual(
            watch.observe(.insufficientFeatures, at: 102.1),
            "Point the iPad at something with more detail, like furniture or a doorway."
        )
        XCTAssertNil(watch.observe(.normal, at: 102.2))
    }

    func testStartingUpIsCountedByItself() {
        // A session starts, gets ready within two seconds, and the user moves fast at once.
        var watch = PositionSensingWatch()
        XCTAssertNil(watch.observe(.initializing, at: 100))
        XCTAssertNil(watch.observe(.initializing, at: 102))
        XCTAssertNil(watch.observe(.excessiveMotion, at: 102.1))
        XCTAssertNil(watch.observe(.excessiveMotion, at: 103.5))
        XCTAssertNotNil(watch.observe(.excessiveMotion, at: 103.7))
    }

    func testResetStartsAfresh() {
        var watch = PositionSensingWatch()
        _ = watch.observe(.relocalizing, at: 100)
        watch.reset()
        XCTAssertNil(watch.observe(.relocalizing, at: 103))
        XCTAssertEqual(watch.secondsNotNormal(at: 104), 1)
    }

    // MARK: - No technical words on screen

    static let forbiddenWords = ["tracking", "world frame", "coordinate frame", "relocaliz", "features", "feature points"]

    private func assertPlain(_ text: String?, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let text else { return }
        let lowered = text.lowercased()
        for word in Self.forbiddenWords {
            XCTAssertFalse(lowered.contains(word), "\"\(word)\" in \(what): \(text)", file: file, line: line)
        }
    }

    func testNoMessageAboutPositionSensingUsesTechnicalWords() {
        for condition in every {
            for seconds in durations {
                assertPlain(PositionSensingAdvice.message(for: condition, lastingSeconds: seconds), "advice for \(condition)")
            }
        }
        assertPlain(PlacementError.trackingTooPoor.errorDescription, "placement error")
        assertPlain(ScanError.trackingFailed.errorDescription, "scan error")
    }

    func testNoTextOfACaptureUsesTechnicalWords() {
        let problems: [ScanCaptureProblem] = [
            .positionLost, .startingUp, .movingTooFast, .tooLittleDetail, .tooShort(secondsLeft: 5),
            .wallsMissing, .secondWallDirectionMissing, .floorMissing,
        ]
        for problem in problems {
            assertPlain(ScanCaptureAdvice.warning(for: [problem]), "warning for \(problem)")
            assertPlain(ScanCaptureAdvice.finishHint(for: [problem]), "finish hint for \(problem)")
            assertPlain(ScanCaptureAdvice.finishHint(for: [.tooShort(secondsLeft: 3), problem]), "finish hint for \(problem)")
        }
    }

    func testNoTextAboutTheFrameUsesTechnicalWords() {
        for state in WorldFrameState.allCases {
            for hasGivenUp in [true, false] {
                assertPlain(WorldFrameTexts.message(for: state, hasGivenUp: hasGivenUp), "frame text for \(state)")
            }
        }
        assertPlain(WorldFrameTexts.verifyingMessage, "verifying")
        assertPlain(WorldFrameTexts.unverifiedMessage, "unverified")
        assertPlain(WorldFrameTexts.lostMessage, "lost")
        assertPlain(WorldFrameTexts.givenUpMessage, "given up")
    }

    func testNoTextOfTheScanFlowUsesTechnicalWords() {
        let reasons: [ScanAlignmentReason?] = [
            nil, .wallsDoNotMatch, .floorHeightDoesNotMatch, .tooFewWallSamples, .tooFewWallDirections,
            .tooFewFloorSamples, .noFloorInModel, .noDepthData,
        ]
        for verdict in [ScanAlignmentVerdict.aligned, .suspect, .insufficientData] {
            for reason in reasons {
                let result = ScanAlignmentResult(
                    sampleCount: 20, agreeingCount: 3, ignoredSampleCount: 0, medianDistanceMeters: 0.2,
                    verdict: verdict, floorSampleCount: 6, floorOffsetMeters: 0.46, reason: reason
                )
                assertPlain(ScanRules.alignmentMessage(for: result), "alignment \(verdict) \(String(describing: reason))")
            }
        }
        for reason in [ScanAlignmentNotCheckedReason?.none, .frameNotHeld, .simulatedCapture] {
            assertPlain(ScanRules.alignmentUncheckedMessage(reason: reason), "unchecked \(String(describing: reason))")
        }
        let texts = [
            ScanRules.alignmentSuspectMessage, ScanRules.alignmentMissingMessage, ScanRules.choiceNotSavedMessage,
            ScanRules.placingOpensAfterScanMessage, ScanRules.replacesScanNote, ScanRules.modelFileMissingNote,
            ScanRules.completionMessageWhilePositionIsNotConfirmed, ScanRules.scanAgainReplacesNote,
            ScanRules.rescanBlockedMessage,
            SessionLifetimeRules.sessionActiveNote, SessionLifetimeRules.sessionEndedNote, SessionLifetimeRules.placeNowNote,
            SessionLifetimeRules.endSessionButtonTitle, SessionLifetimeRules.doneButtonTitle, SessionLifetimeRules.tryAgainButtonTitle,
        ]
        for text in texts {
            assertPlain(text, "scan flow text")
        }
        for action in [ScanCompletionAction.checkPosition, .continueToAnnotation, .continueAnyway, .continueUnchecked, .scanAgain, .done] {
            assertPlain(action.title, "button")
        }
    }

    func testThePlacementErrorSaysWhatToDo() {
        XCTAssertEqual(
            PlacementError.trackingTooPoor.errorDescription,
            "The iPad lost its place in the room.\n\nPoint it at a part of the room you already scanned."
        )
    }
}

extension PositionSensingAdviceTests {
    /// A message is shown only when the condition blocks what the user is doing.
    func testMarkingAVentOnAPlainCeilingShowsNoBanner() {
        // The ceiling shows little detail. Placing is allowed in that state, and the user
        // cannot point the iPad elsewhere while aiming at the vent.
        XCTAssertTrue(PositionSensingAdvice.allowsPlacing(.insufficientFeatures))
        let blocks = PositionSensingAdvice.blocksTheUser(.insufficientFeatures, isScanning: false)
        XCTAssertFalse(blocks)
        for seconds in [2.0, 10, 60] {
            XCTAssertNil(PositionSensingAdvice.message(for: .insufficientFeatures, lastingSeconds: seconds, blocksTheUser: blocks))
        }
        var watch = PositionSensingWatch()
        XCTAssertNil(watch.observe(.insufficientFeatures, at: 100, blocksTheUser: blocks))
        XCTAssertNil(watch.observe(.insufficientFeatures, at: 110, blocksTheUser: blocks))
    }

    func testDuringAScanTooLittleDetailIsSaid() {
        // Looking elsewhere is what the user should do then.
        let blocks = PositionSensingAdvice.blocksTheUser(.insufficientFeatures, isScanning: true)
        XCTAssertTrue(blocks)
        XCTAssertEqual(
            PositionSensingAdvice.message(for: .insufficientFeatures, lastingSeconds: 2, blocksTheUser: blocks),
            PositionSensingAdvice.moreDetail
        )
    }

    func testWhatRefusesPlacingIsSaidWhilePlacing() {
        for condition in [TrackingCondition.excessiveMotion, .relocalizing, .notAvailable, .initializing, .limitedForUnknownReason] {
            XCTAssertFalse(PositionSensingAdvice.allowsPlacing(condition), "\(condition)")
            XCTAssertTrue(PositionSensingAdvice.blocksTheUser(condition, isScanning: false), "\(condition)")
            XCTAssertNotNil(PositionSensingAdvice.message(for: condition, lastingSeconds: 5, blocksTheUser: true), "\(condition)")
        }
    }

    func testWhatBlocksNothingIsNeverSaid() {
        for condition in every {
            XCTAssertNil(PositionSensingAdvice.message(for: condition, lastingSeconds: 60, blocksTheUser: false), "\(condition)")
        }
    }

    func testPlacingIsAllowedExactlyWhereThePolicyAllowsIt() {
        for condition in every {
            XCTAssertEqual(
                PositionSensingAdvice.allowsPlacing(condition),
                PlacementPolicy.isAllowed(tracking: condition, frameState: .held, isSessionRunning: true, isBlocked: false),
                "\(condition)"
            )
        }
    }
}
