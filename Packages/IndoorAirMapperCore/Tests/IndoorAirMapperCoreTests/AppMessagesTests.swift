import XCTest
@testable import IndoorAirMapperCore

/// Task 39, point 7: one rule for every message of the app.
///
/// The owner: "Similar warnings too please also tamp em down. we dont wanna scare if we dont
/// need to rescan". A message looks like a warning only when the user has to do something
/// now. Everything else is a plain line.
final class AppMessagesTests: XCTestCase {
    /// The table. A new message without a line here fails the first test.
    private let table: [AppMessage: MessageKind] = [
        // The capture screen
        .capturePlaceLost: .mustAct,
        .captureGettingReady: .information,
        .captureMoveSlowly: .information,
        .captureMoreDetail: .information,
        .captureHardlySeen: .information,
        .captureFinishHint: .information,
        .captureFinishQuestion: .shouldKnow,
        // Task 47: the reminder to look up at the ceiling once, while vents are searched.
        .captureLookUp: .information,
        // The scan completion screen and the scan flow
        .scanChoiceNotSaved: .mustAct,
        .scanResultMissing: .mustAct,
        .scanSeriousFinding: .shouldKnow,
        .scanNotChecked: .shouldKnow,
        .scanSmallFinding: .information,
        .scanPositionNotConfirmed: .mustAct,
        .scanCheckingPosition: .information,
        .scanPlacingIsOver: .mustAct,
        .scanNothingFound: .mustAct,
        .scanModelFileNotCreated: .information,
        .scanOtherRoomQuestion: .shouldKnow,
        .scanAgainReplaces: .shouldKnow,
        .scanReplacesTheScanBefore: .shouldKnow,
        .scanOfARoomWithAnnotations: .shouldKnow,
        .scanFailed: .mustAct,
        .scanEarlierScanKept: .information,
        // The room screen
        .roomSessionEnded: .information,
        .roomOlderCheck: .shouldKnow,
        .roomFailsTodaysCheck: .shouldKnow,
        .roomModelFileMissing: .shouldKnow,
        .roomTwoSamplersOneID: .information,
        // The annotation screen
        .annotateFindingThePlace: .information,
        .annotatePositionNotConfirmed: .mustAct,
        .annotatePositionLost: .mustAct,
        .annotatePlacingIsOver: .mustAct,
        // Build 75: the room's saved map may be off, and a scan fixes it.
        .annotateSavedMapMayBeOff: .mustAct,
        .annotatePlacingOpensAfterTheScan: .information,
        .annotateRefused: .mustAct,
        .annotateUncertainPosition: .shouldKnow,
        // Task 37: the one-tap size. Finding no edges is information, the sizes are set by hand.
        .annotateLookingForTheEdges: .information,
        .annotateEdgesNotFound: .information,
        .annotateOutlineHints: .information,
        // Task 147: which sampler, then its own aim hint.
        .annotateWhichSampler: .information,
        // The 3D review
        .reviewAirflowNotShown: .information,
        .reviewNoVents: .information,
        .reviewVentNote: .information,
        .reviewOutsideTheRoomModel: .information,
        .reviewSamplerAboveItsSurface: .information,
        .reviewCannotBeRaised: .information,
        // Task 50: the rest of the room is called mixed. Plain information.
        .reviewRoomAirMixed: .information,
        // Task 45: a tap that does not land is a plain line; the user taps again.
        .reviewOutsideTheWalls: .information,
        .reviewChairsDrawnFaint: .information,
        .reviewAirNotEstimated: .shouldKnow,
        // The vent candidates
        .ventsRoomModelMayNotLineUp: .shouldKnow,
        .ventMayNotBeAVent: .shouldKnow,
        .ventRejectedBefore: .information,
        .ventsMarkedWaiting: .shouldKnow,
        .ventsCouldNotBeLoadedOrSaved: .mustAct,
        .ventsDetectionStopped: .information,
        .ventAnswerNotKept: .information,
        // Task 61: the suggestion says plainly that it cannot tell the type.
        .ventSuggestionCannotTell: .information,
        // Review of task 96, L1: the list of possible vents couldn't be read (audit PIPE-6).
        .ventsListUnreadable: .shouldKnow,
        // The export
        .exportFailed: .mustAct,
        .exportCheckFailed: .mustAct,
        .exportRoomsLeftOut: .information,
        .exportNoCheckOfTheScan: .information,
        .exportUserWentOn: .information,
        .exportFailsTodaysCheck: .information,
        .exportCheckedByAnOlderRule: .information,
        .exportNotesOfTheScan: .information,
        // Settings and the system status
        .statusCritical: .mustAct,
        .statusLowStorage: .shouldKnow,
        .statusCameraNotAskedYet: .information,
        // Task 52: the duties of Apple's model license, one tap away in Settings.
        .settingsAcknowledgements: .information,
        // The first screen
        .deviceCannotScan: .information,
        .deviceNeedsLiDAR: .information,
        .deviceNeedsLiDARDemo: .information,
        .deviceNeedsLiDARDemoNotOpened: .shouldKnow,
        // Task 53: coming back to a room later.
        .captureFindAgainLater: .information,
        .annotateFindingTheRoom: .information,
        .annotateRoomNotFoundYet: .shouldKnow,
        .annotateRoomNotFound: .shouldKnow,
        // Task 58: what VoiceOver says of an outline during the scan. Nothing is written on screen.
        .captureVentOutline: .information,
        // Task 58: the folded group of the list after the scan.
        .ventsDismissedDuringScan: .information,
        // Task 59: how many scan pictures the room keeps for the owner's dataset.
        .roomDatasetPictures: .information,
        // Task 62: how many pictures of answered candidates the room keeps.
        .roomAnsweredPictures: .information,
        // Task 69: the release notes page and the line about a new build.
        .releaseNotesWhatsNew: .information,
        .firstRunPractice: .information,
        // Task 66: the type as one picture question, and the group of what was tapped during the scan.
        .ventAirQuestion: .information,
        .ventsMarkedDuringScan: .information,
        // Task 66: the reasons of a candidate, for the researchers in Settings, Diagnostics only.
        .settingsCandidateReasons: .information,
        .settingsSharePictures: .information,
        .settingsVentsMovedIn: .information,
        // Design A: the words of the screens that were written in the views (one vocabulary).
        .projectsWords: .information,
        .roomWords: .information,
        .annotationWords: .information,
        .reviewWords: .information,
        .ventListWords: .information,
        .settingsWords: .information,
        // Design B: the scan complete screen in three lines.
        .scanCompleteLines: .information,
        // Design B: the room screen's labels and History row.
        .roomScreenLines: .information,
        // Design B: the guidance before a scan.
        .scanGuidance: .information,
        // The note to keep people and what has someone's information out of the pictures.
        .scanPrivacyNote: .shouldKnow,
        // Design E.
        .exportChoices: .information,
        .alertTitles: .shouldKnow,
        // Task 81.
        .settingsSync: .information,
        .roomPictureCheck: .information,
        // The first-launch ask and its row in Settings.
        .consentScreen: .shouldKnow,
        // Build 75: the sensor is still reading in another room.
        .roomCO2ReadingElsewhere: .shouldKnow,
        .settingsConsent: .information,
        // Task 82.
        .roomCO2Sensor: .information,
        .roomCO2SensorBluetooth: .shouldKnow,
        // Task 89.
        .roomCO2Page: .information,
        .roomCO2Interval: .shouldKnow,
        // Build 75.
        .roomCO2CouldNotPlace: .shouldKnow,
        .roomCO2LogReminder: .mustAct,
        .roomCO2BarelyMoved: .shouldKnow,
        // 2026-11-06: the word before Stop on a reading too short for the fresh air.
        .roomCO2StopEarly: .shouldKnow,
        // Build 78.
        .scanMapNeedsALook: .shouldKnow,
        .annotateNothingToMeasureInAim: .shouldKnow,
        // Build 79: the projects screen's storage line, calm.
        .projectsStorageNotOpened: .shouldKnow,
        // Audit STORE-7: a list left out a project or room it couldn't read.
        .listsLeaveOutUnreadable: .shouldKnow,
        // Audit CO2UI-17.
        .roomChangesNotSaved: .shouldKnow,
        // Audit PRES-12: texts that had no case.
        .reviewTapMissed: .shouldKnow,
        .reviewPlacingHints: .information,
        .reviewSeenCandidate: .information,
        // Task b85a: a room recorded while sending was off stays on the iPad.
        .roomNotSentQuestion: .shouldKnow,
        .roomAnswerNotSaved: .shouldKnow,
        // Task b85j: the free-background answer, its note, and where the sensor sits.
        .roomCO2AirExchange: .information,
        .roomCO2AirExchangeNote: .shouldKnow,
        .roomCO2SensorPlacement: .shouldKnow,
        // Task b92: the line under an answer from CO2 rising after people came in. Task b97: the rough answer's
        // footer, worth knowing before it's used; the firm answer's footer, a plain fact.
        .roomCO2RiseAnswer: .shouldKnow,
        .roomCO2FirmAnswer: .information,
        .roomCO2MorePeople: .shouldKnow,
        // Task b89: the line under the aim marker while the CO2 sensor is placed: a good spot is information, a
        // nudge to move is worth knowing (fix round 1).
        .annotateSensorSpotGood: .information,
        .annotateSensorSpotMove: .shouldKnow,
        // Task 104: the CO2 sensor's guide says where to go and what to do there, all information.
        .co2GuideGoToSpot: .information,
        .co2GuideSetOnGreen: .information,
        .co2GuideNoTopHere: .information,
        .co2GuideDirection: .information,
        // Review S4 of task 104: while the spots are worked out, and in a room with none.
        .co2GuideFindingSpot: .information,
        // Task 122: no best spot found, worth knowing.
        .co2GuideNoSpot: .shouldKnow,
        // Review 2 of task 104: Place Here found no top under the see-through sensor; nothing was stored.
        .co2GuideAimAtTheTop: .shouldKnow,
        // Task 116: the line under the big arrow that says which way to turn.
        .co2GuideTurnCue: .information,
        // Task 119: "Placed", the panel's line after Place Here.
        .co2GuidePlaced: .information,
        // Task b98: the iPad ID row in Settings, under Sync, with its Copy button and footer.
        .settingsDeviceID: .information,
        // Task b107: the callout beside the first box of the scan, once on this iPad.
        .captureVentBoxHint: .information,
        // Task b109: the room screen's Location row, a plain fact.
        .roomLocation: .information,
        .roomLocationOff: .information,
        // Task b114: pictures wait for a check, on the scan-finished screen and the project screen.
        .scanPicturesWait: .shouldKnow,
        .projectPicturesWait: .shouldKnow,
        // Task 111: the Room Scanned screen's button that places the CO2 sensor in the scan's own session.
        .scanPlaceCO2SensorNow: .information,
        // Task 89: the line while the camera starts.
        .captureCameraStarting: .information,
        // Task 91: before a new scan, the vents tapped in the scan it replaces are renewed; after it, that they were.
        .scanVentsRenewed: .shouldKnow,
        .scanVentsWereRenewed: .information,
        // Task 88: beside the places that open Review Pictures while its pictures are checked, and when some couldn't be.
        .picturesBeingChecked: .information,
        .picturesNotChecked: .shouldKnow,
        // Task 99 (audit PRES-12): what the forms say in red until a field is answered.
        .roomFormIssues: .mustAct,
        .annotateFormIssues: .mustAct,
        .reviewPositionIssues: .mustAct,
        // Review 2 of task 101 (minor 4): the advisor's lines under Suggested Spots and the notes of a spot, plain facts.
        .reviewPlacementSummary: .information,
        .reviewPlacementSpotNotes: .information,
        // Task 110: the offer to line the room up by two corners and what to tap, plain lines; a refusal or a check
        // that didn't confirm the room says what to do again.
        .annotateCornerOffer: .information,
        .annotateTapTheCorners: .information,
        .annotateCornersAgain: .shouldKnow,
        .annotateCornersNotPossible: .shouldKnow,
        .annotateCornersCheckFailed: .shouldKnow,
        // Task 118: once per check, a calm ask to look at the wall on the other side.
        .annotateLookAtTheOtherWall: .information,
        // Task 120: the suggestion in a dim room and the CO2 panel's lines while the green isn't drawn are plain lines;
        // the iPad looking for its place is what the person would want to know.
        .annotateTurnOnLights: .information,
        .annotateFindItsPlaceAgain: .mustAct,
        .co2PlacingHoldOverTheSpot: .information,
        // Task 131: the test walk of a dev copy, a step to take and two questions; its switch and facts in Diagnostics.
        .annotateTestWalk: .information,
        .settingsTestWalk: .information,
        // Task 141: the camera's label and actions for VoiceOver and Switch Control.
        .cameraAccessibility: .information,
    ]

    func testEveryMessageHasItsKind() {
        XCTAssertEqual(Set(table.keys), Set(AppMessage.allCases), "a new message needs a line in the table")
        for message in AppMessage.allCases {
            XCTAssertEqual(message.kind, table[message], message.rawValue)
        }
    }

    func testEveryMessageHasItsTextAndItsPlace() {
        for message in AppMessage.allCases {
            XCTAssertFalse(message.texts.isEmpty, message.rawValue)
            for text in message.texts {
                XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, message.rawValue)
            }
        }
        XCTAssertEqual(Set(AppMessage.allCases.map(\.place)), Set(AppMessagePlace.allCases), "every place has a message")
    }

    func testOnlyWhatTheUserMustActOnLooksLikeAWarning() {
        XCTAssertEqual(MessageKind.mustAct.look, .warning)
        XCTAssertEqual(MessageKind.shouldKnow.look, .calmLine)
        XCTAssertEqual(MessageKind.information.look, .plainDetail)
        XCTAssertEqual(MessageKind.allCases.filter { $0.look == .warning }, [.mustAct])
    }

    func testInformationNeverNamesScanningAgainOrAWarning() {
        for message in AppMessage.allCases where message.kind == .information {
            for text in message.texts {
                for word in ["rescan", "scan again", "warning", "error", "problem", "suspect", "!"] {
                    XCTAssertFalse(text.lowercased().contains(word), "\(message.rawValue): \"\(word)\" in: \(text)")
                }
            }
        }
    }

    func testNoMessageUsesAWordThatOnlyTheAppUnderstands() {
        for message in AppMessage.allCases {
            for text in message.texts {
                for word in ["tracking", "coordinate", "relocaliz", "feature", "\u{2014}", "\u{2013}"] {
                    XCTAssertFalse(text.lowercased().contains(word), "\(message.rawValue): \"\(word)\" in: \(text)")
                }
                // Task 99 (audit PRES-13): "frame" in any form, as CLAUDE.md says ("frames" slipped past a check for "frame ").
                XCTAssertNil(text.range(of: #"\bframe"#, options: [.regularExpression, .caseInsensitive]), "\(message.rawValue): \(text)")
            }
        }
    }

    func testTheTextsAreTheOnesTheAppShows() {
        // The table is not a copy: it reads the texts where the screens read them.
        XCTAssertEqual(AppMessage.scanSeriousFinding.texts.first, ScanRules.alignmentSuspectMessage)
        XCTAssertEqual(AppMessage.scanSmallFinding.texts, ScanFinding.allCases.compactMap(ScanRules.note(for:)) + [ScanRules.clutteredWallsNote(count: 2)])
        XCTAssertEqual(AppMessage.roomSessionEnded.texts, [SessionLifetimeRules.sessionEndedNote])
        XCTAssertEqual(AppMessage.ventsRoomModelMayNotLineUp.texts, [HVACCandidateText.alignmentWarning])
        XCTAssertEqual(AppMessage.reviewVentNote.texts.count, AirflowVentNoteKind.allCases.count)
        XCTAssertEqual(AppMessage.exportUserWentOn.texts.first, ExportCheckNames.alignmentOverridden)
        XCTAssertEqual(AppMessage.settingsCandidateReasons.texts, [HVACCandidateReasonsText.title, HVACCandidateReasonsText.none] + HVACCandidateWhy.allReasons)
        XCTAssertEqual(AppMessage.settingsCandidateReasons.place, .settings)
        XCTAssertEqual(AppMessage.captureVentOutline.texts, ["One of the Possible Vents", "Marked as a vent", "Not a vent"])
        XCTAssertEqual(AppMessage.captureVentOutline.place, .captureScreen)
    }

    // MARK: - The capture screen

    func testOnlyALostPlaceIsUrgentDuringACapture() {
        XCTAssertEqual(ScanCaptureAdvice.notice(for: [.positionLost, .floorMissing])?.kind, .mustAct)
        XCTAssertEqual(ScanCaptureAdvice.notice(for: [.positionLost])?.text, PositionSensingAdvice.placeLost)
        for problems: [ScanCaptureProblem] in [[.movingTooFast], [.tooLittleDetail], [.startingUp], [.floorMissing], [.wallsMissing], [.secondWallDirectionMissing]] {
            let notice = ScanCaptureAdvice.notice(for: problems)
            XCTAssertEqual(notice?.kind, .information, "\(problems)")
            XCTAssertEqual(notice?.text, ScanCaptureAdvice.warning(for: problems))
        }
        XCTAssertNil(ScanCaptureAdvice.notice(for: []))
    }

    // MARK: - The scan completion screen

    private func notices(
        verdict: ScanAlignmentVerdict?, result: ScanAlignmentResult? = nil, notChecked: ScanAlignmentNotCheckedReason? = nil,
        choiceError: String? = nil, warnings: [String] = []
    ) -> ScanCompletionNotices {
        ScanCompletionNotices.of(
            choiceError: choiceError, verdict: verdict, notChecked: notChecked, result: result,
            positionIsConfirmed: true, warnings: warnings
        )
    }

    func testTheNoticesOfTheCompletionScreenHaveTheirKinds() {
        XCTAssertEqual(notices(verdict: .suspect).headline?.messageKind, .shouldKnow, "a serious finding is a calm line")
        XCTAssertEqual(notices(verdict: .insufficientData).headline?.messageKind, .shouldKnow)
        XCTAssertEqual(notices(verdict: .insufficientData, notChecked: .frameNotHeld).headline?.messageKind, .shouldKnow)
        XCTAssertEqual(notices(verdict: nil).headline?.messageKind, .mustAct, "without a result nothing can be placed")
        XCTAssertEqual(notices(verdict: .aligned, choiceError: ScanRules.choiceNotSavedMessage).headline?.messageKind, .mustAct)
        XCTAssertEqual(notices(verdict: .aligned, warnings: [ScanRules.emptyScanWarning]).headline?.messageKind, .mustAct)
        XCTAssertEqual(
            notices(verdict: .aligned, warnings: [ScanRules.completionMessageWhenPlacingIsOver]).headline?.messageKind, .mustAct
        )
    }

    func testTheModelFileThatCouldNotBeMadeIsInformationUnderMore() {
        let shown = notices(verdict: .aligned, warnings: [ScanRules.modelFileWarning])
        XCTAssertNil(shown.headline, "going on is fine, so nothing is on the first view")
        XCTAssertEqual(shown.more, [ScanCompletionNotice(text: ScanRules.modelFileWarning, kind: .note)])
        XCTAssertEqual(shown.more.first?.messageKind, .information)
    }

    func testTheOrderOfTheNoticesIsAsBefore() {
        // A choice that was not saved, the check of the scan, what was saved, then the notes.
        let shown = notices(verdict: .suspect, warnings: [ScanRules.modelFileWarning, ScanRules.emptyScanWarning])
        XCTAssertEqual(shown.headline?.text, ScanRules.alignmentSuspectMessage)
        XCTAssertEqual(shown.more.map(\.messageKind), [.mustAct, .information])
    }

    // MARK: - The export check list

    func testTheCheckListSpeaksOfNotesNotOfWarnings() {
        let passed = ExportCheck(name: "manifest.json parses", passed: true, detail: nil)
        let note = ExportCheck(name: ExportCheckNames.roomsSkipped, passed: true, detail: "Room A")
        let other = ExportCheck(name: ExportCheckNames.alignmentNotRecorded, passed: true, detail: "Room B")
        XCTAssertEqual(ExportChecklistSummary.headline(for: [passed]), "Checked")
        XCTAssertEqual(ExportChecklistSummary.headline(for: [passed, note]), "Checked, 1 note")
        XCTAssertEqual(ExportChecklistSummary.headline(for: [passed, note, other]), "Checked, 2 notes")
        XCTAssertEqual(ExportChecklistRowStyle.style(for: note), .note)
        XCTAssertEqual(ExportChecklistRowStyle.style(for: note).messageKind, .information)
        XCTAssertEqual(ExportChecklistRowStyle.failed.messageKind, .mustAct)
        XCTAssertNil(ExportChecklistRowStyle.passed.messageKind)
    }

    // MARK: - The system status

    func testTheRowsOfTheSystemStatusHaveTheirKinds() {
        XCTAssertEqual(SystemStatusRow(id: "camera", title: "Camera", level: .critical, detail: "x").messageKind, .mustAct)
        XCTAssertEqual(SystemStatusRow(id: "storageAvailable", title: "Storage available", level: .warning, detail: "x").messageKind, .shouldKnow)
        XCTAssertEqual(SystemStatusRow(id: "camera", title: "Camera", level: .warning, detail: "x").messageKind, .information)
        XCTAssertNil(SystemStatusRow(id: "camera", title: "Camera", level: .ok, detail: "x").messageKind)
    }
}
