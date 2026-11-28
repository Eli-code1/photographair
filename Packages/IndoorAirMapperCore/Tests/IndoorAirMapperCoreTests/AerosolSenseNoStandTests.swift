import XCTest
import simd
@testable import IndoorAirMapperCore

/// Guidance version 5: an AerosolSense is a box with its sampling head on top. It stands on a
/// surface and has no mount for a tripod. An Apollo can stand on a surface or on a tripod.
final class AerosolSenseNoStandTests: XCTestCase {
    private let date = PlacementTestRooms.date
    private let g = PlacementGuidance.generalGuidance

    func testTheTableSaysWhichTypesCanGoOnAStand() {
        // Version 6 (task 49) changed the ranking only; which types can go on a stand is as in version 5.
        XCTAssertEqual(g.version, 6)
        XCTAssertTrue(g.canStandOnAStand("Apollo"))
        XCTAssertFalse(g.canStandOnAStand("AerosolSense"))
        XCTAssertFalse(g.canStandOnAStand("aerosolsense"), "The stored type is matched without case")
        XCTAssertTrue(g.canStandOnAStand(nil), "Other")
        XCTAssertTrue(g.canStandOnAStand("Some other device"))
    }

    // MARK: Suggestions

    private func tableRoom() throws -> RoomGeometry {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.6, 0.75, 0.8))
        return RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 5, length: 6, height: 2.7), objects: [table], capturedAt: date)
    }

    private func advise(_ geometry: RoomGeometry, kind: String, standAvailable: Bool) -> PlacementGuidanceResult {
        PlacementSuggestionRequest.advise(
            roomID: PlacementTestRooms.roomID, geometry: geometry, annotations: RoomAnnotations(roomID: PlacementTestRooms.roomID),
            samplerKind: kind, standAvailable: standAvailable, now: date
        )
    }

    func testNoAerosolSenseSuggestionNeedsAStandWithTheSwitchOnOrOff() throws {
        for standAvailable in [true, false] {
            let result = advise(try tableRoom(), kind: "AerosolSense", standAvailable: standAvailable)
            XCTAssertFalse(result.suggestions.isEmpty, "switch \(standAvailable)")
            XCTAssertTrue(result.suggestions.allSatisfy { !$0.needsStand }, "switch \(standAvailable)")
            XCTAssertTrue(result.suggestions.allSatisfy { $0.supportingObjectID != nil }, "The table fits, so the floor is not suggested")
            XCTAssertFalse(result.standAvailable)
            for suggestion in result.suggestions {
                // Breathing height is judged at the intake as it stands on the top.
                XCTAssertEqual(suggestion.intakeHeightAboveFloorMeters, 0.75 + 0.368, accuracy: 0.01)
                XCTAssertNil(suggestion.standLine)
            }
        }
    }

    func testARoomWithoutAFurnitureTopSuggestsTheFloorAndSaysTheIntakeIsLow() throws {
        let result = advise(try AirflowTestRooms.standardRoom(), kind: "AerosolSense", standAvailable: true)
        let first = try XCTUnwrap(result.suggestions.first, result.summary)
        XCTAssertTrue(result.suggestions.allSatisfy { !$0.needsStand && $0.supportingObjectID == nil })
        XCTAssertEqual(first.intakeHeightAboveFloorMeters, 0.368, accuracy: 0.01)
        let note = try XCTUnwrap(first.note)
        XCTAssertTrue(note.contains("below breathing height"), note)
        XCTAssertTrue(note.contains("floor"), note)
        XCTAssertFalse(result.summary.contains("No table or shelf"), "Spots were found: \(result.summary)")
    }

    /// The Apollo's suggestions as they were before version 5, taken from the build before this change.
    /// Version 6 (task 49) makes nearness to the return the strongest reason, so in the demo classroom (the only room
    /// here with vents) the best spot moved from x 2.0 to 2.5 and the third from (3.5, -1.5) to (1.0, -2.0).
    /// The rooms without vents keep their picks. Task 143: the table top's intake moved about 3 cm (the Apollo's
    /// grille is in front of the middle of the device, which now stands centered on the spot), so its z reads -0.0.
    func testTheApolloKeepsItsResults() throws {
        let bundle = DemoClassroom.make(now: date)
        let rooms: [(String, RoomGeometry, RoomAnnotations)] = [
            ("demo", bundle.geometry, bundle.annotations),
            ("table", try tableRoom(), RoomAnnotations(roomID: PlacementTestRooms.roomID)),
            ("standard", try AirflowTestRooms.standardRoom(), RoomAnnotations(roomID: PlacementTestRooms.roomID)),
        ]
        var lines: [String] = []
        for (name, geometry, annotations) in rooms {
            for standAvailable in [true, false] {
                let result = PlacementSuggestionRequest.advise(roomID: annotations.roomID, geometry: geometry, annotations: annotations, samplerKind: "Apollo", standAvailable: standAvailable, now: date)
                let picks = result.suggestions.map { "\($0.label)|\($0.surface)|\($0.needsStand)|\(PlacementGuidanceText.meters($0.intakeHeightAboveFloorMeters))|\(PlacementGuidanceText.meters(Double($0.basePosition.x)))|\(PlacementGuidanceText.meters(Double($0.basePosition.z)))" }
                lines.append("\(name) \(standAvailable) \(picks.joined(separator: ";")) || \(result.summary)")
            }
        }
        XCTAssertEqual(lines, [
            "demo true Best spot|floor|true|1.2|2.5|-1.5;Also good|floor|true|1.2|3.0|0.0;Also good|floor|true|1.2|1.0|-2.0 || Three suggested spots, best first.",
            "demo false  || No spot can be suggested. Every table or shelf top left is within 2.0 m of sampler AE-104.",
            "table true Best spot|floor|true|1.2|0.0|-1.0;Also good|floor|true|1.2|0.0|1.0;Also good|top of the table|false|0.8|-0.1|-0.0 || Three suggested spots, best first.",
            "table false Best spot|top of the table|false|0.8|-0.1|-0.0 || One suggested spot.",
            "standard true Best spot|floor|true|1.2|0.0|0.0;Also good|floor|true|1.2|-1.5|0.0;Also good|floor|true|1.2|0.0|-1.5 || Three suggested spots, best first.",
            "standard false  || No table or shelf at a usable height was found, so without a tripod the sampler would stand on the floor, below breathing height.",
        ])
    }

    // MARK: Drawing

    private func sampler(_ type: String, at position: SIMD3<Float>) throws -> SamplerAnnotation {
        SamplerAnnotation(samplerID: "S", samplerType: type, transform: try SpatialTransform(translation: position), createdAt: date, updatedAt: date,
                          provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false))
    }

    func testTheDrawingNeverGivesAnAerosolSenseAPole() throws {
        let geometry = DemoClassroom.make(now: date).geometry
        // Raised 1.2 m above the floor by an earlier build: kept where it was stored, no pole.
        let raised = try sampler("AerosolSense", at: SIMD3(2.5, 1.2, 1.5))
        let plan = try XCTUnwrap(SamplerDrawingPlanner.plan(for: raised, geometry: geometry))
        XCTAssertEqual(plan.stance, .aboveSurface)
        XCTAssertFalse(plan.drawsStand)
        XCTAssertEqual(plan.drawnIntake.y, 1.2, accuracy: 1e-5, "Drawn at its stored position")
        XCTAssertEqual(SamplerDrawingPlanner.note(for: plan), "Saved floating above the surface. An AerosolSense stands on a surface, so set it down with Move.")
        XCTAssertNil(SamplerStand.pole(intake: raised.transform.position, samplerType: "AerosolSense", surfaceNormal: nil, geometry: geometry))
        // An Apollo at the same spot is on a tripod as before.
        let apollo = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("Apollo", at: SIMD3(2.5, 1.2, 1.5)), geometry: geometry))
        XCTAssertEqual(apollo.stance, .onStand)
    }

    func testAnOldRoomWithARaisedAerosolSenseReadsAndExports() throws {
        var annotations = RoomAnnotations(roomID: UUID())
        annotations.samplers = [try sampler("AerosolSense", at: SIMD3(2.5, 1.2, 1.5))]
        let data = try JSONCoding.encoder().encode(annotations)
        let read = try JSONCoding.decoder().decode(RoomAnnotations.self, from: data)
        XCTAssertEqual(read.samplers.first?.transform.position.y ?? 0, 1.2, accuracy: 1e-6, "Nothing of the stored data changes")
        let geometry = DemoClassroom.make(now: date).geometry
        let record = RoomRecord(projectID: UUID(), name: "Room", createdAt: date, updatedAt: date)
        let scene = AnnotatedRoomSceneBuilder.scene(room: record, geometry: geometry, annotations: read, appVersion: "test", exportedAt: date)
        XCTAssertFalse(String(describing: scene).isEmpty)
    }

    // MARK: Placing by hand

    func testPlacingAnAerosolSenseByHandKeepsItOnItsSurface() {
        let hit = RoomModelHit(position: SIMD3(1, 0.75, 1), normal: SIMD3(0, 1, 0), target: .surface(kind: .floor, id: UUID()), distance: 2)
        var placement = RoomModelPlacement(hit: hit, kind: .sampler(type: "AerosolSense"), geometry: nil)
        XCTAssertFalse(placement.canNudge(.up, geometry: nil))
        let before = placement.position
        placement.nudge(.up, stepMeters: 0.5, cameraRight: SIMD3(1, 0, 0), geometry: nil)
        XCTAssertEqual(placement.position, before)
        XCTAssertFalse(RoomModelPlacementText.canBeRaised(placement))
        XCTAssertEqual(RoomModelPlacementText.cannotBeRaised, "An AerosolSense stands on a surface; it can't go on a tripod.")
        var apollo = RoomModelPlacement(hit: hit, kind: .sampler(type: "Apollo"), geometry: nil)
        XCTAssertTrue(apollo.canNudge(.up, geometry: nil))
        apollo.nudge(.up, stepMeters: 0.5, cameraRight: SIMD3(1, 0, 0), geometry: nil)
        XCTAssertGreaterThan(apollo.position.y, before.y)
    }
}
