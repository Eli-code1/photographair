import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 105: the OOTA air sampler, designed by a member of the lab. A preset type in the picker, a simplified
/// model whose size is provisional, and the same intake, support and facing rules as a type the app
/// has no measurements of. What is not known yet is listed in docs/OOTA-SAMPLER.md.
final class OOTASamplerTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)
    private let provenance = AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)

    private func oota() throws -> SamplerModelDescription {
        try XCTUnwrap(SamplerCatalog.description(for: .oota))
    }

    private func sampler(_ type: String?, at position: SIMD3<Float>, normal: SIMD3<Float>? = nil) throws -> SamplerAnnotation {
        SamplerAnnotation(samplerID: "AE-104", samplerType: type, transform: try SpatialTransform(translation: position), surfaceNormal: normal.map(CodableVector3.init),
                          createdAt: date, updatedAt: date, provenance: provenance)
    }

    /// The provisional reference point: the middle of the round opening, half way up the 126 mm body,
    /// on the front face.
    private let openingHeight: Float = 0.063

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

    /// The lab's first OOTA test and the designer's research day poster (2026-11-25): the air goes in through the
    /// round opening, through a filter inside the bright blue twist ring. The size stays provisional.
    func testTheFilterInTheRoundOpeningIsTheIntake() throws {
        let model = try oota()
        XCTAssertEqual(model.kind, .oota)
        XCTAssertEqual(model.displayName, "OOTA")
        XCTAssertTrue(model.measurementsAreProvisional, "size and support are still to confirm")
        XCTAssertEqual(model.intakePoint.x, 0, accuracy: 1e-6)
        XCTAssertEqual(model.intakePoint.y, openingHeight, accuracy: 1e-6)
        XCTAssertEqual(model.intakePoint.z, SamplerCatalog.ootaProvisionalSize.z / 2, accuracy: 1e-6, "on the front face")
        let intakes = model.parts.filter(\.isIntake)
        XCTAssertEqual(intakes.map(\.name), ["filter"])
        // Task 147's review: each sampler's intake is named, the OOTA's too.
        XCTAssertEqual(model.aimHint, "Aim at the filter in the round opening on the front. That's the air intake.")
        XCTAssertEqual(SamplerCatalog.aimHint(forSamplerType: "OOTA"), model.aimHint)
        XCTAssertEqual(SamplerCatalog.description(for: .oota, onTripod: true), model, "one drawing: how it is supported is not confirmed")
        // Only the filter's size comes from a source (the poster's 39.5 mm exposed diameter).
        XCTAssertEqual(model.parts.filter { !$0.dimensionsAreEstimated }.map(\.name), ["filter"])
        for kind in [SamplerKind.apollo, .aerosolSense] {
            XCTAssertFalse(try XCTUnwrap(SamplerCatalog.description(for: kind)).measurementsAreProvisional, kind.rawValue)
        }
    }

    /// 126 by 126 mm from the CAD rim edges; 70 mm deep, about 55 percent of the width, estimated from the
    /// side views on the designer's poster and the first test photo (the earlier 142 mm added both shells' edges with
    /// no overlap). The front shell's 38 mm is a CAD edge. All provisional until a unit is measured.
    func testTheProvisionalSizeIs126By126By70() throws {
        XCTAssertEqual(SamplerCatalog.ootaFrontShellDepth, 0.038)
        XCTAssertEqual(SamplerCatalog.ootaProvisionalSize, SIMD3<Float>(0.126, 0.126, 0.070))
        let model = try oota()
        let body = try XCTUnwrap(model.parts.first { $0.name == "body" })
        guard case let .roundedPrism(size, _, _, _, backHole) = body.shape else { return XCTFail("the body is a rounded prism") }
        XCTAssertEqual(size, SamplerCatalog.ootaProvisionalSize)
        XCTAssertEqual(body.position, SIMD3(0, size.y / 2, 0), "base centered, standing on its base")
        XCTAssertEqual(backHole, .zero, "the back is closed by the mesh panel")
        XCTAssertEqual(model.boundingSize.x, 0.126, accuracy: 0.002)
        XCTAssertEqual(model.boundingSize.y, 0.126, accuracy: 0.002)
        XCTAssertEqual(model.boundingSize.z, 0.070, accuracy: 0.003)
        // The front shell is drawn over the front 38 mm of the body, a hair larger, so it shows in its own color.
        let shell = try XCTUnwrap(model.parts.first { $0.name == "frontShell" })
        guard case let .roundedPrism(shellSize, _, _, _, _) = shell.shape else { return XCTFail("the front shell is a rounded prism") }
        let shellBounds = SamplerCatalogTests.bounds(of: shell)
        XCTAssertEqual(shellBounds.min.z, size.z / 2 - SamplerCatalog.ootaFrontShellDepth, accuracy: 1e-5, "where the shallow front shell meets the back shell")
        XCTAssertGreaterThanOrEqual(shellBounds.max.z, size.z / 2, "covers the front face")
        XCTAssertGreaterThan(shellSize.x, size.x)
        XCTAssertGreaterThan(shellSize.y, size.y)
    }

    /// The photo and the poster: a bright blue twist ring with three tabs around the filter, the filter a
    /// light grey disc inside it, 39.5 mm across where it is exposed, in about the middle of the front face.
    func testTheFrontHasTheBlueTwistRingWithThreeTabsAndTheFilter() throws {
        let model = try oota()
        let front = SamplerCatalog.ootaProvisionalSize.z / 2
        let middle = SIMD2<Float>(0, openingHeight)
        let filter = try XCTUnwrap(model.parts.first { $0.name == "filter" })
        guard case let .cylinder(filterRadius, _) = filter.shape else { return XCTFail("the filter is a disc") }
        XCTAssertEqual(filterRadius * 2, 0.0395, accuracy: 1e-6, "the poster's exposed diameter")
        XCTAssertTrue(filter.isIntake)
        XCTAssertEqual(simd_distance(SIMD2(filter.position.x, filter.position.y), middle), 0, accuracy: 1e-5)
        let filterBounds = SamplerCatalogTests.bounds(of: filter)
        XCTAssertTrue(all(model.intakePoint .>= filterBounds.min - 1e-5) && all(model.intakePoint .<= filterBounds.max + 1e-5), "the intake point is on the filter")
        let ring = try XCTUnwrap(model.parts.first { $0.name == "twistRing" })
        guard case let .cylinder(ringRadius, _) = ring.shape else { return XCTFail("the ring is round") }
        XCTAssertGreaterThan(ringRadius, filterRadius + 0.01, "a ring around the filter")
        XCTAssertEqual(simd_distance(SIMD2(ring.position.x, ring.position.y), middle), 0, accuracy: 1e-5)
        XCTAssertGreaterThan(filterBounds.max.z, SamplerCatalogTests.bounds(of: ring).max.z, "the filter shows inside the ring")
        let tabs = model.parts.filter { $0.name.hasPrefix("twistTab") }
        XCTAssertEqual(tabs.count, 3, "three tabs around the filter")
        for tab in tabs {
            let distance = simd_distance(SIMD2(tab.position.x, tab.position.y), middle)
            XCTAssertGreaterThan(distance, ringRadius - 0.002, "\(tab.name) on the edge of the ring")
            XCTAssertLessThan(distance, ringRadius + 0.008, tab.name)
            XCTAssertGreaterThan(tab.position.z, front - 0.004, "\(tab.name) on the front")
            XCTAssertEqual(tab.colorHex, ring.colorHex, "\(tab.name) part of the ring")
        }
        // A small drip shaped tab at the bottom of the ring, in the ring's color.
        let drip = try XCTUnwrap(model.parts.first { $0.name == "dripTab" })
        XCTAssertEqual(drip.colorHex, ring.colorHex)
        XCTAssertEqual(drip.position.x, 0, accuracy: 1e-5)
        XCTAssertLessThan(drip.position.y, openingHeight - ringRadius + 0.002, "below the ring")
        XCTAssertGreaterThan(drip.position.y, openingHeight - ringRadius - 0.012, "just below it")
        XCTAssertGreaterThan(drip.position.z, front - 0.004, "on the front")
        // The power jack: a small dark round connector low on the right of the front face.
        let jack = try XCTUnwrap(model.parts.first { $0.name == "powerJack" })
        guard case let .cylinder(jackRadius, _) = jack.shape else { return XCTFail("the jack is round") }
        XCTAssertLessThan(jackRadius, 0.008, "small")
        XCTAssertGreaterThan(jack.position.x, ringRadius, "on the right, clear of the ring")
        XCTAssertLessThan(jack.position.x + jackRadius, SamplerCatalog.ootaProvisionalSize.x / 2, "on the face")
        XCTAssertLessThan(jack.position.y, openingHeight - ringRadius, "low")
        XCTAssertGreaterThan(jack.position.z, front, "on the front face")
        XCTAssertLessThan(try XCTUnwrap(ColorHex.rgb(jack.colorHex)).max(), 0.15, "black")
        for removed in ["seam", "openingBevel", "filterHolder", "retainerNotch0", "sideHole"] {
            XCTAssertFalse(model.parts.contains { $0.name == removed }, removed)
        }
    }

    func testTheBackHasTheSquareMeshPanelInsideItsRim() throws {
        let model = try oota()
        let back = -SamplerCatalog.ootaProvisionalSize.z / 2
        let panel = try XCTUnwrap(model.parts.first { $0.name == "meshPanel" })
        guard case let .box(size, _) = panel.shape else { return XCTFail("the panel is a box") }
        XCTAssertEqual(size.x, size.y, accuracy: 1e-6, "square")
        XCTAssertLessThan(size.x, SamplerCatalog.ootaProvisionalSize.x - 0.01, "inside the rim")
        XCTAssertLessThan(panel.position.z, back + 0.001)
        let wires = model.parts.filter { $0.name.hasPrefix("meshWire") }
        XCTAssertGreaterThanOrEqual(wires.count, 10, "a grid that reads as mesh")
        for wire in wires {
            XCTAssertLessThan(wire.position.z, back, "\(wire.name) on the back")
            XCTAssertLessThanOrEqual(abs(wire.position.x), size.x / 2 + 1e-5)
            XCTAssertLessThanOrEqual(abs(wire.position.y - panel.position.y), size.y / 2 + 1e-5)
        }
    }

    /// The photo: the front half navy blue, the twist ring bright blue, the filter light grey, the back half
    /// white. The "OOTA" lettering on the front is left out: the models carry no lettering.
    func testTheColorsOfTheFirstTestUnitAndNoLettering() throws {
        let model = try oota()
        func rgb(_ name: String) throws -> SIMD3<Float> {
            try XCTUnwrap(ColorHex.rgb(try XCTUnwrap(model.parts.first { $0.name == name }, name).colorHex), name)
        }
        let back = try rgb("body")
        XCTAssertGreaterThan(back.min(), 0.9, "the back half is white")
        let navy = try rgb("frontShell")
        XCTAssertLessThan(navy.max(), 0.4, "dark")
        XCTAssertGreaterThan(navy.z, navy.x + 0.1, "blue")
        let ring = try rgb("twistRing")
        XCTAssertGreaterThan(ring.z, 0.7, "bright")
        XCTAssertGreaterThan(ring.z, ring.x + 0.3, "blue")
        let filter = try rgb("filter")
        XCTAssertGreaterThan(filter.min(), 0.75, "light")
        XCTAssertLessThan(filter.max() - filter.min(), 0.06, "grey")
        XCTAssertEqual(try XCTUnwrap(model.parts.first { $0.name == "body" }).metallic, 0)
        for part in model.parts {
            let name = part.name.lowercased()
            XCTAssertFalse(name.contains("logo") || name.contains("text") || name.contains("letter"), part.name)
        }
    }

    // MARK: Intake, support and facing

    /// The mount reads the same provisional point as the drawing: the opening 63 mm above the base and
    /// 70 mm in front of the back. Facing and the guidance's size stay generic.
    func testTheMountUsesTheOpeningAndFacingStaysGeneric() throws {
        let body = SamplerMount.body(forSamplerType: "OOTA")
        XCTAssertEqual(body.intakeAboveBaseMeters, openingHeight, accuracy: 1e-6)
        XCTAssertEqual(body.intakeInFrontOfBackMeters, 0.070, accuracy: 1e-6)
        XCTAssertEqual(body.size, SamplerCatalog.ootaProvisionalSize)
        XCTAssertNil(body.intakeAboveTripodBaseMeters)
        let model = try oota()
        XCTAssertEqual(body.intakeInFrontOfCenterMeters, model.intakePoint.z, accuracy: 1e-6, "the mount and the drawing agree")
        XCTAssertEqual(body.intakeAboveBaseMeters, model.intakePoint.y, accuracy: 1e-6)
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

    /// Placed by hand on the room model: on a table the opening is stored 63 mm above the top, on a wall
    /// 70 mm out from it, so its back is on the wall. It can be raised onto a stand.
    func testManualPlacementStoresTheOpening() throws {
        let table = RoomModelHit(position: SIMD3(1, 0.75, 1), normal: SIMD3(0, 1, 0), target: .object(category: "table", id: UUID(), face: .top), distance: 2)
        var placement = RoomModelPlacement(hit: table, kind: .sampler(type: "OOTA"), geometry: try room())
        XCTAssertEqual(placement.position.y, 0.75 + openingHeight, accuracy: 1e-5)
        XCTAssertEqual(placement.mounting, .standing)
        XCTAssertTrue(placement.canBeRaised)
        placement.nudge(.up, cameraRight: SIMD3(1, 0, 0), geometry: try room())
        XCTAssertEqual(try placement.transform().position.y, 0.76 + openingHeight, accuracy: 1e-5)

        let wall = RoomModelHit(position: SIMD3(4, 1.4, 0), normal: SIMD3(-1, 0, 0), target: .surface(kind: .wall, id: UUID()), distance: 2)
        let hung = RoomModelPlacement(hit: wall, kind: .sampler(type: "OOTA"), geometry: try room())
        XCTAssertEqual(hung.mounting, .onBack)
        XCTAssertEqual(hung.position.x, 4 - 0.070, accuracy: 1e-5, "its back on the wall")
        XCTAssertEqual(hung.position.y, 1.4, accuracy: 1e-5)
    }

    /// Review of task 105, M1: someone aims the camera at the round opening of an OOTA standing on a
    /// table. The aim lands 63 mm above the top, on the front face, so the hit faces sideways. It is
    /// drawn standing on the table, never on a tripod, with the opening's height as its intake height.
    func testAnAimAtTheOpeningStandsOnTheTable() throws {
        let annotation = try sampler("OOTA", at: SIMD3(1, 0.75 + openingHeight, 1), normal: SIMD3(0, 0, 1))
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: annotation, geometry: try room()))
        XCTAssertEqual(plan.stance, .standingOnSurface)
        XCTAssertEqual(plan.support?.name.lowercased(), "table")
        XCTAssertFalse(plan.drawsStand)
        XCTAssertEqual(plan.drawnBaseY, 0.75, accuracy: 1e-5)
        XCTAssertEqual(plan.raiseMeters, 0, accuracy: 1e-5, "drawn where it was aimed at")
        XCTAssertNil(SamplerDrawingPlanner.note(for: plan), "no Marked lower or higher")
        XCTAssertEqual(try XCTUnwrap(plan.drawnIntakeHeightMeters), 0.75 + openingHeight, accuracy: 1e-5)
        XCTAssertEqual(SamplerCatalog.description(for: plan, samplerType: "OOTA")?.kind, .oota)
        let english = Locale(identifier: "en_US")
        let line = ReviewListText.samplerLine(type: "OOTA", plan: plan, heightAboveFloorMeters: nil, locale: english)
        XCTAssertEqual(line, "OOTA, on the table, \(LocalizedNumberParser.formatMeters(Double(0.75 + openingHeight), locale: english))")
        let metrics = SamplerMetrics(heightAboveFloorMeters: nil, nearestVentMeters: nil, nearestSupplyMeters: nil, nearestReturnMeters: nil, nearestWallMeters: nil, nearestDoorMeters: nil)
        let rows = ReviewInspectorFormatter.samplerRows(annotation, metrics: metrics, plan: plan, locale: english)
        let intakeRow = try XCTUnwrap(rows.first { $0.label == ReviewInspectorFormatter.intakeHeightLabel })
        XCTAssertEqual(intakeRow.value, LocalizedNumberParser.formatMeters(Double(0.75 + openingHeight), locale: english), "the opening's height, not the table's")
        XCTAssertEqual(rows.first { $0.label == ReviewInspectorFormatter.standsOnLabel }?.value, "Table")
    }

    /// In the live camera there is no room model: the model is drawn with its opening exactly on the aimed point.
    func testTheCameraDrawsTheOpeningOnTheAimedPoint() throws {
        let aimed = SIMD3<Float>(0.3, 0.813, -0.2)
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("OOTA", at: aimed, normal: SIMD3(0, 0, 1)), geometry: nil))
        XCTAssertEqual(plan.stance, .free)
        XCTAssertEqual(simd_distance(plan.drawnIntake, aimed), 0, accuracy: 1e-6)
        XCTAssertEqual(plan.drawnBaseY, aimed.y - openingHeight, accuracy: 1e-6)
    }

    // MARK: The 3D export

    func testTheExportDrawsTheModelLikeAnyOtherSampler() throws {
        let geometry = try room()
        let annotation = try sampler("OOTA", at: SIMD3(1, 0.75 + openingHeight, 1), normal: SIMD3(0, 0, 1))
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.samplers = [annotation]
        let record = RoomRecord(projectID: UUID(), name: "Room 214", createdAt: date, updatedAt: date)
        let scene = AnnotatedRoomSceneBuilder.scene(room: record, geometry: geometry, annotations: annotations, appVersion: "test", exportedAt: date)
        let node = try XCTUnwrap(scene.children.first { $0.name == "Samplers" }?.children.first)
        let model = try XCTUnwrap(node.children.first { $0.name == "Model" })
        XCTAssertEqual(model.displayName, "AE-104 (OOTA)")
        let names = Set(model.children.map(\.name))
        for name in ["body", "frontShell", "twistRing", "filter", "twistTab0", "dripTab", "powerJack", "meshPanel"] {
            XCTAssertTrue(names.contains(name), name)
        }
        XCTAssertEqual(model.children.count, try oota().parts.count, "every part is drawn in the file")
        XCTAssertFalse(node.children.contains { $0.name == "Marker" }, "a model, not the plain marker")
        let modelIs = try XCTUnwrap(node.attributes.first { $0.name == "modelIs" }?.value)
        // The owner (2026-11-25): provisional in code only; the file reads like any other sampler's.
        XCTAssertEqual(modelIs, "illustration, true to scale, shapes simplified")
        // Its base stands on the table, where the review draws it: no stand, no pole.
        let base = node.transform * model.transform * SIMD4<Float>(0, 0, 0, 1)
        XCTAssertEqual(base.y, 0.75, accuracy: 1e-5)
        XCTAssertEqual(node.attributes.first { $0.name == "stance" }?.value, "standingOnSurface")
        XCTAssertFalse(node.children.contains { $0.name == "Pole" })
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
