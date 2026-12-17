import Foundation

/// What a message asks of the user. One rule for every message of the app (task 39).
///
/// The owner: "Similar warnings too please also tamp em down. we dont wanna scare if we dont
/// need to rescan". A message looks like a warning only when the user has to DO something
/// now, and it then says what. Everything else is a plain line.
///
/// Nothing is removed by this: a message that is quiet on the screen is still written to the
/// recording and to the files.
public enum MessageKind: String, Sendable, CaseIterable {
    /// Nothing can go on without the user.
    case mustAct
    /// Going on is fine, and the user would want to know before they do.
    case shouldKnow
    /// Everything else.
    case information

    public var look: MessageLook {
        switch self {
        case .mustAct: return .warning
        case .shouldKnow: return .calmLine
        case .information: return .plainDetail
        }
    }
}

public enum MessageLook: String, Sendable {
    /// A color, a sign, or a box, with what to do.
    case warning
    /// One line in the normal text color where the user decides. No box, no sign.
    case calmLine
    /// A plain line under "More" or "Details", or on the first view where the user acts on it.
    case plainDetail
}

public enum AppMessagePlace: String, Sendable, CaseIterable {
    case captureScreen, scanCompletion, roomScreen, annotationScreen, review, ventCandidates, export, settings, firstScreen
}

/// Every message that the package makes, with its kind. No default in `kind`: a new message
/// without a kind does not compile.
public enum AppMessage: String, Sendable, CaseIterable {
    case captureCameraStarting
    case capturePlaceLost, captureGettingReady, captureMoveSlowly, captureMoreDetail, captureHardlySeen
    case captureFinishHint, captureFinishQuestion, captureLookUp

    case scanChoiceNotSaved, scanResultMissing, scanSeriousFinding, scanNotChecked, scanSmallFinding
    case scanPositionNotConfirmed, scanCheckingPosition, scanPlacingIsOver, scanNothingFound, scanModelFileNotCreated
    case scanOtherRoomQuestion, scanAgainReplaces, scanReplacesTheScanBefore, scanOfARoomWithAnnotations, scanFailed, scanEarlierScanKept
    /// Task 91: before a new scan that renews the vents tapped in the scan it replaces; after it, that they were.
    case scanVentsRenewed, scanVentsWereRenewed

    case roomSessionEnded, roomOlderCheck, roomFailsTodaysCheck, roomModelFileMissing, roomTwoSamplersOneID

    case annotateFindingThePlace, annotatePositionNotConfirmed, annotatePositionLost, annotatePlacingIsOver
    case annotatePlacingOpensAfterTheScan, annotateRefused, annotateUncertainPosition
    case annotateLookingForTheEdges, annotateEdgesNotFound, annotateOutlineHints
    /// Task 118: the check asks once to look at the wall on the other side (`WorldFrameTexts.lookAtTheWall`).
    case annotateLookAtTheOtherWall
    /// Task 147: tapping Sampler asks which sampler first, then gives that type's own aim hint.
    case annotateWhichSampler

    case reviewAirflowNotShown, reviewNoVents, reviewVentNote, reviewOutsideTheRoomModel
    case reviewSamplerAboveItsSurface, reviewCannotBeRaised, reviewRoomAirMixed, reviewOutsideTheWalls, reviewChairsDrawnFaint

    case ventsRoomModelMayNotLineUp, ventMayNotBeAVent, ventRejectedBefore, ventsCouldNotBeLoadedOrSaved, ventsMarkedWaiting
    case ventsDetectionStopped, ventAnswerNotKept, ventSuggestionCannotTell, ventsListUnreadable

    case exportFailed, exportCheckFailed, exportRoomsLeftOut, exportNoCheckOfTheScan, exportUserWentOn
    case exportFailsTodaysCheck, exportCheckedByAnOlderRule, exportNotesOfTheScan

    case statusCritical, statusLowStorage, statusCameraNotAskedYet
    case settingsAcknowledgements

    case deviceCannotScan, deviceNeedsLiDAR
    /// Task b100: the one button of the needs LiDAR screen.
    case deviceNeedsLiDARDemo
    /// The demo room couldn't be opened from that button.
    case deviceNeedsLiDARDemoNotOpened

    // Task 53: coming back to a room later.
    case captureFindAgainLater
    // Build 78.
    case scanMapNeedsALook, annotateNothingToMeasureInAim
    case annotateFindingTheRoom, annotateRoomNotFoundYet, annotateRoomNotFound

    // Task 58: the outlines during the scan, for VoiceOver only.
    case captureVentOutline
    case ventsDismissedDuringScan

    // Task 59: the scan pictures saved for the owner's dataset.
    case roomDatasetPictures

    // Task 62: the pictures of answered candidates kept for the owner's dataset.
    case roomAnsweredPictures

    // Task 69, 70: the What's new card on the first screen. Design E cut the Release Notes page.
    case releaseNotesWhatsNew
    case firstRunPractice
    // Task 68: a room whose air could mostly not be estimated.
    case reviewAirNotEstimated
    // Task 66: the type as one picture question, and the group of what was tapped during the scan.
    case ventAirQuestion, ventsMarkedDuringScan
    // Task 66: why a candidate was chosen is not on the user's screens; the researchers read it in
    // Settings, Diagnostics.
    case settingsCandidateReasons
    // Task 71: Settings, Diagnostics, Share pictures for research.
    case settingsSharePictures
    // Task b85: Settings, Diagnostics, how many vents were moved into their rooms.
    case settingsVentsMovedIn
    // Design A: the words of the screens that were written in the views (one vocabulary).
    case projectsWords, roomWords, annotationWords, reviewWords, ventListWords, settingsWords
    // Design B: the scan complete screen in three lines.
    case scanCompleteLines
    // Design B: the room screen's labels (task 103: no History row any more).
    case roomScreenLines
    // Design B: the guidance before a scan, three lines.
    case scanGuidance
    // The owner: keep people and what has someone's information out of the saved pictures.
    case scanPrivacyNote
    // Design E: the Export screen's three choices, and the titles of the alerts that say what failed.
    case exportChoices, alertTitles
    // Task 81: Settings, Sync: what the iPad sends to the lab and what the status line says.
    case settingsSync
    // 2026-10-27: the room's Check pictures card and screen (no picture with people goes to the lab).
    case roomPictureCheck
    // The first-launch ask, and its switch and policy row in Settings.
    case consentScreen, settingsConsent
    // Task b98: the iPad ID row with its Copy button and footer (in Diagnostics since task b110).
    case settingsDeviceID
    // Task 82: the CO2 sensor row of the room screen and its sheet; the line when Bluetooth is off
    // or refused; the line when the sensor's log could not be read.
    case roomCO2Sensor, roomCO2SensorBluetooth
    // Task 89: the room's CO2 row and page (guided sessions); the sensor setup and the
    // line when it could not be changed.
    case roomCO2Page, roomCO2Interval
    // Build 75: the sheet's line when placing can't happen; the reminder before the log runs out.
    case roomCO2CouldNotPlace, roomCO2LogReminder
    /// What a running reading still needs.
    case roomCO2BarelyMoved
    /// 2026-11-06: the word before Stop when the fresh air could not be worked out from the reading.
    case roomCO2StopEarly
    // Build 75: the sheet's line when the sensor is still reading in another room; the line when
    // the room's saved map may be off.
    case roomCO2ReadingElsewhere, annotateSavedMapMayBeOff
    // Build 79: the projects screen's line when the project storage can't be opened.
    case projectsStorageNotOpened
    /// Audit STORE-7: a list left out a project or room whose file couldn't be read.
    case listsLeaveOutUnreadable
    // Task b86a: a room recorded while Send to the lab was off asks once whether to send it.
    case roomNotSentQuestion
    // Task b86a, fix round 1: the room's answer couldn't be saved; nothing went.
    case roomAnswerNotSaved
    // Task b85j: the fresh air by the free-background method, the note beside a house-air answer, and the
    // advice about where the sensor sits.
    case roomCO2AirExchange, roomCO2AirExchangeNote, roomCO2SensorPlacement
    // Task b92: the line under an answer from CO2 rising after people came in: it is rough. Task b97: the footer
    // under the rough answer on a reading's page, and the one under a firm answer.
    case roomCO2RiseAnswer, roomCO2FirmAnswer
    // Audit SENS-2, the owner's choice "Ask about people": CO2 rose far faster than the people named could make it rise.
    case roomCO2MorePeople
    // Task b89: the line under the aim marker while the CO2 sensor is placed, also its VoiceOver label: a good
    // spot (task b91: or the best spot in a room where no top passes), and a nudge to move (fix round 1).
    case annotateSensorSpotGood, annotateSensorSpotMove
    // Task 104, the CO2 sensor's guide: the one line of the walk to the spot, the line up close, the line for a marked
    // spot on the floor, and the edge arrow's VoiceOver label.
    case co2GuideGoToSpot, co2GuideSetOnGreen, co2GuideNoTopHere, co2GuideDirection
    // Review S4 of task 104: while the spots are worked out, and in a room with no spot to lead to.
    case co2GuideFindingSpot, co2GuideNoSpot
    // Review 2 of task 104: Place Here with the see-through sensor on the spot found no top under it.
    case co2GuideAimAtTheTop
    // Task 116: the line under the big arrow that says which way to turn, when neither the floor arrows nor the spot
    // are on the screen.
    case co2GuideTurnCue
    /// Task 119: "Placed", the panel's line after Place Here.
    case co2GuidePlaced
    // Task b107: the callout beside the first box of a scan, once on this iPad.
    case captureVentBoxHint
    // Task b109: the room screen's Location row (where the iPad was when the room's scan started).
    case roomLocation
    // Task b116: the Turn On Location button and its line, when the person said no to iPadOS's question.
    case roomLocationOff
    // Task b114: pictures wait for a check, on the scan-finished screen and on the project screen, with Check Pictures.
    case scanPicturesWait, projectPicturesWait
    // Task 111: the Room Scanned screen's button that places the CO2 sensor in the scan's own session.
    case scanPlaceCO2SensorNow
    // Task 88: beside every place that opens Review Pictures, while its pictures are checked, and when some couldn't be.
    case picturesBeingChecked, picturesNotChecked
    // Audit PRES-12: texts the package made that had no case, so no kind and no word check of the table.
    case roomChangesNotSaved, reviewTapMissed, reviewPlacingHints, reviewSeenCandidate
    // Task 99 (audit PRES-12): what the forms say until a field is answered, shown in red; nothing is saved before.
    case roomFormIssues, annotateFormIssues, reviewPositionIssues
    // Review 2 of task 101 (minor 4): the placement advisor's line under Suggested Spots on Review, and the notes and
    // fixed sentences of a suggested spot.
    case reviewPlacementSummary, reviewPlacementSpotNotes
    // Task 110: lining the room up by two of its corners when the saved map hasn't found it.
    case annotateCornerOffer, annotateTapTheCorners, annotateCornersAgain, annotateCornersNotPossible, annotateCornersCheckFailed
    // Task 120 (the placement flow audit): the suggestion in a dim room (S7), the line when the iPad looks for its place
    // on a camera screen (S2), and the CO2 panel's lines while the green isn't drawn yet (S3).
    case annotateTurnOnLights, annotateFindItsPlaceAgain, co2PlacingHoldOverTheSpot
    // Task 131: a dev copy's test walk: its step line, Mark Corner and the two questions; its switch and rows in Diagnostics.
    case annotateTestWalk, settingsTestWalk
    // Task 141: what VoiceOver and Switch Control offer on the camera and Review in 3D: the label and the actions.
    case cameraAccessibility

    public var kind: MessageKind {
        switch self {
        // Audit PRES-12.
        case .reviewTapMissed, .roomChangesNotSaved:
            return .shouldKnow
        case .reviewPlacingHints, .reviewSeenCandidate:
            return .information
        // Nothing can go on without the user.
        case .capturePlaceLost,
             .scanChoiceNotSaved, .scanResultMissing, .scanPositionNotConfirmed, .scanPlacingIsOver, .scanNothingFound, .scanFailed,
             .annotatePositionNotConfirmed, .annotatePositionLost, .annotatePlacingIsOver, .annotateRefused, .annotateSavedMapMayBeOff,
             .ventsCouldNotBeLoadedOrSaved,
             .exportFailed, .exportCheckFailed,
             .statusCritical:
            return .mustAct
        // Going on is fine, and the user would want to know.
        case .captureFinishQuestion, .scanPrivacyNote,
             .scanSeriousFinding, .scanNotChecked, .scanOtherRoomQuestion, .scanAgainReplaces, .scanReplacesTheScanBefore,
             .scanOfARoomWithAnnotations, .scanVentsRenewed,
             .roomOlderCheck, .roomFailsTodaysCheck, .roomModelFileMissing,
             .annotateUncertainPosition,
             .ventsRoomModelMayNotLineUp, .ventMayNotBeAVent, .ventsMarkedWaiting, .ventsListUnreadable,
             .statusLowStorage:
            return .shouldKnow
        case .captureCameraStarting, .captureGettingReady, .captureMoveSlowly, .captureMoreDetail, .captureHardlySeen, .captureFinishHint,
             .captureLookUp,
             .scanSmallFinding, .scanCheckingPosition, .scanModelFileNotCreated,
             .roomSessionEnded, .roomTwoSamplersOneID,
             .annotateFindingThePlace, .annotatePlacingOpensAfterTheScan, .annotateLookAtTheOtherWall,
             .annotateLookingForTheEdges, .annotateEdgesNotFound, .annotateOutlineHints, .annotateWhichSampler,
             .reviewAirflowNotShown, .reviewNoVents, .reviewVentNote, .reviewOutsideTheRoomModel,
             .reviewSamplerAboveItsSurface, .reviewCannotBeRaised, .reviewRoomAirMixed, .reviewOutsideTheWalls, .reviewChairsDrawnFaint,
             .ventRejectedBefore, .ventsDetectionStopped, .ventAnswerNotKept, .ventSuggestionCannotTell,
             .exportRoomsLeftOut, .exportNoCheckOfTheScan, .exportUserWentOn, .exportFailsTodaysCheck,
             .exportCheckedByAnOlderRule, .exportNotesOfTheScan,
             .statusCameraNotAskedYet, .settingsAcknowledgements, .scanEarlierScanKept, .scanVentsWereRenewed:
            return .information
        // Design E (review D, A3): nothing to do now, so a quiet line, not a warning.
        case .deviceCannotScan, .deviceNeedsLiDAR, .deviceNeedsLiDARDemo:
            return .information
        // The button did nothing visible, so a calm line says so and what to do.
        case .deviceNeedsLiDARDemoNotOpened:
            return .shouldKnow
        // Task 53.
        case .captureFindAgainLater, .annotateFindingTheRoom:
            return .information
        // Task 99.
        case .roomFormIssues, .annotateFormIssues, .reviewPositionIssues:
            return .mustAct
        // Review 2 of task 101 (minor 4): what the search for spots found, or why it found none, under the list as a
        // plain line; the person decides what to do with it.
        case .reviewPlacementSummary, .reviewPlacementSpotNotes:
            return .information
        // Build 78.
        case .scanMapNeedsALook, .annotateNothingToMeasureInAim:
            return .shouldKnow
        case .annotateRoomNotFoundYet, .annotateRoomNotFound:
            return .shouldKnow
        // Task 110: a question with a button, then what to tap, as plain lines; a refusal says what to do again.
        case .annotateCornerOffer, .annotateTapTheCorners:
            return .information
        case .annotateCornersAgain, .annotateCornersNotPossible, .annotateCornersCheckFailed:
            return .shouldKnow
        // Task 120: a suggestion and what to do while waiting are plain lines; the iPad looking for its place is what
        // the person would want to know.
        case .annotateTurnOnLights, .co2PlacingHoldOverTheSpot:
            return .information
        // Task 131: a step to take and two questions, plain lines; the switch and its facts in Diagnostics.
        case .annotateTestWalk, .settingsTestWalk:
            return .information
        // Task 141: names of actions, read by VoiceOver.
        case .cameraAccessibility:
            return .information
        // Review m5: placing waits until the person does it, as with the line it replaces.
        case .annotateFindItsPlaceAgain:
            return .mustAct
        // Task 58.
        case .captureVentOutline, .ventsDismissedDuringScan:
            return .information
        // Task b107.
        case .captureVentBoxHint:
            return .information
        // Task 59.
        case .roomDatasetPictures:
            return .information
        // Task 62.
        case .roomAnsweredPictures:
            return .information
        // Task 69.
        case .releaseNotesWhatsNew, .firstRunPractice:
            return .information
        // Task 68.
        case .reviewAirNotEstimated:
            return .shouldKnow
        // Task 66.
        case .ventAirQuestion, .ventsMarkedDuringScan, .settingsCandidateReasons, .settingsSharePictures, .settingsVentsMovedIn:
            return .information
        // Design A.
        case .projectsWords, .roomWords, .annotationWords, .reviewWords, .ventListWords, .settingsWords:
            return .information
        // Design B.
        case .scanCompleteLines, .roomScreenLines, .scanGuidance:
            return .information
        // Design E.
        case .exportChoices:
            return .information
        // Task 81.
        case .settingsSync, .settingsConsent:
            return .information
        // Task b98.
        case .settingsDeviceID:
            return .information
        case .roomPictureCheck:
            return .information
        case .consentScreen:
            return .shouldKnow
        case .alertTitles:
            return .shouldKnow
        // Task 82.
        case .roomCO2Sensor:
            return .information
        case .roomCO2SensorBluetooth:
            return .shouldKnow
        // Task 89.
        case .roomCO2Page:
            return .information
        case .roomCO2Interval:
            return .shouldKnow
        // Build 75.
        case .roomCO2CouldNotPlace, .roomCO2ReadingElsewhere:
            return .shouldKnow
        case .roomCO2LogReminder:
            return .mustAct
        case .roomCO2BarelyMoved, .roomCO2StopEarly:
            return .shouldKnow
        // Build 79: a calm line, not a red bar.
        case .projectsStorageNotOpened, .listsLeaveOutUnreadable:
            return .shouldKnow
        // Task b86a: a choice the person would want to make, calm, never a warning.
        case .roomNotSentQuestion, .roomAnswerNotSaved:
            return .shouldKnow
        // Task b85j: the answer is a plain line; the note and the placement advice are worth knowing.
        case .roomCO2AirExchange:
            return .information
        // Task b97: how rough, worth knowing before the person uses it; never a warning. The firm one's footer is a
        // plain fact.
        case .roomCO2RiseAnswer:
            return .shouldKnow
        case .roomCO2FirmAnswer:
            return .information
        // Audit SENS-2: a question the person would want to answer before trusting no answer; calm, never a warning.
        case .roomCO2MorePeople:
            return .shouldKnow
        case .roomCO2AirExchangeNote, .roomCO2SensorPlacement:
            return .shouldKnow
        // Task b89: a good spot is information. A nudge to move is worth knowing, as the same advice on the CO2
        // page; Place Here still works anywhere.
        case .annotateSensorSpotGood:
            return .information
        case .annotateSensorSpotMove:
            return .shouldKnow
        // Task 104: the guide only says where to go and what to do there; nothing in it is a warning.
        case .co2GuideGoToSpot, .co2GuideSetOnGreen, .co2GuideNoTopHere, .co2GuideDirection, .co2GuideFindingSpot:
            return .information
        // Nothing was stored, and the person can do something about it: worth knowing, never a warning. Task 122: the
        // iPad found no best spot in the room, and the person can still place it themselves.
        case .co2GuideAimAtTheTop, .co2GuideNoSpot:
            return .shouldKnow
        // Task 116: which way to turn is information, never a warning.
        case .co2GuideTurnCue:
            return .information
        // Task 119: the sensor was placed; a plain fact.
        case .co2GuidePlaced:
            return .information
        // Task b109: a plain fact of the room.
        case .roomLocation, .roomLocationOff:
            return .information
        // Task b114: going on is fine, and the person would want to know before the pictures are forgotten.
        case .scanPicturesWait, .projectPicturesWait:
            return .shouldKnow
        // Task 111: a choice offered beside the others, nothing to act on.
        case .scanPlaceCO2SensorNow:
            return .information
        // Task 88: the iPad is busy with something automatic, a plain fact; pictures it couldn't check are worth a
        // close look before Done (task 107: they're marked to upload).
        case .picturesBeingChecked:
            return .information
        case .picturesNotChecked:
            return .shouldKnow
        }
    }

    public var place: AppMessagePlace {
        switch self {
        // Audit PRES-12.
        case .roomChangesNotSaved: return .roomScreen
        case .reviewTapMissed, .reviewPlacingHints, .reviewSeenCandidate: return .review
        case .captureCameraStarting, .capturePlaceLost, .captureGettingReady, .captureMoveSlowly, .captureMoreDetail, .captureHardlySeen,
             .captureFinishHint, .captureFinishQuestion, .captureLookUp:
            return .captureScreen
        case .scanChoiceNotSaved, .scanResultMissing, .scanSeriousFinding, .scanNotChecked, .scanSmallFinding,
             .scanPositionNotConfirmed, .scanCheckingPosition, .scanPlacingIsOver, .scanNothingFound, .scanModelFileNotCreated,
             .scanOtherRoomQuestion, .scanAgainReplaces, .scanReplacesTheScanBefore, .scanOfARoomWithAnnotations, .scanFailed,
             .scanEarlierScanKept, .scanVentsRenewed, .scanVentsWereRenewed:
            return .scanCompletion
        case .roomSessionEnded, .roomOlderCheck, .roomFailsTodaysCheck, .roomModelFileMissing,
             .roomTwoSamplersOneID, .roomFormIssues:
            return .roomScreen
        // Task 99.
        case .annotateFormIssues:
            return .annotationScreen
        case .reviewPositionIssues:
            return .review
        case .reviewPlacementSummary, .reviewPlacementSpotNotes:
            return .review
        case .annotateFindingThePlace, .annotatePositionNotConfirmed, .annotatePositionLost, .annotatePlacingIsOver, .annotateSavedMapMayBeOff,
             .annotatePlacingOpensAfterTheScan, .annotateRefused, .annotateUncertainPosition,
             .annotateLookingForTheEdges, .annotateEdgesNotFound, .annotateOutlineHints, .annotateLookAtTheOtherWall,
             .annotateWhichSampler:
            return .annotationScreen
        case .reviewAirflowNotShown, .reviewNoVents, .reviewVentNote, .reviewOutsideTheRoomModel,
             .reviewSamplerAboveItsSurface, .reviewCannotBeRaised, .reviewRoomAirMixed, .reviewOutsideTheWalls, .reviewChairsDrawnFaint:
            return .review
        case .ventsRoomModelMayNotLineUp, .ventMayNotBeAVent, .ventRejectedBefore, .ventsCouldNotBeLoadedOrSaved, .ventsMarkedWaiting,
             .ventsDetectionStopped, .ventAnswerNotKept, .ventSuggestionCannotTell, .ventsListUnreadable:
            return .ventCandidates
        case .exportFailed, .exportCheckFailed, .exportRoomsLeftOut, .exportNoCheckOfTheScan, .exportUserWentOn,
             .exportFailsTodaysCheck, .exportCheckedByAnOlderRule, .exportNotesOfTheScan:
            return .export
        case .statusCritical, .statusLowStorage, .statusCameraNotAskedYet, .settingsAcknowledgements:
            return .settings
        case .deviceCannotScan, .deviceNeedsLiDAR, .deviceNeedsLiDARDemo, .deviceNeedsLiDARDemoNotOpened, .releaseNotesWhatsNew,
             .firstRunPractice:
            return .firstScreen
        // Task 53.
        case .captureFindAgainLater:
            return .captureScreen
        // Build 78.
        case .scanMapNeedsALook:
            return .scanCompletion
        case .annotateNothingToMeasureInAim:
            return .annotationScreen
        case .annotateFindingTheRoom, .annotateRoomNotFoundYet, .annotateRoomNotFound:
            return .annotationScreen
        case .annotateCornerOffer, .annotateTapTheCorners, .annotateCornersAgain, .annotateCornersNotPossible, .annotateCornersCheckFailed:
            return .annotationScreen
        case .annotateTurnOnLights, .annotateFindItsPlaceAgain, .co2PlacingHoldOverTheSpot:
            return .annotationScreen
        case .cameraAccessibility: return .annotationScreen
        case .annotateTestWalk:
            return .annotationScreen
        case .settingsTestWalk:
            return .settings
        // Task 58.
        case .captureVentOutline, .captureVentBoxHint:
            return .captureScreen
        case .ventsDismissedDuringScan:
            return .ventCandidates
        // Task 59.
        case .roomDatasetPictures:
            return .roomScreen
        // Task 62.
        case .roomAnsweredPictures:
            return .roomScreen
        // Task 68.
        case .reviewAirNotEstimated:
            return .review
        // Task 66.
        case .ventAirQuestion, .ventsMarkedDuringScan:
            return .ventCandidates
        case .settingsCandidateReasons, .settingsSharePictures, .settingsSync, .settingsConsent, .settingsVentsMovedIn:
            return .settings
        case .settingsDeviceID:
            return .settings
        case .consentScreen:
            return .firstScreen
        case .roomPictureCheck:
            return .roomScreen
        // Design A.
        case .projectsWords: return .firstScreen
        case .roomWords: return .roomScreen
        case .annotationWords: return .annotationScreen
        case .reviewWords: return .review
        case .ventListWords: return .ventCandidates
        case .settingsWords: return .settings
        // Design B.
        case .scanCompleteLines:
            return .scanCompletion
        case .roomScreenLines:
            return .roomScreen
        case .scanGuidance, .scanPrivacyNote:
            return .captureScreen
        // Design E.
        case .exportChoices:
            return .export
        case .alertTitles:
            return .firstScreen
        case .projectsStorageNotOpened, .listsLeaveOutUnreadable:
            return .firstScreen
        case .roomNotSentQuestion, .roomAnswerNotSaved:
            return .roomScreen
        // Task 82.
        case .roomCO2Sensor, .roomCO2SensorBluetooth, .roomCO2Page, .roomCO2Interval, .roomCO2CouldNotPlace, .roomCO2LogReminder, .roomCO2BarelyMoved, .roomCO2StopEarly, .roomCO2ReadingElsewhere:
            return .roomScreen
        case .roomCO2AirExchange, .roomCO2AirExchangeNote, .roomCO2SensorPlacement, .roomCO2RiseAnswer, .roomCO2FirmAnswer, .roomCO2MorePeople:
            return .roomScreen
        case .annotateSensorSpotGood, .annotateSensorSpotMove:
            return .annotationScreen
        case .co2GuideGoToSpot, .co2GuideSetOnGreen, .co2GuideNoTopHere, .co2GuideDirection, .co2GuideFindingSpot, .co2GuideNoSpot,
             .co2GuideAimAtTheTop, .co2GuideTurnCue, .co2GuidePlaced:
            return .annotationScreen
        // Task b109.
        case .roomLocation, .roomLocationOff:
            return .roomScreen
        // Task b114. The project screen's words live with the first screen's (`projectsWords`).
        case .scanPicturesWait:
            return .scanCompletion
        case .scanPlaceCO2SensorNow:
            return .scanCompletion
        case .projectPicturesWait:
            return .firstScreen
        // Task 88: shown with the room screen's card first (and the project screen's line, Share Pictures for Research).
        case .picturesBeingChecked, .picturesNotChecked:
            return .roomScreen
        }
    }

    /// The texts as the screens show them, read where the screens read them. Where a text
    /// has a name or a number in it, an example of it.
    public var texts: [String] {
        switch self {
        // Audit CO2UI-17. Task 103: only the error of the answer for all doors or windows is left (no History page).
        case .roomChangesNotSaved: return RoomChangesText.errorTexts
        // Audit PRES-12.
        case .reviewTapMissed: return [PlacementTargetMiss.nothingHit, .outsideTheWalls, .noTopThere].map(\.message)
        case .reviewPlacingHints:
            return [RoomModelPlacementText.adjustHint, RoomModelPlacementText.ceilingHint, RoomModelPlacementText.orbitHint]
                + ([.sampler, .hvac(.unknown), .hvac(.supply), .referencePoint, .moveSampler, .moveHVAC] as [RoomModelPlacementGoal]).map(RoomModelPlacementText.instruction(for:))
        // Task 99 (audit PRES-12): the question about what the app saw where a vent is placed.
        case .reviewSeenCandidate: return [HVACSeenCandidateText.question, HVACSeenCandidateText.use, HVACSeenCandidateText.decline, HVACSeenCandidateText.used]
        case .capturePlaceLost: return [PositionSensingAdvice.placeLost]
        case .captureCameraStarting: return [ScanCameraStart.text]
        case .captureGettingReady: return [PositionSensingAdvice.gettingReady]
        case .captureMoveSlowly: return [PositionSensingAdvice.moveSlowly]
        case .captureMoreDetail: return [PositionSensingAdvice.moreDetail]
        case .captureHardlySeen:
            return [[ScanCaptureProblem.wallsMissing], [.secondWallDirectionMissing], [.floorMissing]].compactMap(ScanCaptureAdvice.warning(for:))
        case .captureFinishHint:
            // Task 99 (audit PRES-12): the slow start, the lock that ended and walls on one side too. Task 109: no
            // countdown ("Keep scanning: 8 s") any more.
            return [[ScanCaptureProblem.floorMissing], [.wallsMissing], [.positionLost], [.startingUp],
                    [.secondWallDirectionMissing], [.wallsMissing, .floorMissing]]
                .compactMap { ScanCaptureAdvice.finishHint(for: $0) }
                + [ScanCaptureAdvice.finishHint(for: [.positionLost], troubleSeconds: ScanCaptureAdvice.longestFinishLockSeconds + 1)].compactMap { $0 }
        case .captureLookUp: return [ScanLookUpReminder.text]
        case .captureFinishQuestion:
            let questions = [[ScanCaptureProblem.floorMissing], [.wallsMissing], [.secondWallDirectionMissing], [.wallsMissing, .floorMissing],
                             [.secondWallDirectionMissing, .floorMissing]]
                .compactMap { ScanCaptureAdvice.finishQuestion(for: $0) }
            return questions.map(\.message) + (questions.first.map { [$0.keepScanningTitle, $0.finishAnywayTitle] } ?? [])

        case .scanChoiceNotSaved: return [ScanRules.choiceNotSavedMessage]
        case .scanResultMissing: return [ScanRules.alignmentMissingMessage]
        case .scanSeriousFinding: return [ScanRules.alignmentSuspectMessage]
        case .scanNotChecked:
            return [ScanRules.alignmentUncheckedMessage(reason: nil), ScanRules.alignmentUncheckedMessage(reason: .frameNotHeld)]
        case .scanSmallFinding: return ScanFinding.allCases.compactMap(ScanRules.note(for:)) + [ScanRules.clutteredWallsNote(count: 2)]
        case .scanPositionNotConfirmed: return [ScanRules.completionMessageWhilePositionIsNotConfirmed]
        case .scanCheckingPosition: return [ScanRules.completionMessageWhileCheckingPosition]
        case .scanPlacingIsOver: return [ScanRules.completionMessageWhenPlacingIsOver]
        case .scanNothingFound: return [ScanRules.emptyScanWarning]
        case .scanModelFileNotCreated: return [ScanRules.modelFileWarning]
        case .scanOtherRoomQuestion:
            return [RoomResemblance.question(originalName: "Room A"), RoomResemblance.sameRoomTitle, RoomResemblance.anotherRoomTitle,
                    RoomResemblance.nameNotUsableMessage]
        case .scanAgainReplaces: return [ScanRules.scanAgainNote(canCheckPosition: true), ScanRules.scanAgainNote(canCheckPosition: false)]
        case .scanReplacesTheScanBefore: return [ScanRules.replacesScanNote]
        case .scanOfARoomWithAnnotations: return [ScanRules.rescanBlockedMessage]
        case .scanEarlierScanKept: return [ScanRules.earlierScanKeptNote]
        case .scanVentsRenewed: return [ScanRules.ventsRenewedNote(count: 1), ScanRules.ventsRenewedNote(count: 2)]
        case .scanVentsWereRenewed: return [1, 2].compactMap(ScanRules.ventsRenewedLine(count:))
        case .scanFailed:
            // Review of task 98, minor 7: every cause the scan names, the one for an error with no words of its own too.
            return ([ScanError.cameraPermissionDenied, .trackingFailed]
                    + [ScanFailureCause.trackingFailed, .deviceNotSupported, .areaTooLarge, .deviceTooHot, .notEnoughScanned, .internalError, .other("")]
                        .map(\.scanError))
                .compactMap(\.errorDescription)
                .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }

        case .roomSessionEnded: return [SessionLifetimeRules.sessionEndedNote]
        case .roomOlderCheck: return [ScanRules.olderCheckNote]
        case .roomFailsTodaysCheck: return [ScanRules.failsTodaysCheckNote]
        case .roomModelFileMissing: return [ScanRules.modelFileMissingNote]
        case .roomTwoSamplersOneID: return [SamplerFormValidator.duplicateLine(id: "AE-104", count: 2)]

        case .annotateFindingThePlace:
            return [WorldFrameTexts.checkingTheWalls, WorldFrameTexts.lookAroundSlowly, WorldFrameTexts.pointAtTheFloor, PositionCheckLine.wallsAndFloor]
        case .annotateLookAtTheOtherWall:
            return [WorldFrameTexts.Request.toSeeTheWallBehind, .toSeeTheWallOnTheLeft, .toSeeTheWallOnTheRight, .toSeeTheWallAcross, .toHoldOnThatWall]
                .map { WorldFrameTexts.verifyingMessage(asking: $0) }
        case .annotatePositionNotConfirmed: return [WorldFrameTexts.unverifiedMessage]
        case .annotatePositionLost: return [WorldFrameTexts.lostMessage]
        case .annotatePlacingIsOver:
            return [WorldFrameTexts.givenUpMessage, AnnotateFramePresentation.useReviewNote, ComeBackGivenUp.line, ComeBackGivenUp.buttonTitle]
                + [RoomFirstButtonRule.scanAgainTitle, SavedMapAdvice.scanAsNewRoomTitle].map {
                    ComeBackGivenUp.line(for: WorldFrameTexts.givenUpMessage, offersFindTheRoomAgain: true, scanButtonTitle: $0)
                }
        case .annotatePlacingOpensAfterTheScan: return [ScanRules.placingOpensAfterScanMessage]
        case .annotateRefused:
            return [AnnotateMarkingTexts.cannotPlaceNowMessage, PositionSensingAdvice.placementRefused]
                // Task 99 (audit PRES-12): every refusal, the two the table had left out too.
                + PendingPositionRefusal.allCases.map(PendingPositionRule.message(for:))
        case .annotateUncertainPosition: return [AnnotateMarkingTexts.uncertainPositionNote]
        case .annotateLookingForTheEdges: return [VentOutlineTexts.findingHint]
        case .annotateEdgesNotFound: return [VentOutlineTexts.offeredMessage, VentOutlineTexts.notFoundMessage]
        case .annotateOutlineHints: return [VentOutlineTexts.dragHint, VentOutlineTexts.measuredNote, VentOutlineTexts.setByYouNote]
        case .annotateWhichSampler: return SamplerTypeQuestion.texts

        case .reviewAirflowNotShown: return [ReviewAirflowText.failureNote]
        case .reviewNoVents: return [ReviewAirflowText.noVentsNote]
        case .reviewVentNote: return AirflowVentNoteKind.allCases.map(ReviewAirflowText.noteText)
        case .reviewOutsideTheRoomModel: return [RoomModelPlacementText.missMessage]
        case .reviewSamplerAboveItsSurface: return [SamplerDrawingPlanner.aboveSurfaceNote]
        case .reviewCannotBeRaised: return [RoomModelPlacementText.cannotBeRaised]
        case .reviewRoomAirMixed:
            return [ReviewAirflowText.roomAirMixedLegend, ReviewAirflowText.roomAirMixedPictureLabel, ReviewAirflowText.airStreamLegend, ReviewAirflowText.returnDrawLegend, ReviewAirflowText.estimateNotice]
        case .reviewOutsideTheWalls: return [PlacementTargetMiss.outsideTheWalls.message, PlacementTargetMiss.noTopThere.message]
        case .reviewChairsDrawnFaint: return [FurnitureLookRule.chairsFaintNote]

        case .ventsRoomModelMayNotLineUp: return [HVACCandidateText.alignmentWarning]
        case .ventMayNotBeAVent: return [VentSuggestionText.mayNotBeVent]
        case .ventRejectedBefore: return [HVACAnswerText.rejectedBeforeNote]
        case .ventsMarkedWaiting: return [HVACScanMarks.waitingNote(count: 1), HVACScanMarks.waitingNote(count: 2)].compactMap { $0 }
        case .ventsCouldNotBeLoadedOrSaved: return [HVACCandidateText.loadFailedMessage, HVACCandidateText.saveFailedMessage]
        case .ventsDetectionStopped: return [HVACCandidateText.detectionStoppedMessage, HVACCandidateText.detectionPausedMessage]
        case .ventAnswerNotKept: return [HVACAnswerText.recordFailed]
        case .ventSuggestionCannotTell: return [VentSuggestionText.cannotTellType]
        case .ventsListUnreadable: return [HVACCandidateText.listUnreadableMessage]

        case .exportFailed:
            return [ExportError.failedToExportRoom(roomName: "Example"), .failedToCreateArchive(reason: "the disk is full")]
                .compactMap(\.errorDescription)
        case .exportCheckFailed:
            return [ExportChecklistSummary.headline(for: [ExportCheck(name: "manifest.json parses", passed: false, detail: "manifest.json failed validation.")]),
                    ExportCheckNames.termMapParses, ExportCheckNames.termMapFailed]
        case .exportRoomsLeftOut: return [ExportCheckNames.roomsSkipped]
        case .exportNoCheckOfTheScan: return [ExportCheckNames.alignmentNotRecorded, ExportCheckNames.alignmentNotRecordedLine(room: "Example")]
        case .exportUserWentOn: return [ExportCheckNames.alignmentOverridden, ExportCheckNames.alignmentOverriddenLine(room: "Example")]
        case .exportFailsTodaysCheck:
            return [ExportCheckNames.alignmentFailsTodaysCheck, ExportCheckNames.alignmentFailsTodaysCheckLine(room: "Example")]
        case .exportCheckedByAnOlderRule:
            return [ExportCheckNames.alignmentCheckedByOlderRule, ExportCheckNames.alignmentCheckedByOlderRuleLine(room: "Example")]
        case .exportNotesOfTheScan:
            return [ExportCheckNames.scanNotes, ExportCheckNames.scanNotesLine(room: "Example", findings: [.floorHeightDoesNotMatch])]

        case .statusCritical: return Self.statusRows.filter { $0.level == .critical }.map(\.detail)
        case .statusLowStorage: return Self.statusRows.filter { $0.messageKind == .shouldKnow }.map(\.detail)
        case .statusCameraNotAskedYet: return Self.statusRows.filter { $0.messageKind == .information }.map(\.detail)
        case .settingsAcknowledgements:
            return [AcknowledgementsText.caimiraNotice, AcknowledgementsText.caimiraUse, AcknowledgementsText.licenseUnreadable,
                    AcknowledgementsText.rfdetrNotice, AcknowledgementsText.rfdetrPictures,
                    AcknowledgementsText.trademarksNotice, AcknowledgementsText.trademarksUse]

        case .deviceCannotScan:
            guard let notice = DeviceSupportNotice.notice(scannerAvailable: false) else { return [] }
            return [notice.quietLine, notice.detailsTitle]

        case .deviceNeedsLiDAR: return [LiDARGate.title, LiDARGate.line]
        case .deviceNeedsLiDARDemo: return [LiDARGate.demoButton]
        case .deviceNeedsLiDARDemoNotOpened: return [LiDARGate.demoNotOpened]

        // Task 53.
        case .captureFindAgainLater: return [WorldMapCaptureHint.text]
        case .scanMapNeedsALook: return [WorldMapCaptureHint.completionText]
        case .annotateNothingToMeasureInAim: return [AimWatch.noSurfaceLine, PlacementError.raycastMissed.errorDescription ?? ""]
        case .annotateFindingTheRoom: return [RoomFindingTexts.lookAround, RoomFindingTexts.lookAround(roomName: "Bedroom 2")]
        case .annotateRoomNotFoundYet: return [RoomFindingTexts.notFoundYet, RoomFindingTexts.sensorNotFoundYet]
        case .annotateRoomNotFound: return [RoomFindingTexts.notFound, RoomFindingTexts.sensorNotFound]
        case .annotateCornerOffer: return [CornerLineUpTexts.offer]
        case .annotateTapTheCorners: return [CornerLineUpTexts.firstCorner, CornerLineUpTexts.secondCorner, CornerLineUpTexts.gettingReady, CornerLineUpTexts.checking]
        case .annotateCornersAgain:
            return [CornerLineUp.Refusal.tapsTooClose, .noCornersFit, .cannotTell, .doesNotFit, .tooLittleSeen, .noFloorReading, .roomModelUnreadable]
                .map(CornerLineUpTexts.refused)
        case .annotateCornersNotPossible: return [CornerLineUpTexts.refused(.roomHasTooFewCorners), CornerLineUpTexts.sensorTooFewCorners]
        case .annotateTurnOnLights: return [DimLightWatch.text]
        case .annotateFindItsPlaceAgain: return [PositionSensingAdvice.placeLostOnCamera]
        case .co2PlacingHoldOverTheSpot: return [CO2PlacingHint.holdOverTheSpot]
        case .annotateTestWalk: return TestWalkText.screenTexts
        case .cameraAccessibility: return CameraAccessibilityText.all
        case .settingsTestWalk: return TestWalkText.settingsTexts
        case .annotateCornersCheckFailed: return [CornerLineUpTexts.checkFailed]

        // Task 58.
        case .captureVentOutline:
            return [VentHighlightPlanner.possibleLabel, VentHighlightPlanner.markedLabel, VentHighlightPlanner.dismissLabel]
        case .captureVentBoxHint: return [VentBoxHintText.text]
        case .ventsDismissedDuringScan: return [HVACCandidateText.dismissedSection, HVACAnswerText.bringBack]

        // Task 59.
        case .roomDatasetPictures: return [DatasetFrames.savedLine(count: 12)]

        // Task 62.
        case .roomAnsweredPictures: return [HVACAnsweredPictures.keptLine(count: 12)]

        // Task 69.
        case .releaseNotesWhatsNew: return [ReleaseNotesText.whatsNewTitle, ReleaseNotesText.continueButton]
        case .firstRunPractice: return FirstRunTutorialText.allTexts
        case .reviewAirNotEstimated: return [ReviewAirflowText.roomNotEstimatedLine]
        // Task 66.
        case .ventAirQuestion:
            return [VentAirQuestionText.question] + VentAirAnswer.asked.map(VentAirQuestionText.title) + [VentAirQuestionText.more]
        case .ventsMarkedDuringScan: return [HVACScanMarks.groupTitle(count: 2)]
        case .settingsSharePictures:
            return [PicturesForResearch.rowTitle, PicturesForResearch.rowLine, PicturesForResearch.projectsHeader, PicturesForResearch.noteLine, PicturesForResearch.nothingToShareLine, PicturesForResearch.checkFirstLine, PicturesForResearch.checkSectionTitle, PicturesForResearch.waitingLine(count: 1), PicturesForResearch.waitingLine(count: 5), PicturesForResearch.sizeLine(bytes: 12_000_000), PicturesForResearch.countsLine(pictures: 12, answered: 3)]
        case .settingsVentsMovedIn: return VentMoveText.allTexts
        case .settingsCandidateReasons: return [HVACCandidateReasonsText.title, HVACCandidateReasonsText.none] + HVACCandidateWhy.allReasons
        // Task 81.
        case .settingsSync: return SyncText.allTexts
        case .consentScreen: return ConsentText.allTexts
        case .settingsConsent: return ConsentText.settingsTexts
        // Task b98.
        case .settingsDeviceID: return DeviceIDText.allTexts
        case .roomPictureCheck: return PictureReviewText.allTexts + PictureReviewGroup.Kind.allCases.map(\.title)
        // Task 82.
        case .roomCO2Sensor:
            return [CO2SensorText.noneInRange, CO2SensorText.supportedSensors, CO2SensorText.noReadingYet, CO2SensorText.inRangeValue(co2PPM: 612, sharesReadings: true),
                    CO2SensorText.liveValue(co2PPM: 612, ageSeconds: 130), CO2SensorText.liveValue(co2PPM: nil, ageSeconds: nil)]
        case .roomCO2SensorBluetooth:
            return [CO2SensorText.bluetoothOff, CO2SensorText.bluetoothRefused, CO2SensorText.bluetoothUnavailable, CO2SensorText.openSettings]
        // Task 89.
        case .roomCO2Page:
            let interval = [CO2SessionText.setupNotDone, CO2SessionText.couldNotPlace, CO2SessionText.couldNotPlaceAgain, CO2SessionText.logReminder(afterSeconds: 3 * 24 * 3600, stopsAt: Date(timeIntervalSince1970: 302_400)), CO2SessionText.logWaitingReminder, CO2SessionText.coachNeedsEmptyRoom, CO2SessionText.coachFallUnderWay, CO2SessionText.coachFallNeedsALittleLonger]
            return CO2SessionText.allTexts.filter { !interval.contains($0) }
        case .roomCO2Interval: return [CO2SessionText.setupNotDone]
        case .roomCO2CouldNotPlace: return [CO2SessionText.couldNotPlace, CO2SessionText.couldNotPlaceAgain, CO2SessionText.placeNeedsScan]
        case .roomCO2LogReminder: return [CO2SessionText.logReminder(afterSeconds: 3 * 24 * 3600, stopsAt: Date(timeIntervalSince1970: 302_400)), CO2SessionText.logWaitingReminder]
        case .roomCO2BarelyMoved: return [CO2SessionText.coachNeedsEmptyRoom, CO2SessionText.coachFallUnderWay, CO2SessionText.coachFallNeedsALittleLonger]
        case .roomCO2StopEarly: return CO2StopWarning.allTexts
        case .roomCO2AirExchange: return AirExchangeText.answerExamples
        case .roomCO2AirExchangeNote: return [AirExchangeText.oneSensorNote]
        case .roomCO2RiseAnswer: return [AirExchangeText.riseAnswerLine]
        case .roomCO2FirmAnswer: return [AirExchangeText.firmFooterEmptyRoom, AirExchangeText.firmFooterSomeoneStayed]
        case .roomCO2MorePeople: return [AirExchangeText.morePeopleLine]
        case .roomCO2SensorPlacement: return MonitorPlacementCheck.Advice.allCases.compactMap(AirExchangeText.placementLine)
        case .roomCO2ReadingElsewhere:
            return [CO2SessionText.sensorStillReading(inRooms: ["Room 101"]), CO2SessionText.sensorStillReading(inRooms: ["Room 101", "Room 102"]),
                    CO2SessionText.stopElsewhereAndStartHere(rooms: 1), CO2SessionText.stopElsewhereAndStartHere(rooms: 2), CO2SessionText.chooseWhereItSitsFirst]
        case .annotateSavedMapMayBeOff: return [SavedMapAdvice.line, RoomFirstButtonRule.scanAgainTitle, SavedMapAdvice.scanAsNewRoomTitle]

        // Design A.
        case .projectsWords:
            return [AppWords.projectsTitle, RoomCardFormatter.hvacCount(3), ExportSummaryFormatter.counts(roomCount: 1, samplerCount: 2, hvacCount: 3, photoCount: 0),
                    RoomCardFormatter.rowLine(scanStatus: .complete, samplerCount: 2, ventCount: 3), RoomCardFormatter.rowLine(scanStatus: .notScanned, samplerCount: 0, ventCount: 0)]
                + ProjectScreenText.allTexts
                // Audit CO2UI-17: the New Project form.
                + NewProjectText.allTexts
        case .roomWords:
            return RoomFirstButton.allCases.map(RoomFirstButtonRule.title(of:)) + [RoomFirstButtonRule.candidatesTitle]
                // Task b102, fix round: the room form's door, window and heating choices.
                + RoomMetadataForm.openingChoices.map(RoomMetadataForm.title(for:)) + RoomMetadataForm.hvacChoices.map(RoomMetadataForm.title(for:))
                // Task 99 (audit PRES-12): the form's three questions.
                + [RoomMetadataForm.hvacQuestion, RoomMetadataForm.doorQuestion, RoomMetadataForm.windowQuestion]
        case .annotationWords:
            return [AppWords.cameraScreenTitle, AppWords.ventTool, AppWords.ventsFoundTool, AppWords.notPlacedTitle, AppWords.addVentTitle,
                    AppWords.ventFormTitle, AppWords.ventSection, AppWords.cameraNotAvailable, AppWords.cameraNotAvailable(triedTheSavedMap: true), AppWords.placedNotReadable("the file is damaged."), AppWords.editVentTitle, AppWords.deleteVent, AppWords.notSure,
                    PhotoCategoryChoices.displayName(.hvac), VentFormText.sizeTitle, VentFormText.change, VentFormText.done,
                    VentFormText.notKnown, VentFormText.directionTitle]
                + HVACType.allCases.map(AnnotateSaveFeedback.ventName)
                // Task b106: the photo form's line and the delete question's message.
                + PhotoFormText.allTexts + [ReviewScreenText.deleteMessage]
                + Self.annotationScreenWords
                // Audit ANNO-8: the titles of the camera screen's message, and what a failed save says.
                + [AnnotateMessageTitle.ventMoved, AnnotateMessageTitle.couldNotRead, AnnotateMessageTitle.notSaved, AnnotateMessageTitle.noPhoto,
                   AnnotateSaveFailure.message(for: PersistenceError.writeFailed(file: "The room", reason: "the iPad is full")),
                   AnnotateSaveFailure.message(for: PersistenceError.corruptFile(file: "The room")),
                   AnnotateSaveFailure.message(for: PersistenceError.unsupportedSchemaVersion(found: 9, file: "The room")),
                   // Second review of task 99 (M6): a vent that is gone.
                   AnnotateSaveFailure.message(for: PersistenceError.itemGone("vent"))]
                // Audit ANNO-12: the photo messages and the aim hints the app wrote itself.
                + [AnnotateMarkingTexts.noPhotoCameraOff, AnnotateMarkingTexts.photoNotMade, AnnotateMarkingTexts.aimAtFirstPoint,
                   AnnotateMarkingTexts.aimAtNewPosition, AnnotateMarkingTexts.nothingSavedLine]
                + HVACType.allCases.map(AnnotateMarkingTexts.aimAtVentCenter)
        case .reviewWords:
            return [AppWords.ventsTab, AppWords.ventsCountLabel, AppWords.placedGroup, AppWords.noVentsYet, AppWords.placeVentTitle,
                    ReviewInspectorFormatter.markerLabel(for: .unknown), ReviewLayer.hvac.title, ReviewAirflowText.legend, ReviewAirflowText.showSwitch, ReviewInspectorFormatter.addedLabel,
                    ReviewInspectorFormatter.foundDuringTheScan, ReviewInspectorFormatter.addedByHand]
                + PlacementMethod.allCases.map(ReviewInspectorFormatter.title(for:))
                + HVACType.allCases.map { RoomModelPlacementText.instruction(for: .hvac($0)) }
                + [HVACSurfaceContext.ceiling, .upperWall, .lowerWall, .floor, .unknown].map(ReviewListText.place) + [ReviewListText.wall]
                // Task b102, fix round: one door's or window's choices.
                + SurfaceOpeningState.allCases.map(OpeningStateText.title)
                // Task b106: the texts that were written in the views.
                + ReviewScreenText.allTexts
                + Self.reviewScreenWords
        case .ventListWords:
            return [HVACCandidateText.listTitle(count: 3), HVACCandidateText.othersTitle(count: 4), HVACCandidateText.ventButton,
                    HVACCandidateText.notAVentButton, HVACCandidateText.confirmSheetTitle, HVACCandidateText.noPicture, HVACCandidateText.showInRoom,
                    HVACCandidateText.roomViewTitle, HVACCandidateText.noRoomModel, HVACCandidateText.candidateTitle(2),
                    HVACCandidateText.emptyTitle, HVACCandidateText.emptyMessage,
                    HVACCandidateText.addFeature, HVACCandidateText.addMissedFeature,
                    AppWords.centerOnVent, AppWords.roomModelLabel, AppWords.ventsDrawn, AppWords.chooseInRoomHint, AppWords.pictureLabel(2)]
                + HVACCandidateText.typeChoices.map(\.title)
        case .settingsWords:
            // Design E: the Settings screen, and the switch that moved to Diagnostics.
            return SettingsText.allTexts + [AppWords.findVentsSwitch] + DiagnosticsText.allTexts
        // Design B.
        case .scanCompleteLines:
            return [ScanRules.completionTitle, ScanCompletionText.notesTitle(count: 2),
                    ScanCompletionText.placeButton, ScanCompletionText.laterButton, ScanCompletionVents.keptLabel]
        // Review 2 of task 101 (minor 4).
        case .reviewPlacementSummary: return PlacementGuidanceText.everySummary
        case .reviewPlacementSpotNotes: return PlacementGuidanceText.everySpotNote
        case .roomScreenLines:
            // Audit CO2UI-17: the form's headers. Task 103: no History page, so only the alert's OK from the changes.
            return RoomScreenText.allTexts + RoomChangesText.pageTexts
        case .scanGuidance:
            return [ScanGuidanceText.title] + ScanGuidanceText.lines.map(\.text)
        case .scanPrivacyNote:
            return [ScanPrivacyNote.text]
        // Design E.
        case .exportChoices:
            // Audit CO2UI-17: with the 3D model export screens' words.
            return ExportChoiceText.allTexts + RoomModelExportText.allTexts
        case .alertTitles:
            return AlertTitles.all
        case .projectsStorageNotOpened:
            return [ProjectScreenText.storageNotOpened]
        case .listsLeaveOutUnreadable:
            return [1, 2].flatMap { [ProjectScreenText.unreadableProjectsLine(count: $0), ProjectScreenText.unreadableRoomsLine(count: $0)] }.compactMap { $0 }
        case .roomNotSentQuestion:
            return [SyncText.roomNotSentQuestion, SyncText.roomChangesNotSentQuestion, SyncText.roomNotSentProjectToo, SyncText.sendRoomButton, SyncText.keepRoomButton, SyncText.sendRoomRow]
        case .roomAnswerNotSaved:
            return [SyncText.roomAnswerNotSaved]
        case .annotateSensorSpotGood:
            return SensorSpotText.goodTexts
        case .annotateSensorSpotMove:
            return SensorSpotText.moveTexts
        // Task 104.
        case .co2GuideGoToSpot:
            return [CO2GuideText.goToSpot]
        case .co2GuideSetOnGreen:
            return [CO2GuideText.setOnGreen]
        case .co2GuideNoTopHere:
            return [CO2GuideText.noTopHere]
        case .co2GuideDirection:
            return CO2GuideText.directionTexts
        case .co2GuideFindingSpot:
            return [CO2GuideText.findingSpot]
        case .co2GuideNoSpot:
            return [CO2GuideText.noSpot]
        case .co2GuideAimAtTheTop:
            return [CO2GuideText.aimAtTheTop]
        case .co2GuideTurnCue:
            return [CO2GuideText.arrowsThisWay, CO2GuideText.spotThisWay] + CO2GuideText.arrowsDirectionTexts
        case .co2GuidePlaced:
            return [CO2GuideText.placed]
        // Task b109.
        case .roomLocation:
            return RoomLocationText.allTexts
        case .roomLocationOff:
            return TurnOnLocationText.allTexts
        // Task b114.
        case .scanPicturesWait:
            return PictureCheckReminder.scanTexts
        case .scanPlaceCO2SensorNow:
            return [CO2ScanEndOffer.buttonTitle, CO2ScanEndOffer.placedLine]
        case .projectPicturesWait:
            return PictureCheckReminder.projectTexts
        // Task 88.
        case .picturesBeingChecked:
            return PictureCheckReadiness.checkingTexts
        case .picturesNotChecked:
            return PictureCheckReadiness.couldNotCheckTexts
        // Task 99.
        case .roomFormIssues:
            return [RoomMetadataIssue.nameRequired, .occupancyNotAWholeNumber].map(RoomMetadataForm.message(for:))
        case .annotateFormIssues:
            return [SamplerFormValidator.message(for: .samplerIDRequired), SamplerFormValidator.message(for: .duplicateSamplerID("AE-104")),
                    MeasurementSession.pointsTooCloseMessage]
        case .reviewPositionIssues:
            return [ReviewPositionForm.issueMessage, ReviewPositionForm.farFromTheRoomMessage]
        }
    }

    /// Task 99 (audit PRES-12): the words of the camera screen that were outside the table: the measuring steps, what a save
    /// says, and the choices of the way a supply blows.
    private static var annotationScreenWords: [String] {
        var steps = MeasurementSession()
        let first = steps.nextPointTitle
        _ = steps.setPoint(.zero)
        let saved: [AnnotateSaveFeedback.Item] = [.sampler(samplerID: "A-01", samplerType: "Apollo"), .sampler(samplerID: "AE-104", samplerType: nil),
                                                   .measurement(meters: 0.612), .referencePoint(label: "Door"), .photo,
                                                   .changes(name: "supply vent"), .deletion(name: "supply vent")]
        return [first, steps.nextPointTitle].compactMap { $0 } + [MeasurementText.distance(0.612)]
            + saved.map(AnnotateSaveFeedback.text(for:)) + HVACType.allCases.map { AnnotateSaveFeedback.text(for: .hvac($0)) }
            + VentDirectionChoice.allCases.map(\.title)
    }

    /// Task 99 (audit PRES-12): the words of Review in 3D that were outside the table: the surfaces to place on and the
    /// airflow legends. The hints while placing are `reviewPlacingHints`.
    private static var reviewScreenWords: [String] {
        PlacementSurface.allCases.map(\.title)
            + [ReviewAirflowText.heading, ReviewAirflowText.notEstimatedLegend, ReviewAirflowText.noLineLegend, ReviewAirflowText.temperatureLegend,
               ReviewAirflowText.detailLabel]
            + AirflowDetail.allCases.map(ReviewAirflowText.detailTitle)
    }

    /// The rows of the system status in their worst states and in the states between.
    private static var statusRows: [SystemStatusRow] {
        func rows(camera: CameraPermissionState, freeBytes: Int64?, lidar: Bool, storage: StorageWritableState) -> [SystemStatusRow] {
            SystemStatusEvaluator.evaluate(SystemStatusInput(
                isLiDARSupported: lidar, cameraPermission: camera, sceneReconstructionSupported: lidar, freeBytes: freeBytes,
                storageWritable: storage, storageWarning: nil, automaticHVACEnabled: false, airflowEnabled: false
            ))
        }
        let low = (SystemStatusConstants.lowStorageWarningBytes + SystemStatusConstants.criticalStorageBytes) / 2
        return rows(camera: .denied, freeBytes: 1_000, lidar: false, storage: .notWritable)
            + rows(camera: .restricted, freeBytes: nil, lidar: true, storage: .writable)
            + rows(camera: .notDetermined, freeBytes: low, lidar: true, storage: .writable)
    }
}

// MARK: - The kinds of what single screens show

public extension ScanCaptureAdvice {
    /// What the capture screen says now, with its kind. Only a place that is lost is
    /// urgent: nothing is captured until the iPad has found it again. Everything else is a
    /// hint that the user acts on while they scan.
    static func notice(for problems: [ScanCaptureProblem]) -> (text: String, kind: MessageKind)? {
        guard let text = warning(for: problems) else { return nil }
        return (text, problems.first == .positionLost ? AppMessage.capturePlaceLost.kind : AppMessage.captureHardlySeen.kind)
    }
}

public extension ScanCompletionNotice {
    /// A notice of the check is calm also when the finding is serious: the scan is saved, going
    /// on is possible, and the user decides. Without a result nothing can be placed.
    var messageKind: MessageKind {
        switch kind {
        case .choiceError:
            return AppMessage.scanChoiceNotSaved.kind
        case .alignment:
            return text == ScanRules.alignmentMissingMessage ? AppMessage.scanResultMissing.kind : AppMessage.scanSeriousFinding.kind
        case .warning:
            return .mustAct
        case .note:
            return .information
        }
    }
}

public extension ExportChecklistRowStyle {
    /// Nil for a check that passed and has nothing to say.
    var messageKind: MessageKind? {
        switch self {
        case .passed: return nil
        case .failed: return AppMessage.exportCheckFailed.kind
        case .note: return AppMessage.exportRoomsLeftOut.kind
        }
    }
}

public extension SystemStatusRow {
    /// Nil for a row that is fine. Low storage is what the user would want to know before they
    /// scans. A camera that was not asked for yet is asked for by the app itself.
    var messageKind: MessageKind? {
        switch level {
        case .ok: return nil
        case .critical: return AppMessage.statusCritical.kind
        case .warning: return id == "storageAvailable" ? AppMessage.statusLowStorage.kind : AppMessage.statusCameraNotAskedYet.kind
        }
    }
}
