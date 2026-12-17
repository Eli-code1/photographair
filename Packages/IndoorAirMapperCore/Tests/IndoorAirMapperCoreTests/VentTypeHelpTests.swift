import XCTest
@testable import IndoorAirMapperCore

final class VentTypeHelpTests: XCTestCase {
    private var allTexts: [String] {
        VentTypeHelp.entries.flatMap { [$0.title, $0.whatItDoes, $0.whatYouCanCheck] }
            + [VentTypeHelp.buttonTitle, VentTypeHelp.sheetTitle, VentTypeHelp.intro, VentTypeHelp.tissueTest,
               VentTypeHelp.returnOrExhaust, VentTypeHelp.systemOff, VentTypeHelp.notSure]
    }

    func testEveryHVACTypeHasOneHelpEntryInPickerOrder() {
        XCTAssertEqual(VentTypeHelp.entries.map(\.type), HVACType.allCases)
        for type in HVACType.allCases {
            let entry = VentTypeHelp.entry(for: type)
            XCTAssertFalse(entry.whatItDoes.isEmpty)
            XCTAssertFalse(entry.whatYouCanCheck.isEmpty)
            XCTAssertEqual(entry.title, VentSuggestionText.typeTitle(type))
        }
    }

    func testAirDirectionOfEachDrawing() {
        XCTAssertEqual(VentTypeHelp.entry(for: .supply).airDirection, .outOfGrille)
        XCTAssertEqual(VentTypeHelp.entry(for: .returnAir).airDirection, .intoGrille)
        XCTAssertEqual(VentTypeHelp.entry(for: .exhaust).airDirection, .intoGrilleAndOutside)
        XCTAssertEqual(VentTypeHelp.entry(for: .unknown).airDirection, .notKnown)
    }

    func testNoEmDashAndNoFlowNumbers() {
        for text in allTexts {
            XCTAssertFalse(text.contains("—"), text)
            XCTAssertNil(text.range(of: #"(?i)\d+([.,]\d+)?\s*(m/s|cfm|ach|l/s|fpm|m³/h|m3/h|ft/min|%)"#, options: .regularExpression), text)
        }
    }

    func testNoSamplerPlacementGuidance() {
        for text in allTexts { XCTAssertFalse(text.lowercased().contains("sampler"), text) }
    }

    func testRequiredFactsArePresent() {
        XCTAssertTrue(VentTypeHelp.entry(for: .supply).whatYouCanCheck.contains("blown away"))
        XCTAssertTrue(VentTypeHelp.entry(for: .returnAir).whatYouCanCheck.contains("pulled toward"))
        XCTAssertTrue(VentTypeHelp.entry(for: .exhaust).whatItDoes.contains("out of the building"))
        XCTAssertTrue(VentTypeHelp.returnOrExhaust.contains("facilities staff"))
        XCTAssertTrue(VentTypeHelp.returnOrExhaust.contains("mechanical drawings"))
        XCTAssertTrue(VentTypeHelp.systemOff.contains(VentTypeHelp.roomRunningQuestion))
        XCTAssertTrue(VentTypeHelp.notSure.contains("change the type later"))
    }

    // MARK: Suggested because

    func testBecauseLineListsMeasuredFeaturesInWords() throws {
        let features = VentFeatureSummary(surfaceContext: .ceiling, widthMeters: 0.6, heightMeters: 0.6, grilleScore: 0.8)
        let line = try XCTUnwrap(VentSuggestionText.suggestedBecause(features))
        XCTAssertEqual(line, "Suggested because: on the ceiling, roughly square, medium sized, strong grille-like stripes")
    }

    func testBecauseLineMentionsWhatVisionSawAndNearbyVents() throws {
        let features = VentFeatureSummary(
            surfaceContext: .lowerWall, widthMeters: 1.2, heightMeters: 0.9, grilleScore: 0.1,
            imageLabels: [.init(name: "window", strength: .strong), .init(name: "sky", strength: .weak)],
            recognizedText: ["EXIT"], otherVents: [.init(type: .supply, distanceMeters: 2)]
        )
        let line = try XCTUnwrap(VentSuggestionText.suggestedBecause(features))
        XCTAssertTrue(line.contains("on the lower part of a wall"), line)
        XCTAssertTrue(line.contains("large"), line)
        XCTAssertTrue(line.contains("weak grille-like stripes"), line)
        XCTAssertTrue(line.contains("looks like a window"), line)
        XCTAssertFalse(line.contains("sky"), "weak labels are not evidence")
        XCTAssertTrue(line.contains("the text \"EXIT\""), line)
        XCTAssertTrue(line.contains("a supply vent saved nearby"), line)
        XCTAssertNil(line.range(of: #"\d"#, options: .regularExpression), line)
    }

    func testBecauseLineIsNilWhenNothingWasMeasured() {
        XCTAssertNil(VentSuggestionText.suggestedBecause(VentFeatureSummary(surfaceContext: .unknown)))
    }

    func testNoSuggestionText() {
        XCTAssertEqual(VentSuggestionText.noSuggestion, "No suggestion for this one")
    }
}
