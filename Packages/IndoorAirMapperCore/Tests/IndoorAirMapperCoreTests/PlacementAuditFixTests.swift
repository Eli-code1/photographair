import XCTest
import simd
@testable import IndoorAirMapperCore

/// Fixes from the code audit of build 96 (placement and airflow).
final class PlacementAuditFixTests: XCTestCase {
    private let date = PlacementTestRooms.date
    private let g = PlacementGuidance.generalGuidance

    private func adviseWithoutStand(_ geometry: RoomGeometry, hvac: [HVACAnnotation] = []) -> PlacementGuidanceResult {
        let roomID = PlacementTestRooms.roomID
        return PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID, hvac: hvac),
            samplerKind: "Apollo", standAvailable: false, now: date
        )
    }

    /// Two low coffee tables in a 10 by 4 m room, without a tripod, so breathing height has to be relaxed and the rules
    /// before it in the order (6, 4, 5, 2) are relaxed with it. The near table stands 0.8 m from a floor supply, with a
    /// chair beside it; the far table is far from the supply and from the chair.
    private func twoLowTables() throws -> (geometry: RoomGeometry, hvac: [HVACAnnotation]) {
        let near = try AirflowTestRooms.object("table", center: SIMD3(3.9, 0.26, 0), size: SIMD3(0.6, 0.52, 1.0))
        let far = try AirflowTestRooms.object("table", center: SIMD3(-3.5, 0.26, 0), size: SIMD3(0.6, 0.52, 1.0))
        let chair = try AirflowTestRooms.object("chair", center: SIMD3(2.5, 0.45, 0), size: SIMD3(0.5, 0.9, 0.5))
        let geometry = RoomGeometry(
            source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 10, length: 4, height: 2.5), objects: [near, far, chair], capturedAt: date
        )
        let hvac = [
            try AirflowTestRooms.vent(.supply, at: SIMD3(4.5, 0, 0), surfaceNormal: SIMD3(0, 1, 0)),
            try AirflowTestRooms.vent(.returnAir, at: SIMD3(4.95, 2.0, 0), surfaceNormal: SIMD3(-1, 0, 0)),
        ]
        return (geometry, hvac)
    }

    // MARK: PLACE-5

    func testASpotThatBreaksARelaxedRuleComesAfterOneThatKeepsIt() throws {
        let room = try twoLowTables()
        let result = adviseWithoutStand(room.geometry, hvac: room.hvac)
        let first = try XCTUnwrap(result.suggestions.first)
        // Both tables break breathing height (relaxed). The middle of the near table also breaks the supply rule, so it
        // must not win on the points of the chair and the return over a spot that keeps that rule (before the fix it
        // did: 0.9 m from the supply).
        XCTAssertEqual(result.relaxedPrinciples, [.supplyStream, .breathingHeight])
        let supply = try XCTUnwrap(first.whyHere.first { $0.principle == .supplyStream })
        XCTAssertFalse(supply.sentence.contains("relaxed"), supply.sentence)
        XCTAssertEqual(first.whyHere.filter { $0.sentence.contains("relaxed") }.map(\.principle), [.breathingHeight])
    }

    // MARK: PLACE-6, REV-2

    private func roomWithAnEstimate() async throws -> (store: InMemoryProjectStore, projectID: UUID, roomID: UUID) {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        var document = AirflowDocument(roomID: roomID)
        document.settings.isEnabled = true
        document.estimate = AirflowEstimate(arrows: [], streamlines: [], generatedAt: date)
        try await store.saveAirflow(document, projectID: projectID)
        return (store, projectID, roomID)
    }

    private func estimate(_ room: (store: InMemoryProjectStore, projectID: UUID, roomID: UUID)) async throws -> AirflowDocument {
        try await room.store.loadAirflow(projectID: room.projectID, roomID: room.roomID)
    }

    func testAVentSavedOutsideTheReviewTakesTheOldEstimateOutOfAirflowJSON() async throws {
        let room = try await roomWithAnEstimate()
        let editor = AnnotationEditor(store: room.store, projectID: room.projectID, roomID: room.roomID)
        _ = try await editor.load()
        _ = try await editor.addManualHVAC(
            type: .supply, transform: try AnnotationEditorTestSupport.transform(x: 1, y: 2.4, z: 1), surfaceNormal: SIMD3(0, -1, 0),
            widthMeters: 0.6, heightMeters: 0.6, trackingQuality: .normal, now: date
        )
        let document = try await estimate(room)
        XCTAssertNil(document.estimate, "the arrows belonged to a room without this vent")
        XCTAssertTrue(document.settings.isEnabled, "the settings stay")
    }

    func testASamplerSavedKeepsTheEstimate() async throws {
        let room = try await roomWithAnEstimate()
        let editor = AnnotationEditor(store: room.store, projectID: room.projectID, roomID: room.roomID)
        _ = try await editor.load()
        try await editor.addSampler(
            values: SamplerFormValues(samplerID: "S-1", samplerType: "Apollo"), transform: try AnnotationEditorTestSupport.transform(x: 0),
            surfaceNormal: nil, provenance: AnnotationEditorTestSupport.manualProvenance, now: date
        )
        let document = try await estimate(room)
        XCTAssertNotNil(document.estimate, "a sampler does not change how the air moves")
    }

    func testADoorStateChangeTakesTheOldEstimateOut() async throws {
        let room = try await roomWithAnEstimate()
        let editor = OpeningStateEditor(store: room.store, projectID: room.projectID, roomID: room.roomID)
        try await editor.record(.change(
            target: .surface(OpeningTestRooms.southDoorID), targetName: "Door 1", surfaceKind: .door, from: SurfaceOpeningState.closed.rawValue,
            to: SurfaceOpeningState.open.rawValue, occurredAt: date, recordedAt: date, source: .user
        ))
        let document = try await estimate(room)
        XCTAssertNil(document.estimate)
    }

    func testARoomWithoutAnEstimateGetsNoAirflowFile() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        _ = try await editor.addManualHVAC(
            type: .returnAir, transform: try AnnotationEditorTestSupport.transform(x: 1, y: 2.4, z: 1), surfaceNormal: SIMD3(0, -1, 0),
            widthMeters: 0.6, heightMeters: 0.6, trackingQuality: .normal, now: date
        )
        let saved = await AirflowEstimateExpiry.clear(store: store, projectID: projectID, roomID: roomID)
        XCTAssertFalse(saved, "nothing to take out, nothing written")
    }

    // MARK: PLACE-8

    func testAJetLineEndsWhereItLeavesTheWallsThroughAGapInTheScan() throws {
        // A 6 by 6 m room whose east wall was scanned in two pieces with a 1 m gap between them, on a floor that reaches
        // 1 m past that wall, so the box around the room holds space outside the walls.
        var surfaces = try AirflowTestRooms.boxSurfaces(width: 6, length: 6, height: 2.5).filter { $0.kind == .wall }
        surfaces.removeAll { abs($0.transform.position.x - 3) < 0.01 }
        surfaces.append(try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(3, 1.25, -1.75), width: 2.5, height: 2.5, yaw: -.pi / 2))
        surfaces.append(try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(3, 1.25, 1.75), width: 2.5, height: 2.5, yaw: -.pi / 2))
        surfaces.append(contentsOf: try AirflowTestRooms.boxSurfaces(width: 8, length: 6, height: 2.5).filter { $0.kind == .floor })
        let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: date)
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(1, 2.5, 0), pattern: .linear, direction: SIMD3(1, 0, 0))
        let lines = StreamlineGenerator.streamlines(
            input: AirflowInput(geometry: geometry, hvac: [supply], settings: AirflowSettings(detail: .less), includeStreamlines: true),
            estimator: QualitativeAirflowEstimator()
        )
        XCTAssertFalse(lines.isEmpty)
        for line in lines {
            XCTAssertTrue(line.points.allSatisfy { $0.x <= 3.05 }, "a line runs on outside the walls: \(line.points.map(\.x).max() ?? 0)")
        }
    }

    // MARK: REV-4 and REV-5

    private func untouchedSampler(at position: SIMD3<Float>, suggested: Bool = false, facing: SamplerFacingSource? = nil) throws -> SamplerAnnotation {
        var provenance = AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        if suggested {
            provenance.suggestion = PlacementSuggestionRecord(guidanceName: "generalGuidance", guidanceVersion: 6, relaxedPrinciples: [])
        }
        provenance.facing = facing
        return SamplerAnnotation(
            samplerID: "AE-104", samplerType: "Apollo", transform: try SpatialTransform(translation: position), createdAt: date, updatedAt: date,
            provenance: provenance
        )
    }

    private func yawDifference(_ a: Float, _ b: Float) -> Float {
        abs(atan2(sin(a - b), cos(a - b)))
    }

    func testTurningASamplerWhoseFacingIsNotSetTurnsItFromWhereItIsDrawn() throws {
        let geometry = try AirflowTestRooms.standardRoom()
        let sampler = try untouchedSampler(at: SIMD3(2, 0, 1))
        let drawn = SamplerDrawingPlanner.facing(of: sampler, geometry: geometry)
        XCTAssertFalse(drawn.isSet, "shown facing the room")
        var turned = sampler
        turned.transform = try SamplerDrawingPlanner.turned(sampler, geometry: geometry, radians: .pi / 4)
        let after = SamplerDrawingPlanner.facing(of: turned, geometry: geometry)
        XCTAssertTrue(after.isSet)
        XCTAssertEqual(yawDifference(after.yaw, drawn.yaw + .pi / 4), 0, accuracy: 1e-4, "no jump when the fingers lift")
        XCTAssertEqual(turned.transform.position, sampler.transform.position)
    }

    private func editorWith(_ sampler: SamplerAnnotation) async throws -> (AnnotationEditor, InMemoryProjectStore, UUID, UUID) {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        try await store.saveAnnotations(RoomAnnotations(roomID: roomID, samplers: [sampler]), projectID: projectID)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        return (editor, store, projectID, roomID)
    }

    func testATurnSavesWhoChoseTheFacing() async throws {
        for (start, expected) in [(nil, SamplerFacingSource.setByUser), (.suggested, .suggestedThenTurnedByUser), (.setByUser, .setByUser)] as [(SamplerFacingSource?, SamplerFacingSource)] {
            let sampler = try untouchedSampler(at: SIMD3(2, 0, 1), suggested: start != nil, facing: start)
            let (editor, _, _, _) = try await editorWith(sampler)
            let turned = AnnotationRotation.rotatedSampler(sampler.transform, surfaceNormal: nil, radians: 0.5)
            try await editor.moveSampler(id: sampler.id, to: turned, placementMethod: .roomModelTap, trackingQuality: .notAvailable, now: date)
            let current = await editor.current
            let saved = try XCTUnwrap(current.samplers.first)
            XCTAssertEqual(saved.provenance.facing, expected, "from \(String(describing: start))")
            XCTAssertEqual(saved.provenance.suggestion == nil, start == nil, "a turn in place keeps the suggestion record")
        }
    }

    func testASuggestedSamplerMovedByHandNoLongerSaysItWasSuggested() async throws {
        let sampler = try untouchedSampler(at: SIMD3(2, 0, 1), suggested: true, facing: .suggested)
        let (editor, _, _, _) = try await editorWith(sampler)
        try await editor.relocateSampler(id: sampler.id, to: try SpatialTransform(translation: SIMD3(2.05, 0, 1)), surfaceNormal: SIMD3(0, 1, 0),
                                         trackingQuality: .notAvailable, now: date, placementMethod: .roomModelTap)
        let near = await editor.current
        XCTAssertNotNil(near.samplers.first?.provenance.suggestion, "5 cm: still the suggested spot")
        try await editor.relocateSampler(id: sampler.id, to: try SpatialTransform(translation: SIMD3(-1, 0, 1)), surfaceNormal: SIMD3(0, 1, 0),
                                         trackingQuality: .notAvailable, now: date, placementMethod: .roomModelTap)
        let far = await editor.current
        let moved = try XCTUnwrap(far.samplers.first)
        XCTAssertNil(moved.provenance.suggestion, "3 m away: the person chose this spot")
        XCTAssertNil(moved.provenance.facing, "the suggested facing was for the old spot")

        let typed = try untouchedSampler(at: SIMD3(2, 0, 1), suggested: true, facing: .suggested)
        let (typedEditor, _, _, _) = try await editorWith(typed)
        let posix = Locale(identifier: "en_US_POSIX")
        let values = ReviewSamplerForm.values(from: typed, locale: posix)
        var position = ReviewPositionForm(position: typed.transform.position, locale: posix)
        position.xText = "0.5"
        try await typedEditor.applySamplerEdit(id: typed.id, values: values, originalValues: values, position: position, locale: posix, now: date)
        let typedNow = await typedEditor.current
        XCTAssertNil(typedNow.samplers.first?.provenance.suggestion)
    }

    // MARK: PLACE-9

    func testEachSuggestionRecordsOnlyTheRelaxedRulesItBreaks() throws {
        let room = try twoLowTables()
        let result = adviseWithoutStand(room.geometry, hvac: room.hvac)
        XCTAssertEqual(result.relaxedPrinciples, [.supplyStream, .breathingHeight], "the room's summary names both")
        for suggestion in result.suggestions {
            let broken = suggestion.whyHere.filter { $0.sentence.contains("relaxed") }.map(\.principle)
            XCTAssertEqual(suggestion.relaxedPrinciples, broken, suggestion.sentence)
        }
        let first = try XCTUnwrap(result.suggestions.first)
        XCTAssertEqual(first.relaxedPrinciples, [.breathingHeight])
        let record = PlacementGuidanceAdvisor.provenance(accepting: first, from: result).suggestion
        XCTAssertEqual(record?.relaxedPrinciples, [PlacementPrinciple.breathingHeight.rawValue])
    }

    // MARK: PLACE-10

    func testTwoOppositeWallsAreNoCorner() throws {
        // A room 1.5 m wide: along its middle both long walls, which face each other, are within 1 m.
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 1.5, length: 3, height: 2.5), capturedAt: date)
        let roomID = PlacementTestRooms.roomID
        let result = PlacementGuidanceAdvisor.advise(roomID: roomID, geometry: geometry, annotations: RoomAnnotations(roomID: roomID), samplerKind: "Apollo", now: date)
        // The spot nearest the room's long middle line, more than 1 m from both short walls.
        let middle = try XCTUnwrap(result.suggestions.filter { abs($0.basePosition.z) < 0.5 }.min { abs($0.basePosition.x) < abs($1.basePosition.x) })
        XCTAssertLessThanOrEqual(abs(middle.basePosition.x), 0.25, "a spot within 1 m of both long walls is offered")
        let walls = try XCTUnwrap(middle.whyHere.first { $0.principle == .wallsAndCorners })
        XCTAssertFalse(walls.sentence.contains("corner"), walls.sentence)
    }

    func testTwoWallsMeetingAtACornerAreStillACorner() {
        let corner = PlacementCorner.isCorner([SIMD2(1, 0), SIMD2(0, 1)])
        XCTAssertTrue(corner)
        XCTAssertFalse(PlacementCorner.isCorner([SIMD2(1, 0), SIMD2(-1, 0.01)]), "parallel walls")
        XCTAssertFalse(PlacementCorner.isCorner([SIMD2(1, 0)]))
    }
}

/// Audit PRES-15 (task 96): the drawn model and the body of a sampler read its type the same way.
final class SamplerTypeSpellingTests: XCTestCase {
    func testTheBodyReadsTheTypeAsTheDrawingDoes() {
        for (typed, known) in [("apollo", "Apollo"), ("Aerosolsense ", "AerosolSense"), (" APOLLO", "Apollo")] {
            XCTAssertEqual(SamplerMount.body(forSamplerType: typed), SamplerMount.body(forSamplerType: known), typed)
        }
        XCTAssertNil(SamplerMount.body(forSamplerType: "Other").size)
    }
}

/// Audit PRES-10 (task 96): typed positions.
final class TypedPositionAuditTests: XCTestCase {
    private let posix = Locale(identifier: "en_US_POSIX")

    func testAPositionFarOutsideAnyRoomIsRefused() {
        var form = ReviewPositionForm(position: SIMD3(1.25, 0.8, 2), locale: posix)
        form.xText = "125"
        XCTAssertNotNil(form.issue(locale: posix), "125 typed for 1.25")
        form.xText = "-12.5"
        XCTAssertNil(form.issue(locale: posix), "a big room is fine")
    }

    func testAnUntouchedFormHasNoIssue() {
        var form = ReviewPositionForm(position: SIMD3(1.25, 0.8, 2), locale: posix)
        form.xText = "１.２５"
        let untouched = ReviewPositionForm(position: SIMD3(1.25, 0.8, 2), locale: posix)
        XCTAssertNil(untouched.issue(locale: Locale(identifier: "ar_EG")), "Save stays on when the hidden fields weren't edited")
        XCTAssertNotNil(form.issue(locale: posix))
    }

    func testAnEditedPositionThatCantBeUsedIsAnErrorNotASilentSave() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        let sampler = try await editor.addSampler(
            values: SamplerFormValues(samplerID: "S-1", samplerType: "Apollo"), transform: try AnnotationEditorTestSupport.transform(x: 1),
            surfaceNormal: nil, provenance: AnnotationEditorTestSupport.manualProvenance, now: AnnotationEditorTestSupport.date
        )
        let values = ReviewSamplerForm.values(from: sampler, locale: posix)
        var position = ReviewPositionForm(position: sampler.transform.position, locale: posix)
        position.xText = "1e39"
        do {
            try await editor.applySamplerEdit(id: sampler.id, values: values, originalValues: values, position: position, locale: posix, now: AnnotationEditorTestSupport.date)
            XCTFail("a number too large for a position must not close the sheet as if saved")
        } catch is PersistenceError {}
        let reloaded = try await AnnotationEditor(store: store, projectID: projectID, roomID: roomID).load()
        XCTAssertEqual(reloaded.samplers.first { $0.id == sampler.id }?.transform.position, sampler.transform.position, "nothing was saved")
    }
}
