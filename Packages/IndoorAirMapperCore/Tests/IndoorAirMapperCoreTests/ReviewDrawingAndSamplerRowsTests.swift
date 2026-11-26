import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task b108 (the owner, 2026-11-18): quieter sampler rows (one intake height, what it stands on,
/// no placement or facing history), no key under the doors and windows, and a closed window that
/// looks closed at a glance.
final class ReviewDrawingAndSamplerRowsTests: XCTestCase {
    private let enUS = Locale(identifier: "en_US")
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    private let depth: Float = 0.05

    private func sampler(_ type: String, at position: SIMD3<Float>, facing: SamplerFacingSource? = nil, suggested: Bool = false) throws -> SamplerAnnotation {
        let bundle = DemoClassroom.make(now: date)
        var provenance = AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false, facing: facing)
        if suggested {
            let result = PlacementGuidanceAdvisor.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations, samplerKind: type, now: date)
            let suggestion = try XCTUnwrap(result.suggestions.first)
            provenance = PlacementGuidanceAdvisor.provenance(accepting: suggestion, from: result)
            provenance.facing = facing
        }
        return SamplerAnnotation(samplerID: "S-9", samplerType: type, transform: try SpatialTransform(translation: position), notes: "by the window",
                                 createdAt: date, updatedAt: date, provenance: provenance)
    }

    private func allRows(_ sampler: SamplerAnnotation) -> (first: [ReviewInspectorRow], details: [ReviewInspectorRow]) {
        let geometry = DemoClassroom.make(now: date).geometry
        let metrics = DerivedMetrics.samplerMetrics(for: sampler, annotations: RoomAnnotations(roomID: UUID()), geometry: geometry)
        let plan = SamplerDrawingPlanner.plan(for: sampler, geometry: geometry)
        return (ReviewInspectorFormatter.samplerFirstRows(sampler, metrics: metrics, plan: plan, locale: enUS),
                ReviewInspectorFormatter.samplerDetailRows(sampler, metrics: metrics, plan: plan, locale: enUS))
    }

    // MARK: Sampler rows

    func testNoPlacementOrFacingHistoryOnAnySamplerRow() throws {
        for facing in [SamplerFacingSource.suggested, .suggestedThenTurnedByUser, .setByUser] {
            let suggested = try sampler("Apollo", at: SIMD3(2.5, 1.2, 1.5), facing: facing, suggested: true)
            XCTAssertNotNil(suggested.provenance.suggestion, "the fact stays in the saved provenance")
            let rows = allRows(suggested)
            let every = rows.first + rows.details
            XCTAssertFalse(every.contains { $0.label == "Placement" }, "\(facing): \(every)")
            XCTAssertFalse(every.contains { $0.label == "Facing" }, "\(facing): a set facing has no row: \(every)")
            XCTAssertFalse(every.contains { $0.value.localizedCaseInsensitiveContains("suggest") }, "\(facing): \(every)")
            XCTAssertFalse(every.contains { $0.value.localizedCaseInsensitiveContains("confirmed") }, "\(facing): \(every)")
        }
    }

    func testOneIntakeHeightAndWhatItStandsOnComeFirst() throws {
        // The demo table's top is 0.75 m; an AerosolSense's intake is 0.368 m above its base.
        let onTable = try sampler("AerosolSense", at: SIMD3(0.2, 0.75 + 0.368, 0))
        let rows = allRows(onTable)
        XCTAssertEqual(rows.first.map(\.label), ["Type", "Intake height", "Stands on"])
        XCTAssertEqual(rows.first[1].value, "1.12 m")
        XCTAssertEqual(rows.first[2].value, "Table")
        let every = rows.first + rows.details
        XCTAssertEqual(every.filter { $0.label.localizedCaseInsensitiveContains("height") }.map(\.label), ["Intake height"], "one height row")
        XCTAssertFalse(every.contains { $0.label.localizedCaseInsensitiveContains("as drawn") })
        // No facing was chosen, so the one note the person can act on (Move turns it) stays last.
        XCTAssertEqual(rows.details.map(\.label), ["Sampler ID", "Position", "Nearest supply", "Nearest return", "Nearest wall", "Nearest door", "Notes", "Facing"])
    }

    func testTheIntakeHeightIsTheHeightAsDrawnNotAsMarked() throws {
        // Marked 21 cm under the table top: drawn standing on it, so the intake is where it is drawn.
        let low = try sampler("AerosolSense", at: SIMD3(0.2, 0.75 + 0.368 - 0.21, 0))
        XCTAssertEqual(allRows(low).first.first { $0.label == "Intake height" }?.value, "1.12 m")
    }

    func testStandsOnSaysTheSurfaceAsOneWord() throws {
        XCTAssertEqual(allRows(try sampler("Apollo", at: SIMD3(2.5, 1.2, 1.5))).first.first { $0.label == "Stands on" }?.value, "Tripod")
        XCTAssertEqual(allRows(try sampler("Apollo", at: SIMD3(2.5, 0.05, 1.5))).first.first { $0.label == "Stands on" }?.value, "Floor")
        // Stored above the surface: the drawing note says to set it down; it stands on nothing.
        XCTAssertNil(allRows(try sampler("AerosolSense", at: SIMD3(2.5, 1.2, 1.5))).first.first { $0.label == "Stands on" })
    }

    func testTheListLineUsesTheSameHeightAsTheIntakeHeightRow() throws {
        let geometry = DemoClassroom.make(now: date).geometry
        let low = try sampler("AerosolSense", at: SIMD3(0.2, 0.75 + 0.368 - 0.21, 0))
        let metrics = DerivedMetrics.samplerMetrics(for: low, annotations: RoomAnnotations(roomID: UUID()), geometry: geometry)
        let plan = SamplerDrawingPlanner.plan(for: low, geometry: geometry)
        let row = try XCTUnwrap(allRows(low).first.first { $0.label == "Intake height" })
        XCTAssertEqual(ReviewListText.samplerLine(type: low.samplerType, plan: plan, heightAboveFloorMeters: metrics.heightAboveFloorMeters, locale: enUS),
                       "AerosolSense, on the table, \(row.value)")
    }

    func testASamplerWithoutAModelShowsItsMarkedHeightAsTheIntakeHeight() throws {
        let other = try sampler("Other", at: SIMD3(1, 1.5, 1))
        let metrics = SamplerMetrics(heightAboveFloorMeters: 1.5, nearestVentMeters: nil, nearestSupplyMeters: nil, nearestReturnMeters: nil, nearestWallMeters: nil, nearestDoorMeters: nil)
        let first = ReviewInspectorFormatter.samplerFirstRows(other, metrics: metrics, plan: nil, locale: enUS)
        XCTAssertEqual(first.map(\.label), ["Type", "Intake height"])
        XCTAssertEqual(first.last?.value, "1.50 m")
    }

    // MARK: Doors and windows

    func testEachDoorAndWindowSaysItsOwnStateToVoiceOver() {
        XCTAssertEqual(OpeningStateText.accessibilityLabel(name: "Door 1", state: .open), "Door 1, Open")
        XCTAssertEqual(OpeningStateText.accessibilityLabel(name: "Front Window", state: .partiallyOpen), "Front Window, Partly Open")
        XCTAssertEqual(OpeningStateText.accessibilityLabel(name: "Window 2", state: .unknown), "Window 2, Not Known")
    }

    private func window(_ state: SurfaceOpeningState) throws -> OpeningDrawingPlan {
        let room = try OpeningTestRooms.classroom()
        let surface = try XCTUnwrap(OpeningTestRooms.surface(OpeningTestRooms.eastWindowID, in: room))
        return OpeningDrawing.plan(surface: surface, geometry: room, state: state, details: nil, depth: depth)
    }

    private func glass(_ plan: OpeningDrawingPlan) throws -> FurniturePart {
        try XCTUnwrap(plan.parts.first { $0.name == "glass" })
    }

    /// Task b111 (the owner: "Windows will likely be all sealed or kinda open ... probably not just huge holes in
    /// the wall"): every window shows the same soft blue glass. Closed, one pane lies flat in the wall. Task 106 (the
    /// owner: "focus on US windows"): open and partly open, the lower sash is raised in front of the upper one, open
    /// more, partly open less, so an open window never reads as a hole.
    func testEveryWindowShowsItsGlassAndAnOpenOneHasItsLowerSashRaised() throws {
        for state in [SurfaceOpeningState.closed, .doesNotOpen, .unknown] {
            let closed = try window(state)
            XCTAssertEqual(try glass(closed).material, .closedPane, "\(state)")
            XCTAssertEqual(closed.openGapShare, 0, "\(state)")
            XCTAssertTrue(closed.drawnDescription.contains("glass=filled"), closed.drawnDescription)
        }
        for state in [SurfaceOpeningState.open, .partiallyOpen] {
            let open = try window(state)
            for name in ["upperGlass", "lowerGlass"] {
                XCTAssertEqual(try XCTUnwrap(open.parts.first { $0.name == name }).material, .closedPane, "\(state) \(name): the same soft blue")
            }
            XCTAssertGreaterThan(open.openGapShare, 0, "\(state)")
            XCTAssertTrue(open.drawnDescription.contains("glass=filled"), open.drawnDescription)
        }
        XCTAssertGreaterThan(try window(.open).openGapShare, try window(.partiallyOpen).openGapShare, "open more, partly open less")
        XCTAssertEqual(try window(.closed).drawnDescription, "closed gap=0 glass=filled plate=Window")
        XCTAssertEqual(try window(.open).drawnDescription, "open gap=50 glass=filled plate=Window")
        XCTAssertEqual(try window(.partiallyOpen).drawnDescription, "partiallyOpen gap=20 glass=filled plate=Window")
    }

    /// Each sash's glass is as wide as the closed pane and as thick as it is, give or take, so it reads as the same glass.
    func testTheSashGlassIsLikeTheClosedPane() throws {
        let closed = try glass(try window(.closed))
        guard case let .box(closedSize, _) = closed.shape else { return XCTFail("a box") }
        for state in [SurfaceOpeningState.open, .partiallyOpen] {
            for name in ["upperGlass", "lowerGlass"] {
                let part = try XCTUnwrap(try window(state).parts.first { $0.name == name })
                guard case let .box(size, _) = part.shape else { return XCTFail("a box") }
                XCTAssertEqual(size.x, closedSize.x, accuracy: 1e-5, "\(state) \(name): as wide")
                XCTAssertEqual(size.y, closedSize.y / 2, accuracy: 1e-5, "\(state) \(name): half as tall")
                XCTAssertEqual(size.z, closedSize.z, accuracy: 0.01, "\(state) \(name)")
                XCTAssertEqual(part.material, closed.material, "\(state) \(name)")
            }
        }
    }

    func testTheClosedPaneIsASoftBlueThatShowsAtAGlance() throws {
        let rgb = try XCTUnwrap(ColorHex.rgb(FurnitureMaterial.closedPane.colorHex))
        XCTAssertGreaterThan(rgb.z, rgb.x, "blue")
        XCTAssertGreaterThan(rgb.z, rgb.y, "blue")
        XCTAssertGreaterThanOrEqual(FurnitureMaterial.closedPane.opacity, 0.8, "filled, not see-through like open glass")
        XCTAssertLessThan(FurnitureMaterial.glass.opacity, FurnitureMaterial.closedPane.opacity)
    }

    /// The first screenshots showed no blue at all: the 1 cm glass sat inside the 2 cm wall of the
    /// review. The filled pane stands out of the wall on both faces, under the bars.
    func testTheFilledPaneStandsOutOfTheWallButStaysUnderTheBars() throws {
        func thickness(_ part: FurniturePart) -> Float {
            if case let .box(size, _) = part.shape { return size.z }
            return 0
        }
        let closed = try window(.closed)
        let pane = thickness(try glass(closed))
        let bar = thickness(try XCTUnwrap(closed.parts.first { $0.name == "barVertical" }))
        let reviewWall: Float = 0.02
        XCTAssertGreaterThan(pane, reviewWall, "shows on both faces of the wall")
        XCTAssertLessThan(pane, bar, "the bars stay on top")
        XCTAssertGreaterThan(pane, thickness(try XCTUnwrap(FurnitureDesigner.openingParts(kind: .window, width: 1.5, height: 1.2, depth: depth).first { $0.name == "glass" })), "thicker than the clear glass")
    }

    func testOnlyTheWindowPaneChangesADoorIsAsBefore() throws {
        let room = try OpeningTestRooms.classroom()
        let door = try XCTUnwrap(OpeningTestRooms.surface(OpeningTestRooms.southDoorID, in: room))
        let closedDoor = OpeningDrawing.plan(surface: door, geometry: room, state: .closed, details: nil, depth: depth)
        XCTAssertFalse(closedDoor.parts.contains { $0.material == .closedPane })
        XCTAssertFalse(closedDoor.drawnDescription.contains("glass="), closedDoor.drawnDescription)
        let closed = try window(.closed)
        let frame = FurnitureDesigner.openingParts(kind: .window, width: 1.5, height: 1.2, depth: depth)
        XCTAssertEqual(closed.parts.map(\.name), frame.map(\.name))
        XCTAssertEqual(closed.parts.map(\.position), frame.map(\.position), "flat in the wall, as before")
    }
}
