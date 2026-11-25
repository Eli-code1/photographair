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

    func testTheHistoryPageWords() {
        XCTAssertEqual(RoomChangesText.addChangeTitle, "Add a Change")
        XCTAssertEqual(RoomChangesText.whatChangedLabel, "What changed")
        XCTAssertEqual(RoomChangesText.newStateLabel, "New state")
        XCTAssertEqual(RoomChangesText.whenLabel, "When")
        XCTAssertEqual(RoomChangesText.noteHeader, "Note")
        XCTAssertEqual(RoomChangesText.optionalPlaceholder, "Optional")
        XCTAssertEqual(RoomChangesText.cancelButton, "Cancel")
        XCTAssertEqual(RoomChangesText.saveButton, "Save")
        XCTAssertEqual(RoomChangesText.entryTitle, "Change")
        XCTAssertEqual(RoomChangesText.closeButton, "Close")
        XCTAssertEqual(RoomChangesText.notePlaceholder, "Note")
        XCTAssertEqual(RoomChangesText.addNoteButton, "Add Note")
        XCTAssertEqual(RoomChangesText.addNoteSection, "Add a note")
        XCTAssertEqual(RoomChangesText.reallyWasLabel, "It was really")
        XCTAssertEqual(RoomChangesText.whyPlaceholder, "Why (optional)")
        XCTAssertEqual(RoomChangesText.saveCorrectionButton, "Save Correction")
        XCTAssertEqual(RoomChangesText.okButton, "OK")
        for text in [RoomChangesText.addChangeTitle, RoomChangesText.whatChangedLabel, RoomChangesText.newStateLabel, RoomChangesText.whenLabel,
                     RoomChangesText.optionalPlaceholder, RoomChangesText.entryTitle, RoomChangesText.addNoteButton, RoomChangesText.addNoteSection,
                     RoomChangesText.reallyWasLabel, RoomChangesText.whyPlaceholder, RoomChangesText.saveCorrectionButton] {
            XCTAssertTrue(RoomChangesText.allTexts.contains(text), text)
        }
    }
}
