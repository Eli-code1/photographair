import XCTest
@testable import IndoorAirMapperCore

/// Build 83: lines the UI suite pinned word for word while no package test did. The words are the
/// package's to decide, so they are pinned here as well; the UI tests still check that each line
/// shows on its screen.
final class ScreenLinesPinnedTests: XCTestCase {
    /// ScanCompleteSmallFindingsUITests: the completion screen of a scan with a weak map.
    func testTheWeakMapLineOfTheCompletionScreen() {
        XCTAssertEqual(WorldMapCaptureHint.completionText, "Look around the room for a moment so the iPad can find it again later.")
        XCTAssertEqual(WorldMapCaptureHint.completionLine(kept: .limited, frameIsHeld: true), "Look around the room for a moment so the iPad can find it again later.")
    }

    /// CO2DesignShotsUITests: the running page while the iPad is away, and a reading whose log is gone.
    func testTheCO2LinesAboutTheSensorsLog() {
        XCTAssertEqual(CO2SessionText.runningAway, "The sensor keeps reading while you're away: the chart fills in when you're back near it.")
        XCTAssertEqual(CO2SessionText.logGone, "The sensor no longer holds this reading's minutes.")
    }

    /// CalmMessagesUITests: the export check list's note about a scan checked by an older rule.
    func testTheExportNoteAboutAnOlderAlignmentRule() {
        XCTAssertEqual(ExportCheckNames.alignmentCheckedByOlderRule, "Scan alignment checked by an older rule")
    }

    /// HVACCandidateUITests: the warning over the possible vents of a scan that may not line up.
    func testTheVentListWarningAboutAlignment() {
        XCTAssertEqual(HVACCandidateText.alignmentWarning, "The room model may not line up with the camera view, so the possible vents from this scan may sit in the wrong place.")
    }

    /// HVACSeenCandidateUITests: the line once the app's picture and size were taken.
    func testTheSeenCandidateLineOnceUsed() {
        XCTAssertEqual(HVACSeenCandidateText.used, "The app's picture and size are used.")
    }

    /// ReviewPlanPlacingUITests: a tap outside the walls in the 3D review.
    func testTheLineForATapOutsideTheWalls() {
        XCTAssertEqual(PlacementTargetMiss.outsideTheWalls.message, "That spot is outside the walls. Tap inside the room.")
    }

    /// SettingsUITests: the privacy footer of Settings when nothing is sent.
    func testTheSettingsPrivacyFooterWhenNothingIsSent() {
        XCTAssertEqual(SettingsText.privacyFooterNotSending, "Nothing goes to the lab from this iPad. Rooms and pictures stay here unless you export or share them.")
    }
}
