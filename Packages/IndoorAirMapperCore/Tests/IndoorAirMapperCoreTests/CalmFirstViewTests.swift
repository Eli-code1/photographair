import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 35: what each screen's first view shows. The rest is one tap away, never removed.
final class CalmFirstViewTests: XCTestCase {
    private let date = PlacementTestRooms.date

    // MARK: A headline and "More"

    func testOneHeadlineAndTheRestUnderMore() {
        XCTAssertNil(CalmFirstView.headlineAndMore([]).headline)
        let one = CalmFirstView.headlineAndMore(["Check the position."])
        XCTAssertEqual(one.headline, "Check the position.")
        XCTAssertEqual(one.more, [])
        let three = CalmFirstView.headlineAndMore(["A", "B", "C"])
        XCTAssertEqual(three.headline, "A")
        XCTAssertEqual(three.more, ["B", "C"])
    }

    // MARK: Export check list

    func testTheCheckListSaysOneLineAndOpensByItselfOnlyWhenACheckFailed() {
        let passed = [ExportCheck(name: "Room 1 saved", passed: true), ExportCheck(name: "Room 1 model", passed: true)]
        XCTAssertEqual(ExportChecklistSummary.headline(for: passed), "All checks passed")
        XCTAssertFalse(ExportChecklistSummary.opensByItself(passed))
        let oneFailed = passed + [ExportCheck(name: "Room 2 model", passed: false)]
        XCTAssertEqual(ExportChecklistSummary.headline(for: oneFailed), "1 check failed")
        XCTAssertTrue(ExportChecklistSummary.opensByItself(oneFailed))
        let twoFailed = oneFailed + [ExportCheck(name: "Room 3 model", passed: false)]
        XCTAssertEqual(ExportChecklistSummary.headline(for: twoFailed), "2 checks failed")
        let warning = passed + [ExportCheck(name: ExportCheckNames.warnings.sorted().first ?? "", passed: true)]
        XCTAssertEqual(ExportChecklistSummary.headline(for: warning), "All checks passed, 1 warning")
        XCTAssertFalse(ExportChecklistSummary.opensByItself(warning))
    }

    // MARK: Suggestion rows

    func testASuggestionHasOneShortLine() {
        let bundle = DemoClassroom.make(now: date)
        let result = PlacementGuidanceAdvisor.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations, samplerKind: "Apollo", now: date)
        for suggestion in result.suggestions {
            let line = suggestion.shortLine
            XCTAssertFalse(line.isEmpty)
            XCTAssertLessThanOrEqual(line.count, 80, line)
            XCTAssertTrue(line.hasSuffix("."), line)
            XCTAssertTrue(suggestion.sentence.hasPrefix(String(line.dropLast())), "\(line) comes from \(suggestion.sentence)")
            XCTAssertNil(line.range(of: #"\d\.$"#, options: .regularExpression), "A number is never cut at its decimal point: \(line)")
            XCTAssertTrue(line.contains(" m ") || !suggestion.sentence.contains(" m "), "The first fact keeps its unit: \(line)")
        }
    }

    func testTheShortLineKeepsDecimals() {
        var suggestion = DemoClassroom.make(now: date).bundleSuggestion
        suggestion.sentence = "At breathing height, 3.5 m from the supply vent and out of its air stream, on the return side, 2.4 m from the return."
        XCTAssertEqual(suggestion.shortLine, "At breathing height, 3.5 m from the supply vent and out of its air stream.")
    }

    func testTheShortLineOfABestAvailableSpotNamesItsWeakness() {
        var suggestion = DemoClassroom.make(now: date).bundleSuggestion
        suggestion.sentence = "Weak on breathing height and walls and corners. At breathing height, 3.5 m from the supply vent."
        XCTAssertEqual(suggestion.shortLine, "Weak on breathing height and walls and corners.")
    }

    func testTheFixedNoteHasAOneLineForm() {
        XCTAssertEqual(PlacementGuidanceAdvisor.shortNote, "A suggestion, not a measurement. You decide.")
    }

    // MARK: Sampler inspector

    private func sampler(_ type: String, at position: SIMD3<Float>) throws -> SamplerAnnotation {
        SamplerAnnotation(samplerID: "AE-9", samplerType: type, transform: try SpatialTransform(translation: position), notes: "near the door",
                          createdAt: date, updatedAt: date,
                          provenance: AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false))
    }

    func testTheSamplerInspectorShowsFourThingsFirstAndTheRestInDetails() throws {
        let geometry = DemoClassroom.make(now: date).geometry
        let onTable = try sampler("AerosolSense", at: SIMD3(0.2, 0.75 + 0.368, 0))
        let metrics = DerivedMetrics.samplerMetrics(for: onTable, annotations: RoomAnnotations(roomID: UUID()), geometry: geometry)
        let plan = SamplerDrawingPlanner.plan(for: onTable, geometry: geometry)
        let first = ReviewInspectorFormatter.samplerFirstRows(onTable, metrics: metrics, plan: plan)
        XCTAssertEqual(first.map(\.label), ["Type", "Height above floor", "Stands"])
        XCTAssertEqual(first.last?.value, "On the Table")
        let details = ReviewInspectorFormatter.samplerDetailRows(onTable, metrics: metrics, plan: plan)
        let all = ReviewInspectorFormatter.samplerRows(onTable, metrics: metrics) + (plan.map { SamplerDrawingPlanner.rows(for: $0) } ?? [])
        for row in all where !first.contains(row) {
            XCTAssertTrue(details.contains(row), "\(row.label) is still one tap away")
        }
        XCTAssertFalse(details.contains { $0.label == "Type" || $0.label == "Height above floor" })

        let tripod = try sampler("Apollo", at: SIMD3(2.5, 1.2, 1.5))
        XCTAssertEqual(ReviewInspectorFormatter.samplerFirstRows(tripod, metrics: metrics, plan: SamplerDrawingPlanner.plan(for: tripod, geometry: geometry)).last?.value, "On a tripod on the floor")
        let raised = try sampler("AerosolSense", at: SIMD3(2.5, 1.2, 1.5))
        XCTAssertEqual(ReviewInspectorFormatter.samplerFirstRows(raised, metrics: metrics, plan: SamplerDrawingPlanner.plan(for: raised, geometry: geometry)).last?.value, "Above the floor, set it down with Move")
    }

    // MARK: Room tab and vent inspector

    func testTheRoomTabSaysItsSizeInOneLine() throws {
        let dimensions = try XCTUnwrap(DemoClassroom.make(now: date).geometry.dimensions)
        XCTAssertEqual(ReviewInspectorFormatter.roomSizeLine(dimensions, locale: Locale(identifier: "en_US")), "8.00 m × 6.00 m, 3.00 m high")
    }

    func testTheVentInspectorShowsTypeSizeAndPatternFirst() throws {
        let hvac = try XCTUnwrap(DemoClassroom.make(now: date).annotations.hvac.first { $0.type == .supply })
        let first = ReviewInspectorFormatter.hvacFirstRows(hvac)
        XCTAssertEqual(first.map(\.label), ["Type", "Size", "Discharge pattern"])
        let details = ReviewInspectorFormatter.hvacDetailRows(hvac)
        for row in ReviewInspectorFormatter.hvacRows(hvac) where !first.contains(row) {
            XCTAssertTrue(details.contains(row), row.label)
        }
    }
}

private extension DemoProjectBundle {
    var bundleSuggestion: PlacementGuidanceSuggestion {
        // Any real suggestion of the demo room, to change its sentence in the test.
        PlacementGuidanceAdvisor.advise(roomID: room.id, geometry: geometry, annotations: annotations, samplerKind: "Apollo", now: PlacementTestRooms.date).suggestions[0]
    }
}
