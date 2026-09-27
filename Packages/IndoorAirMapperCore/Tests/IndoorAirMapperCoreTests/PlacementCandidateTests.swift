import XCTest
import simd
@testable import IndoorAirMapperCore

final class PlacementCandidateTests: XCTestCase {
    private func candidates(_ objects: [RoomObject], kind: String? = "AerosolSense", surfaces: [RoomSurface]? = nil) throws -> [PlacementCandidate] {
        let geometry = RoomGeometry(
            source: .fixture,
            surfaces: try surfaces ?? AirflowTestRooms.boxSurfaces(width: 8, length: 6, height: 3),
            objects: objects,
            capturedAt: PlacementTestRooms.date
        )
        let room = try XCTUnwrap(PlacementGeometry(geometry: geometry, annotations: RoomAnnotations(roomID: UUID())))
        return PlacementCandidateGenerator.allCandidates(in: room, footprint: PlacementSamplerFootprint.forKind(kind))
    }

    func testSeatsBedsAndAppliancesAreNotSurfacesButTablesAndStorageAre() throws {
        let objects = [
            try AirflowTestRooms.object("sofa", center: SIMD3(-2, 0.4, 0), size: SIMD3(2, 0.8, 1)),
            try AirflowTestRooms.object("chair", center: SIMD3(2, 0.45, 0), size: SIMD3(0.6, 0.9, 0.6)),
            try AirflowTestRooms.object("bed", center: SIMD3(0, 0.25, 1.5), size: SIMD3(2, 0.5, 1.5)),
            try AirflowTestRooms.object("stove", center: SIMD3(3, 0.45, 2), size: SIMD3(0.8, 0.9, 0.6)),
            try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, -1.5), size: SIMD3(1.2, 0.75, 0.8)),
            try AirflowTestRooms.object("storage", center: SIMD3(-3, 0.45, -2), size: SIMD3(1.0, 0.9, 0.5)),
        ]
        let found = try candidates(objects)
        let surfaceIDs = Set(found.compactMap { $0.supportingObject?.object.id })
        XCTAssertEqual(surfaceIDs, [objects[4].id, objects[5].id])
        for candidate in found where candidate.supportingObject?.object.id == objects[4].id {
            XCTAssertEqual(candidate.position.y, 0.75, accuracy: 1e-5)
            XCTAssertEqual(candidate.surfaceHeightAboveFloorMeters, 0.75, accuracy: 1e-5)
        }
    }

    func testTopMustFitTheSamplerFootprintWithAMargin() throws {
        // AerosolSense is about 0.33 x 0.36 m, so it needs 0.40 x 0.37 m with 0.02 m on each side.
        let tooSmall = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(0.39, 0.75, 0.39))
        let fits = try AirflowTestRooms.object("table", center: SIMD3(2, 0.375, 0), size: SIMD3(0.41, 0.75, 0.38))
        let found = try candidates([tooSmall, fits])
        XCTAssertFalse(found.contains { $0.supportingObject?.object.id == tooSmall.id })
        XCTAssertTrue(found.contains { $0.supportingObject?.object.id == fits.id })
        // The smaller Apollo fits on the smaller top.
        XCTAssertTrue(try candidates([tooSmall], kind: "Apollo").contains { $0.supportingObject?.object.id == tooSmall.id })
    }

    func testTiltedTopsAndCoveredTopsAreNotSurfaces() throws {
        var tilted = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.2, 0.75, 0.8))
        var matrix = simd_float4x4(simd_quatf(angle: 0.3, axis: SIMD3<Float>(1, 0, 0)))
        matrix.columns.3 = SIMD4<Float>(0, 0.375, 0, 1)
        tilted.transform = try SpatialTransform(validating: matrix)
        let covered = try AirflowTestRooms.object("table", center: SIMD3(2, 0.375, 0), size: SIMD3(0.6, 0.75, 0.6))
        let onTop = try AirflowTestRooms.object("storage", center: SIMD3(2, 1.0, 0), size: SIMD3(0.7, 0.5, 0.7))
        let found = try candidates([tilted, covered, onTop])
        XCTAssertFalse(found.contains { $0.supportingObject?.object.id == tilted.id })
        XCTAssertFalse(found.contains { $0.supportingObject?.object.id == covered.id })
        XCTAssertTrue(found.contains { $0.supportingObject?.object.id == onTop.id })
    }

    func testFloorSpotsKeepTheSamplerInsideTheFloorAndOffFurniture() throws {
        let table = try AirflowTestRooms.object("table", center: SIMD3(0, 0.375, 0), size: SIMD3(1.2, 0.75, 0.8))
        let floorSpots = try candidates([table]).filter { $0.supportingObject == nil }
        XCTAssertFalse(floorSpots.isEmpty)
        let radius = PlacementSamplerFootprint.forKind("AerosolSense").clearanceRadiusMeters
        for spot in floorSpots {
            XCTAssertEqual(spot.position.y, 0, accuracy: 1e-5)
            XCTAssertLessThanOrEqual(abs(spot.position.x), 4 - radius + 1e-4)
            XCTAssertLessThanOrEqual(abs(spot.position.z), 3 - radius + 1e-4)
            let insideTable = abs(spot.position.x) < 0.6 + radius && abs(spot.position.z) < 0.4 + radius
            XCTAssertFalse(insideTable, "\(spot.position)")
        }
    }

    func testSelectionIsCappedSpreadAcrossSurfacesAndRepeatable() throws {
        var objects: [RoomObject] = []
        for index in 0..<12 {
            objects.append(try AirflowTestRooms.object("table", center: SIMD3(Float(index % 4) * 2 - 3, 0.375, Float(index / 4) * 2 - 2), size: SIMD3(0.8, 0.75, 0.6)))
        }
        let geometry = RoomGeometry(source: .fixture, surfaces: try AirflowTestRooms.boxSurfaces(width: 8, length: 6, height: 3), objects: objects, capturedAt: PlacementTestRooms.date)
        let room = try XCTUnwrap(PlacementGeometry(geometry: geometry, annotations: RoomAnnotations(roomID: UUID())))
        let chosen = PlacementCandidateGenerator.select(in: room, footprint: .forKind("AerosolSense"))
        XCTAssertEqual(chosen.count, PlacementCandidateGenerator.maximumCandidateCount)
        XCTAssertEqual(Set(chosen.map { $0.supportingObject?.object.id }).count, chosen.count, "one spot per surface before a second on any")
        XCTAssertTrue(chosen.contains { $0.supportingObject == nil }, "the floor is one of the surfaces")
        let again = PlacementCandidateGenerator.select(in: room, footprint: .forKind("AerosolSense"))
        XCTAssertEqual(chosen.map(\.position), again.map(\.position))
    }

    func testFewSurfacesStillFillTheCapWithSpreadOutSpots() throws {
        let geometry = try AirflowTestRooms.standardRoom()
        let room = try XCTUnwrap(PlacementGeometry(geometry: geometry, annotations: RoomAnnotations(roomID: UUID())))
        let chosen = PlacementCandidateGenerator.select(in: room, footprint: .forKind("Apollo"))
        XCTAssertEqual(chosen.count, PlacementCandidateGenerator.maximumCandidateCount)
        for (index, first) in chosen.enumerated() {
            for second in chosen.dropFirst(index + 1) {
                XCTAssertGreaterThan(simd_distance(first.position, second.position), 1.0)
            }
        }
    }

    func testPartialScanWithoutFloorUsesTheWallOutline() throws {
        let surfaces = try AirflowTestRooms.boxSurfaces(width: 5, length: 4, height: 2.5).filter { $0.kind == .wall }
        let found = try candidates([], surfaces: Array(surfaces.prefix(3)))
        XCTAssertFalse(found.isEmpty)
        XCTAssertTrue(found.allSatisfy { abs($0.position.x) <= 2.5 && abs($0.position.z) <= 2 })
    }

    func testSpotsWhereAPlacedSamplerAlreadyStandsAreNotCandidates() throws {
        let geometry = try AirflowTestRooms.standardRoom()
        let placed = SamplerAnnotation(
            samplerID: "S-1", transform: try SpatialTransform(translation: SIMD3(0, 0, 0)),
            createdAt: PlacementTestRooms.date, updatedAt: PlacementTestRooms.date,
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
        let room = try XCTUnwrap(PlacementGeometry(geometry: geometry, annotations: RoomAnnotations(roomID: UUID(), samplers: [placed])))
        let footprint = PlacementSamplerFootprint.forKind("AerosolSense")
        let spots = PlacementCandidateGenerator.allCandidates(in: room, footprint: footprint)
        XCTAssertFalse(spots.isEmpty)
        XCTAssertTrue(spots.allSatisfy { simd_distance($0.position, SIMD3(0, 0, 0)) >= 2 * footprint.clearanceRadiusMeters })
    }
}
