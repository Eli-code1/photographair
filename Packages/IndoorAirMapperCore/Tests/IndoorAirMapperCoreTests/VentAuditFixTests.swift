import XCTest
import simd
@testable import IndoorAirMapperCore

/// The code audit of build 96 (CODE-AUDIT-2026-11-24.md), the findings about vents, placement and airflow, one
/// section each. Made-up rooms only; the owner's rooms never enter the repository.
final class VentAuditFixTests: XCTestCase {
    private func inCeiling(x: Float, width: Float, height: Float, grille: Double?, sightings: Int) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: x, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: width, heightMeters: height, observationCount: sightings, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: grille, firstSeen: 0, lastSeen: 5, status: .stable,
            widthDirection: CodableVector3(x: 1, y: 0, z: 0)
        )
    }

    private func info(_ id: UUID, _ confidence: Float) -> HVACCandidateThumbnailInfo {
        HVACCandidateThumbnailInfo(candidateID: id, corners: [], orientation: .up, pixelWidth: 10, pixelHeight: 10, visionConfidence: confidence)
    }

    // MARK: H7. A room's pictures survive the vent search of another room

    /// The pictures written in this session join the room's carried ones before the search moves to another room, so
    /// returning to the room finds them (its file and its list are built from the carried ones).
    func testThePicturesWrittenInASessionAreCarriedWithTheRoom() {
        let a = UUID(), b = UUID(), c = UUID()
        let merged = HVACCandidateThumbnailInfo.carrying([info(a, 0.5), info(b, 0.6)], written: [info(b, 0.9), info(c, 0.7)])
        XCTAssertEqual(merged.map(\.candidateID), [a, b, c])
        XCTAssertEqual(merged.map(\.visionConfidence), [0.5, 0.9, 0.7], "a picture written later replaces the carried one")
    }

    // MARK: H8. A vent joined from parts keeps its whole size in the file

    func testAVentJoinedFromPartsIsWrittenAtTheSizeOfTheWhole() throws {
        let left = inCeiling(x: 0.425, width: 0.17, height: 0.07, grille: 0.64, sightings: 50)
        let right = inCeiling(x: 0.575, width: 0.17, height: 0.07, grille: 0.64, sightings: 30)
        let contents = HVACCandidateFileContents.make(published: [left, right], notStable: [], carriedUnshown: [], rules: nil)
        let shown = try XCTUnwrap(contents.shown.first)
        XCTAssertEqual(contents.shown.count, 1)
        XCTAssertEqual(shown.widthMeters, 0.32, accuracy: 0.005, "the whole register, as the list showed it")
        XCTAssertEqual(shown.center.x, 0.5, accuracy: 0.005)
        XCTAssertEqual(shown.normal, left.normal, "its measured facing stays as it was")
        XCTAssertEqual(contents.unshown.map(\.setAsideReason), [.partOfAnother])
        // After a restart only the shown one is read back: it is offered whole.
        let again = HVACCandidateSelection.select(contents.shown, rules: nil)
        XCTAssertEqual(try XCTUnwrap(again.kept.first).widthMeters, 0.32, accuracy: 0.005)
    }

    // MARK: H12. A sampler on a seat or a mattress is drawn where it stands

    private func furnished() throws -> RoomGeometry {
        func object(_ category: String, at position: SIMD3<Float>, size: SIMD3<Float>) throws -> RoomObject {
            RoomObject(category: category, transform: try SpatialTransform(translation: position), dimensions: CodableVector3(size))
        }
        var geometry = DemoClassroom.make(now: Date(timeIntervalSince1970: 0)).geometry
        geometry.objects += [
            try object("bed", at: SIMD3(2.5, 0.5, 0), size: SIMD3(1.6, 1.0, 2.0)),
            try object("sofa", at: SIMD3(-2.5, 0.425, -1.5), size: SIMD3(2.0, 0.85, 0.9)),
        ]
        return geometry
    }

    private func sampler(_ type: String, intakeAbove top: Float, at x: Float, _ z: Float) throws -> SamplerAnnotation {
        let description = try XCTUnwrap(SamplerCatalog.description(for: SamplerCatalog.kind(forSamplerType: type), onTripod: false))
        let date = Date(timeIntervalSince1970: 0)
        return SamplerAnnotation(
            samplerID: "S-1", samplerType: type, transform: try SpatialTransform(translation: SIMD3(x, top + description.intakePoint.y, z)),
            createdAt: date, updatedAt: date,
            provenance: AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }

    func testASamplerOnASofaSeatOrAMattressStandsOnIt() throws {
        let geometry = try furnished()
        // On the sofa's cushions (0.425 m), in front of its back (0.85 m).
        let onSeat = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("AerosolSense", intakeAbove: 0.425, at: -2.9, -1.3), geometry: geometry))
        XCTAssertEqual(onSeat.stance, .standingOnSurface)
        XCTAssertEqual(try XCTUnwrap(onSeat.support).topY, 0.425, accuracy: 0.01, "the seat, not the top of the sofa's box")
        XCTAssertEqual(onSeat.drawnBaseY, 0.425, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(onSeat.drawnIntakeHeightMeters), try XCTUnwrap(onSeat.markedHeightMeters), accuracy: 0.01, "the height the inspector shows is the saved one")
        // On the mattress (0.5 m), in front of the headboard (1.0 m): standing on the bed, not on a tripod.
        let onBed = try XCTUnwrap(SamplerDrawingPlanner.plan(for: try sampler("Apollo", intakeAbove: 0.5, at: 2.5, 0.3), geometry: geometry))
        XCTAssertEqual(onBed.stance, .standingOnSurface)
        XCTAssertEqual(try XCTUnwrap(onBed.support).topY, 0.5, accuracy: 0.01)
    }

    // MARK: H13. A tap through a wall seen from outside lands inside, facing into the room

    private func boxRoom() throws -> RoomGeometry {
        RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5), capturedAt: AirflowTestRooms.date)
    }

    func testATapThroughTheNearWallFromOutsideLandsOnTheFarWallFacingIn() throws {
        let geometry = try boxRoom()
        // The camera outside the west wall (x = -2), above, aiming at the east wall (x = 2) 1.2 m up.
        let origin = SIMD3<Float>(-4, 2.0, 0.4)
        let result = PlacementTargeting.target(origin: origin, direction: SIMD3<Float>(2, 1.2, 0.4) - origin, surface: nil, geometry: geometry, isPlanView: false)
        guard case .hit(let hit) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(hit.position.x, 2, accuracy: 1e-3, "the far wall, not the outer side of the near one")
        XCTAssertEqual(hit.position.y, 1.2, accuracy: 1e-3)
        XCTAssertEqual(hit.normal.x, -1, accuracy: 1e-4, "facing into the room")
    }

    func testATapOnAWallFromInsideIsAsBefore() throws {
        let geometry = try boxRoom()
        let origin = SIMD3<Float>(0.5, 1.4, 0.4)
        let result = PlacementTargeting.target(origin: origin, direction: SIMD3<Float>(-2, 1.0, 0.4) - origin, surface: nil, geometry: geometry, isPlanView: false)
        guard case .hit(let hit) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(hit.position.x, -2, accuracy: 1e-3)
        XCTAssertEqual(hit.normal.x, 1, accuracy: 1e-4)
    }

    /// A tap that meets only the outer side of a wall (nothing inside behind it) still lands on that wall, facing in.
    func testAGrazingTapOnTheOuterSideOfAWallFacesIn() throws {
        let geometry = try boxRoom()
        // Rising through the top of the west wall: inside, the ray leaves over the east wall and meets nothing.
        let origin = SIMD3<Float>(-4, 0.5, 0.4)
        let result = PlacementTargeting.target(origin: origin, direction: SIMD3<Float>(-2, 2.0, 0.4) - origin, surface: nil, geometry: geometry, isPlanView: false)
        guard case .hit(let hit) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(hit.position.x, -2, accuracy: 1e-3)
        XCTAssertEqual(hit.normal.x, 1, accuracy: 1e-4, "facing into the room")
    }
}
