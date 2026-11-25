import XCTest
@testable import IndoorAirMapperCore

/// Audit CO2UI-17: the labels and titles that were typed in the views (New Project, the 3D model export, the first run
/// practice, the "Exporting" line, the room form's headers, the History page's correction) come from the package's
/// text tables, so the word checks read them. Each text is the one the screen showed before.
final class ViewLabelTextTests: XCTestCase {
    func testTheNewProjectScreenWords() {
        XCTAssertEqual(NewProjectText.title, "New Project")
        XCTAssertEqual(NewProjectText.nameHeader, "Name")
        XCTAssertEqual(NewProjectText.namePlaceholder, "Project name")
        XCTAssertEqual(NewProjectText.nameFooter, "Required.")
        XCTAssertEqual(NewProjectText.detailsHeader, "Details")
        XCTAssertEqual(NewProjectText.sitePlaceholder, "Building or site")
        XCTAssertEqual(NewProjectText.dateHeader, "Date")
        XCTAssertEqual(NewProjectText.dateHint, "Shows the calendar")
        XCTAssertEqual(NewProjectText.notesHeader, "Notes")
        XCTAssertEqual(NewProjectText.cancelButton, "Cancel")
        XCTAssertEqual(NewProjectText.createButton, "Create")
        XCTAssertEqual(NewProjectText.okButton, "OK")
        for text in NewProjectText.allTexts {
            XCTAssertTrue(AppMessage.projectsWords.texts.contains(text), text)
        }
    }

    func testThe3DModelExportWords() {
        XCTAssertEqual(RoomModelExportText.roomOnlyTitle, "3D Models")
        XCTAssertEqual(RoomModelExportText.annotatedTitle, "3D Models With Samplers")
        XCTAssertEqual(RoomModelExportText.preparing, "Getting the 3D models ready")
        XCTAssertEqual(RoomModelExportText.tryAgain, "Try Again")
        XCTAssertEqual(RoomModelExportText.shareButton(fileCount: 1), "Share 3D Model")
        XCTAssertEqual(RoomModelExportText.shareButton(fileCount: 2), "Share All 3D Models")
        XCTAssertEqual(RoomModelExportText.filesHeader, "Files")
        XCTAssertEqual(RoomModelExportText.fileLine(roomName: "Lab B", size: "2 KB"), "Lab B, 2 KB")
        XCTAssertEqual(RoomModelExportText.shareFileLabel(fileName: "Lab-B.usdz"), "Share Lab-B.usdz")
        XCTAssertEqual(RoomModelExportText.noModelHeader, "No 3D model yet")
        for text in RoomModelExportText.allTexts {
            XCTAssertTrue(AppMessage.exportChoices.texts.contains(text), text)
        }
    }

    func testTheExportingLine() {
        XCTAssertEqual(ExportChoiceText.exporting, "Exporting\u{2026}")
        XCTAssertTrue(AppMessage.exportChoices.texts.contains(ExportChoiceText.exporting))
        XCTAssertEqual(ExportChoiceText.okButton, "OK")
    }

    func testTheFirstRunPracticeWords() {
        XCTAssertEqual(FirstRunTutorialText.finishRoomButton, "Finish Room")
        XCTAssertEqual(FirstRunTutorialText.continueButton, "Continue")
        XCTAssertEqual(FirstRunTutorialText.doneButton, "Done")
        XCTAssertEqual(FirstRunTutorialText.skipButton, "Skip")
        XCTAssertEqual(FirstRunTutorialText.backButton, "Back")
        XCTAssertEqual(FirstRunTutorialText.surfaces, ["Walls", "Floor", "Ceiling"])
        XCTAssertEqual(FirstRunTutorialText.ventAnswers, ["Air comes out", "Air goes in", "Not Sure", "Not a Vent"])
        XCTAssertEqual(FirstRunTutorialText.samplePictures, ["Empty wall", "Name badge"])
        XCTAssertEqual(FirstRunTutorialText.progressLabel, "Practice progress")
        XCTAssertEqual(FirstRunTutorialText.progressValue(step: 2, of: 3), "2 of 3")
        for text in FirstRunTutorialText.allTexts {
            XCTAssertTrue(AppMessage.firstRunPractice.texts.contains(text), text)
        }
        for text in FirstRunTutorialText.surfaces + FirstRunTutorialText.ventAnswers + FirstRunTutorialText.samplePictures {
            XCTAssertTrue(FirstRunTutorialText.allTexts.contains(text), text)
        }
    }

    func testTheRoomFormHeaders() {
        XCTAssertEqual(RoomScreenText.roomHeader, "Room")
        XCTAssertEqual(RoomScreenText.conditionsHeader, "Conditions")
        XCTAssertEqual(RoomScreenText.occupancyHeader, "Occupancy")
        XCTAssertEqual(RoomScreenText.occupancyLabel, "People usually in the room")
        XCTAssertEqual(RoomScreenText.occupancyPlaceholder, "10")
        XCTAssertEqual(RoomScreenText.notesHeader, "Notes")
        XCTAssertEqual(RoomScreenText.okButton, "OK")
        for text in [RoomScreenText.roomHeader, RoomScreenText.conditionsHeader, RoomScreenText.occupancyHeader, RoomScreenText.occupancyLabel] {
            XCTAssertTrue(AppMessage.roomScreenLines.texts.contains(text), text)
            XCTAssertTrue(RoomScreenText.allTexts.contains(text), text)
        }
    }

    func testTheChangesWords() {
        // Task 103: no History page or sheets on the screens; the answer for all doors or windows keeps its error and OK.
        XCTAssertEqual(RoomChangesText.notSaved, "Try again to save this change: the iPad couldn't save it just now.")
        XCTAssertEqual(RoomChangesText.okButton, "OK")
        XCTAssertEqual(RoomChangesText.allTexts, [RoomChangesText.notSaved, RoomChangesText.okButton])
    }
}
