import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 105: the OOTA air sampler, designed by Ari Machtinger. A preset type in the picker, a simplified
/// model whose size is provisional, and the same intake, support and facing rules as a type the app
/// has no measurements of. What is not known yet is listed in docs/OOTA-SAMPLER.md.
final class OOTASamplerTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)
    private let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)

    private func oota() throws -> SamplerModelDescription {
        try XCTUnwrap(SamplerCatalog.description(for: .oota))
    }

    private func sampler(_ type: String?, at position: SIMD3<Float>) throws -> SamplerAnnotation {
        SamplerAnnotation(samplerID: "AE-104", samplerType: type, transform: try SpatialTransform(translation: position), createdAt: date, updatedAt: date, provenance: provenance)
    }

    /// The 8 x 6 x 3 m room with the floor at y = 0 and a table 0.75 m high around (1, 1).
    private func room() throws -> RoomGeometry {
        try AirflowTestRooms.standardRoom(objects: [try AirflowTestRooms.object("table", center: SIMD3(1, 0.375, 1), size: SIMD3(1.6, 0.75, 0.8))])
    }

    // MARK: The picker and the stored type

    func testOOTAIsAPresetBetweenTheLabsSamplersAndOther() {
        XCTAssertEqual(SamplerTypeChoice.oota.rawValue, "OOTA")
        XCTAssertEqual(SamplerTypeChoice.allCases, [.aerosolSense, .apollo, .oota, .other])
        XCTAssertEqual(SamplerTypeChoice.oota.storedType(otherText: "anything"), "OOTA")
        XCTAssertEqual(SamplerTypeChoice.oota.otherText(from: "OOTA"), "")
        XCTAssertEqual(SamplerFormValidator.defaultSamplerType, "AerosolSense", "the usual sampler stays the default")
    }

    /// A sampler saved under Other with "OOTA" typed in stored the text "OOTA", the preset's own value,
    /// so it reopens as OOTA with nothing to change. A hand typed "oota" saved by an earlier build also
    /// reopens as OOTA, the way the drawing already reads it; any other typed type stays under Other.
    func testASamplerSavedUnderOtherAsOOTAReopensAsOOTA() {
        for stored in ["OOTA", "oota", " Oota "] {
            XCTAssertEqual(SamplerTypeChoice(samplerType: stored), .oota, stored)
            XCTAssertEqual(SamplerCatalog.kind(forSamplerType: stored), .oota, stored)
            XCTAssertEqual(SamplerTypeChoice(samplerType: stored).otherText(from: stored), "", "the Other field stays empty")
        }
        XCTAssertEqual(SamplerTypeChoice.storedValue(forTyped: " oota "), "OOTA", "typed under Other, saved as the preset")
        XCTAssertEqual(SamplerTypeChoice(samplerType: "OOTA 2"), .other)
        XCTAssertEqual(SamplerTypeChoice(samplerType: "OOTA 2").otherText(from: "OOTA 2"), "OOTA 2")
        // The picker agrees with the drawing for the other presets too.
        XCTAssertEqual(SamplerTypeChoice(samplerType: "apollo"), .apollo)
        XCTAssertEqual(SamplerTypeChoice(samplerType: " AEROSOLSENSE"), .aerosolSense)
        XCTAssertEqual(SamplerTypeChoice(samplerType: "Aerosol Sense"), .other, "the drawing reads it as no model, so the picker does too")
    }

    func testTheLabsTermMapHasTheWordWithNoTermYet() throws {
        let terms = try OntologyTermsTests.shipped()
        let group = try XCTUnwrap(terms.values[OntologyTerms.Group.samplerModel.rawValue])
        XCTAssertNotNil(group.values.index(forKey: "OOTA"), "the saved word has an entry")
        XCTAssertNil(terms.label(.samplerModel, "OOTA"), "no term in the lab's ontology yet, on purpose")
    }

    // MARK: The model

    func testKindMatchesIgnoringCaseAndSpaces() {
        for text in ["OOTA", "oota", " Oota\n"] {
            XCTAssertEqual(SamplerCatalog.kind(forSamplerType: text), .oota, text)
        }
        for text in ["OOTA 2", "OOT A", "Ooota"] {
            XCTAssertEqual(SamplerCatalog.kind(forSamplerType: text), .other, text)
        }
    }

    func testTheModelIsProvisionalWithTheGenericIntakeAndAimHint() throws {
        let model = try oota()
        XCTAssertEqual(model.kind, .oota)
        XCTAssertEqual(model.displayName, "OOTA")
        XCTAssertTrue(model.measurementsAreProvisional)
        XCTAssertEqual(model.intakePoint, .zero, "no confirmed intake: the stored position is where it stands, as for a type without measurements")
        XCTAssertFalse(model.parts.contains(where: \.isIntake), "no part is called the intake until Ari confirms which opening takes in room air")
        XCTAssertEqual(model.aimHint, SamplerCatalog.genericAimHint)
        XCTAssertEqual(SamplerCatalog.aimHint(forSamplerType: "OOTA"), SamplerCatalog.genericAimHint)
        XCTAssertEqual(SamplerCatalog.description(for: .oota, onTripod: true), model, "one drawing: how it is supported is not known")
        XCTAssertTrue(model.parts.allSatisfy(\.dimensionsAreEstimated), "every size is an estimate until the assembled unit is measured")
        for kind in [SamplerKind.apollo, .aerosolSense] {
            XCTAssertFalse(try XCTUnwrap(SamplerCatalog.description(for: kind)).measurementsAreProvisional, kind.rawValue)
        }
    }

    /// The CAD reference edges: the back shell's rim 126 by 126 mm and 104 mm deep, the front shell 38 mm
    /// through its thickness. The overlap at the slide joint is not known, so none is assumed.
    func testTheProvisionalSizeComesFromTheCADReferenceEdges() throws {
        XCTAssertEqual(SamplerCatalog.ootaBackShellSize, SIMD3<Float>(0.126, 0.126, 0.104))
        XCTAssertEqual(SamplerCatalog.ootaFrontShellDepth, 0.038)
        XCTAssertEqual(SamplerCatalog.ootaProvisionalSize, SIMD3<Float>(0.126, 0.126, 0.142))
        let model = try oota()
        let body = try XCTUnwrap(model.parts.first { $0.name == "body" })
        guard case let .roundedPrism(size, _, _, frontHole, backHole) = body.shape else { return XCTFail("the body is a rounded prism") }
        XCTAssertEqual(size, SamplerCatalog.ootaProvisionalSize)
        XCTAssertEqual(body.position, SIMD3(0, size.y / 2, 0), "base centered, standing on its base")
        XCTAssertGreaterThan(frontHole.z, 0.03, "a large round opening in the front face")
        XCTAssertEqual(backHole, .zero, "the back is closed by the mesh panel")
        XCTAssertEqual(model.boundingSize.x, 0.126, accuracy: 0.002)
        XCTAssertEqual(model.boundingSize.y, 0.126, accuracy: 0.002)
        XCTAssertEqual(model.boundingSize.z, 0.142, accuracy: 0.003)
        let seam = try XCTUnwrap(model.parts.first { $0.name == "seam" })
        XCTAssertEqual(seam.position.z, size.z / 2 - SamplerCatalog.ootaFrontShellDepth, accuracy: 1e-6, "where the shallow front shell meets the back shell")
    }

    func testTheFrontHasTheRoundOpeningWithRetainerNotchesAndAFilterBehindIt() throws {
        let model = try oota()
        let front = SamplerCatalog.ootaProvisionalSize.z / 2
        let body = try XCTUnwrap(model.parts.first { $0.name == "body" })
        guard case let .roundedPrism(_, _, _, hole, _) = body.shape else { return XCTFail("the body is a rounded prism") }
        let opening = SIMD2<Float>(hole.x, body.position.y + hole.y)
        let notches = model.parts.filter { $0.name.hasPrefix("retainerNotch") }
        XCTAssertGreaterThanOrEqual(notches.count, 3, "the twist retainer's cutouts")
        for notch in notches {
            let distance = simd_distance(SIMD2(notch.position.x, notch.position.y), opening)
            XCTAssertEqual(distance, hole.z, accuracy: 0.008, "\(notch.name) on the edge of the opening")
            XCTAssertGreaterThan(notch.position.z, front - 0.008, "\(notch.name) on the front")
        }
        let filter = try XCTUnwrap(model.parts.first { $0.name == "filter" })
        XCTAssertLessThan(filter.position.z, front, "behind the front face")
        XCTAssertEqual(simd_distance(SIMD2(filter.position.x, filter.position.y), opening), 0, accuracy: 1e-5)
        let holder = try XCTUnwrap(model.parts.first { $0.name == "filterHolder" })
        guard case let .cylinder(holderRadius, _) = holder.shape else { return XCTFail("the holder is round") }
        XCTAssertGreaterThan(holderRadius, hole.z, "nothing of the inside of the shell shows through the opening")
        let side = try XCTUnwrap(model.parts.first { $0.name == "sideHole" })
        XCTAssertGreaterThan(side.position.x, SamplerCatalog.ootaProvisionalSize.x / 2, "on a narrow side")
        XCTAssertGreaterThan(side.position.z, front - SamplerCatalog.ootaFrontShellDepth, "on the front shell")
        XCTAssertNotEqual(side.position.y, body.position.y, "off center")
    }

    func testTheBackHasTheSquareMeshPanelInsideItsRim() throws {
        let model = try oota()
        let back = -SamplerCatalog.ootaProvisionalSize.z / 2
        let panel = try XCTUnwrap(model.parts.first { $0.name == "meshPanel" })
        guard case let .box(size, _) = panel.shape else { return XCTFail("the panel is a box") }
        XCTAssertEqual(size.x, size.y, accuracy: 1e-6, "square")
        XCTAssertLessThan(size.x, SamplerCatalog.ootaBackShellSize.x - 0.01, "inside the rim")
        XCTAssertLessThan(panel.position.z, back + 0.001)
        let wires = model.parts.filter { $0.name.hasPrefix("meshWire") }
        XCTAssertGreaterThanOrEqual(wires.count, 10, "a grid that reads as mesh")
        for wire in wires {
            XCTAssertLessThan(wire.position.z, back, "\(wire.name) on the back")
            XCTAssertLessThanOrEqual(abs(wire.position.x), size.x / 2 + 1e-5)
            XCTAssertLessThanOrEqual(abs(wire.position.y - panel.position.y), size.y / 2 + 1e-5)
        }
    }

    func testCalmColorsAndNoLettering() throws {
        let model = try oota()
        let body = try XCTUnwrap(model.parts.first { $0.name == "body" })
        let tone = try XCTUnwrap(ColorHex.rgb(body.colorHex))
        XCTAssertGreaterThan(tone.min(), 0.8, "a light, calm shell like the Apollo")
        XCTAssertLessThan(tone.max() - tone.min(), 0.06, "close to grey")
        XCTAssertEqual(body.metallic, 0)
        for part in model.parts {
            XCTAssertNotNil(ColorHex.rgb(part.colorHex), part.name)
            let name = part.name.lowercased()
            XCTAssertFalse(name.contains("logo") || name.contains("text") || name.contains("letter"), part.name)
        }
    }

    // MARK: Intake, support and facing: the generic rules

    func testIntakeSupportAndFacingAreTheGenericOnes() throws {
        XCTAssertEqual(SamplerMount.body(forSamplerType: "OOTA"), SamplerMount.body(forSamplerType: "SASS 3100"))
        XCTAssertNil(SamplerDimensions.entry(for: "OOTA"))
        XCTAssertEqual(PlacementSamplerFootprint.forKind("OOTA"), PlacementSamplerFootprint.forKind(nil))
        XCTAssertTrue(PlacementGuidance.generalGuidance.canStandOnAStand("OOTA"))
        let roomID = PlacementTestRooms.roomID
        let placementRoom = try XCTUnwrap(PlacementGeometry(geometry: try AirflowTestRooms.standardRoom(), annotations: RoomAnnotations(roomID: roomID)))
        let advice = PlacementFacing.advise(intake: SIMD3(0, 1.2, 0), supportingObjectID: nil, samplerKind: "OOTA", room: placementRoom, guidance: .generalGuidance)
        let other = PlacementFacing.advise(intake: SIMD3(0, 1.2, 0), supportingObjectID: nil, samplerKind: nil, room: placementRoom, guidance: .generalGuidance)
        XCTAssertNil(advice.yawRadians)
        XCTAssertEqual(advice, other)
    }

    /// Placed by hand on the room model: the tapped point is the stored position, as for a type the app
    /// has no measurements of, on a table and on a wall alike. It can be raised onto a stand.
    func testManualPlacementKeepsTheTappedPoint() throws {
        let table = RoomModelHit(position: SIMD3(1, 0.75, 1), normal: SIMD3(0, 1, 0), target: .object(category: "table", id: UUID(), face: .top), distance: 2)
        var placement = RoomModelPlacement(hit: table, kind: .sampler(type: "OOTA"), geometry: try room())
        XCTAssertEqual(placement.position, table.position)
        XCTAssertEqual(placement.mounting, .standing)
        XCTAssertTrue(placement.canBeRaised)
        placement.nudge(.up, cameraRight: SIMD3(1, 0, 0), geometry: try room())
        XCTAssertEqual(placement.position.y, 0.76, accuracy: 1e-5)
        let transform = try placement.transform()
        XCTAssertEqual(transform.position.y, 0.76, accuracy: 1e-5)

        let wall = RoomModelHit(position: SIMD3(4, 1.4, 0), normal: SIMD3(-1, 0, 0), target: .surface(kind: .wall, id: UUID()), distance: 2)
        let hung = RoomModelPlacement(hit: wall, kind: .sampler(type: "OOTA"), geometry: try room())
        XCTAssertEqual(hung.mounting, .onBack)
        XCTAssertEqual(hung.position, wall.position, "no distance from its back to an intake is known")
    }

    func testDrawnStandingWithItsBaseOnTheTableAtTheMarkedPoint() throws {
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("OOTA", at: SIMD3(1, 0.75, 1)), geometry: try room()))
        XCTAssertEqual(plan.stance, .standingOnSurface)
        XCTAssertEqual(plan.drawnBaseY, 0.75, accuracy: 1e-5)
        XCTAssertEqual(plan.raiseMeters, 0, accuracy: 1e-5)
        XCTAssertEqual(SamplerCatalog.description(for: plan, samplerType: "OOTA")?.kind, .oota)
    }

    // MARK: The 3D export

    func testTheExportDrawsTheModelAndSaysItsSizeIsProvisional() throws {
        let geometry = try room()
        let annotation = try sampler("OOTA", at: SIMD3(1, 0.75, 1))
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.samplers = [annotation]
        let record = RoomRecord(projectID: UUID(), name: "Room 214", createdAt: date, updatedAt: date)
        let scene = AnnotatedRoomSceneBuilder.scene(room: record, geometry: geometry, annotations: annotations, appVersion: "test", exportedAt: date)
        let node = try XCTUnwrap(scene.children.first { $0.name == "Samplers" }?.children.first)
        let model = try XCTUnwrap(node.children.first { $0.name == "Model" })
        XCTAssertEqual(model.displayName, "AE-104 (OOTA)")
        let names = Set(model.children.map(\.name))
        for name in ["body", "seam", "filter", "meshPanel", "retainerNotch0", "sideHole"] {
            XCTAssertTrue(names.contains(name), name)
        }
        // The file draws every part but the dished ring around the opening, as for the Apollo.
        XCTAssertEqual(model.children.count, try oota().parts.compactMap { AnnotatedRoomSceneBuilder.node(for: $0) }.count)
        XCTAssertFalse(node.children.contains { $0.name == "Marker" }, "a model, not the plain marker")
        let modelIs = try XCTUnwrap(node.attributes.first { $0.name == "modelIs" }?.value)
        XCTAssertTrue(modelIs.contains("size provisional"), modelIs)
        XCTAssertTrue(modelIs.contains("intake not confirmed"), modelIs)
        XCTAssertFalse(modelIs.contains("true to scale"), modelIs)
        // Its base stands on the table, where the review draws it.
        let base = node.transform * model.transform * SIMD4<Float>(0, 0, 0, 1)
        XCTAssertEqual(base.y, 0.75, accuracy: 1e-5)
        // The Apollo keeps its words.
        var apolloAnnotations = RoomAnnotations(roomID: UUID())
        apolloAnnotations.samplers = [try sampler("Apollo", at: SIMD3(1, 0.82, 1))]
        let apolloScene = AnnotatedRoomSceneBuilder.scene(room: record, geometry: geometry, annotations: apolloAnnotations, appVersion: "test", exportedAt: date)
        let apollo = try XCTUnwrap(apolloScene.children.first { $0.name == "Samplers" }?.children.first)
        XCTAssertEqual(apollo.attributes.first { $0.name == "modelIs" }?.value, "illustration, true to scale, shapes simplified")
    }
}

/// Save and reopen: an OOTA chosen in the picker, or typed under Other, is stored as "OOTA" and reopens as OOTA.
final class OOTASamplerEditorTests: AnnotationEditorStoreTestCase {
    private typealias Support = AnnotationEditorTestSupport

    func testSavedAndReopenedAsOOTA() async throws {
        let store = makeStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        _ = try await editor.load()
        var picked = SamplerFormValues.newPlacement()
        picked.samplerID = "OO-1"
        picked.samplerType = SamplerTypeChoice.oota.storedType(otherText: "")
        _ = try await editor.addSampler(values: picked, transform: .identity, surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)
        var typed = SamplerFormValues()
        typed.samplerID = "OO-2"
        typed.samplerType = " oota "
        _ = try await editor.addSampler(values: typed, transform: try Support.transform(x: 1), surfaceNormal: nil, provenance: Support.manualProvenance, now: Support.date)

        let reopened = try await AnnotationEditor(store: store, projectID: projectID, roomID: roomID).load()
        XCTAssertEqual(reopened.samplers.map(\.samplerType), ["OOTA", "OOTA"])
        for sampler in reopened.samplers {
            XCTAssertEqual(SamplerTypeChoice(samplerType: sampler.samplerType), .oota, sampler.samplerID)
            XCTAssertNotNil(SamplerDrawingPlanner.plan(for: sampler, geometry: nil), "drawn as the OOTA model")
        }
    }
}
