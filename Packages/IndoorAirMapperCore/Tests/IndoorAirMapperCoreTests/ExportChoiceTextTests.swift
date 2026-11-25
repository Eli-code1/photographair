import XCTest
@testable import IndoorAirMapperCore

/// Design batch E, point 2 (review D, rank 13): the three exports as one list of three choices,
/// and "Checked" in place of "Validation".
final class ExportChoiceTextTests: XCTestCase {
    func testTheThreeExportsAreThreeRowsOfOneList() {
        XCTAssertEqual(ExportChoice.allCases, [.projectFiles, .modelsOnly, .modelsWithPlacements])
        XCTAssertEqual(ExportChoice.allCases.map(ExportChoiceText.title(of:)), ["Project Files", "3D Models Only", "3D Models With Samplers and Vents"])
        XCTAssertEqual(ExportChoice.allCases.map(ExportChoiceText.subtitle(of:)), [
            "Everything, as one ZIP file for the researchers",
            "One .usdz file per room, the room only",
            "One .usdz file per room, with what was placed",
        ])
        XCTAssertEqual(ExportChoiceText.screenTitle, "Export")
    }

    func testTheSummaryNamesTheProject() {
        let counts = ExportSummaryFormatter.counts(roomCount: 1, samplerCount: 2, hvacCount: 3, photoCount: 0)
        XCTAssertEqual(ExportChoiceText.summary(projectName: "Demo Classroom", counts: counts), "Demo Classroom: 1 room, 2 samplers, 3 vents, 0 pictures")
        XCTAssertEqual(ExportChoiceText.summary(projectName: nil, counts: counts), "1 room, 2 samplers, 3 vents, 0 pictures")
    }

    func testAPassedExportSaysChecked() {
        let passed = ExportCheck(name: "manifest.json parses", passed: true, detail: nil)
        let note = ExportCheck(name: ExportCheckNames.roomsSkipped, passed: true, detail: "Hallway")
        XCTAssertEqual(ExportChecklistSummary.headline(for: [passed]), "Checked")
        XCTAssertEqual(ExportChecklistSummary.headline(for: [passed, note]), "Checked, 1 note")
        let failed = ExportCheck(name: "manifest.json parses", passed: false, detail: "manifest.json failed validation.")
        XCTAssertEqual(ExportChecklistSummary.headline(for: [passed, failed]), "1 check failed")
    }

    func testTheTableReadsTheExportChoices() {
        XCTAssertEqual(AppMessage.exportChoices.place, .export)
        XCTAssertEqual(AppMessage.exportChoices.texts, ExportChoiceText.allTexts + RoomModelExportText.allTexts)
    }
}
