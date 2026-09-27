import XCTest
import simd
@testable import IndoorAirMapperCore

final class SamplerPlacementAdvisorTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    private let roomID = UUID(uuidString: "0B7E57A1-0000-4000-8000-000000000001") ?? UUID()
    private let criteria = SamplerPlacementCriteria.generalPractice

    private func advise(
        _ geometry: RoomGeometry?,
        hvac: [HVACAnnotation] = [],
        samplers: [SamplerAnnotation] = [],
        airflow: AirflowEstimate? = nil,
        kind: String? = "AerosolSense"
    ) -> SamplerPlacementAdvice {
        SamplerPlacementAdvisor.advise(
            roomID: roomID,
            geometry: geometry,
            annotations: RoomAnnotations(roomID: roomID, samplers: samplers, hvac: hvac),
            airflow: airflow,
            samplerKind: kind,
            now: date
        )
    }

    private func table(center: SIMD3<Float> = SIMD3(0, 0.375, 0), size: SIMD3<Float> = SIMD3(1.6, 0.75, 0.8), category: String = "table") throws -> RoomObject {
        try AirflowTestRooms.object(category, center: center, size: size)
    }

    // MARK: - Demo classroom

    func testDemoClassroomSuggestionsSatisfyEveryCriterionNumerically() throws {
        let bundle = DemoClassroom.make(now: date)
        let airflow = try QualitativeAirflowEstimator().estimate(
            AirflowInput(geometry: bundle.geometry, hvac: bundle.annotations.hvac, includeStreamlines: true)
        )
        let advice = SamplerPlacementAdvisor.advise(
            roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations,
            airflow: airflow, samplerKind: "AerosolSense", now: date
        )
        XCTAssertFalse(advice.suggestions.isEmpty)
        XCTAssertLessThanOrEqual(advice.suggestions.count, 3)

        let geometry = bundle.geometry
        let floorY = try XCTUnwrap(geometry.floorY)
        let walls = geometry.surfaces.filter { $0.kind == .wall }
        let openings = geometry.surfaces.filter { $0.kind == .door || $0.kind == .window }
        let supplies = bundle.annotations.hvac.filter { $0.type == .supply }
        let returns = bundle.annotations.hvac.filter { $0.type == .returnAir }
        let cosineLimit = Float(cos(35.0 * .pi / 180))

        for suggestion in advice.suggestions {
            let point = suggestion.position.simd
            XCTAssertEqual(suggestion.heightAboveFloorMeters, Double(point.y - floorY), accuracy: 1e-4)
            XCTAssertTrue((0.6...1.8).contains(suggestion.heightAboveFloorMeters))
            XCTAssertTrue((-4...4).contains(point.x) && (-3...3).contains(point.z))
            for supply in supplies {
                let offset = point - supply.transform.position
                XCTAssertGreaterThanOrEqual(simd_length(offset), 1.0)
                if simd_length(offset) <= 2.5 {
                    for direction in AirflowVents.dischargeDirections(for: supply) {
                        XCTAssertLessThan(simd_dot(simd_normalize(offset), direction), cosineLimit, "inside a supply jet")
                    }
                }
            }
            for returnVent in returns {
                XCTAssertGreaterThanOrEqual(simd_distance(point, returnVent.transform.position), 0.5)
            }
            for opening in openings {
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(DerivedMetrics.distanceToRectangle(point: point, corners: opening.worldCorners)), 1.0)
            }
            for wall in walls {
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(DerivedMetrics.distanceToRectangle(point: point, corners: wall.worldCorners)), 0.5)
            }
            for sampler in bundle.annotations.samplers {
                XCTAssertGreaterThanOrEqual(simd_distance(point, sampler.transform.position), 1.5)
            }
            XCTAssertEqual(suggestion.provenance, SuggestionProvenance(criteriaName: "generalPractice", criteriaVersion: 1))
            XCTAssertTrue(suggestion.provenance.estimated)
        }
        for (index, first) in advice.suggestions.enumerated() {
            for second in advice.suggestions.dropFirst(index + 1) {
                XCTAssertGreaterThanOrEqual(simd_distance(first.position.simd, second.position.simd), 1.5)
            }
        }

        let again = SamplerPlacementAdvisor.advise(
            roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations,
            airflow: airflow, samplerKind: "AerosolSense", now: date
        )
        XCTAssertEqual(again, advice)
        XCTAssertEqual(again.suggestions.map(\.id), advice.suggestions.map(\.id))
    }

    // MARK: - Rejection rules

    func testTableDirectlyUnderADownwardSupplyIsNeverSuggested() throws {
        let object = try table()
        let geometry = try AirflowTestRooms.standardRoom(objects: [object])
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 3, 0), pattern: .downward)
        let advice = advise(geometry, hvac: [supply])
        XCTAssertFalse(advice.suggestions.isEmpty)
        XCTAssertFalse(advice.suggestions.contains { $0.supportingObjectID == object.id })
        XCTAssertTrue(advice.rejections.contains { $0.kind == .insideSupplyJet && $0.count > 0 })
    }

    func testSpotNearADoorIsRejectedAndOneFartherAwayIsAllowed() throws {
        let door = try AirflowTestRooms.verticalSurface(.door, center: SIMD3(0, 1.05, -3), width: 0.9, height: 2.1, yaw: 0)
        let geometry = try AirflowTestRooms.standardRoom(extraSurfaces: [door])
        let room = try XCTUnwrap(PlacementRoom(geometry: geometry, annotations: RoomAnnotations(roomID: roomID), airflow: nil))
        let near = PlacementCandidate(position: SIMD3(0, 1.2, -2.7), heightAboveFloorMeters: 1.2, supportingObject: nil)
        let far = PlacementCandidate(position: SIMD3(0, 1.2, -1.8), heightAboveFloorMeters: 1.2, supportingObject: nil)
        XCTAssertEqual(PlacementRejectionRules.rejections(for: near, in: room, criteria: criteria), [.tooCloseToDoorOrWindow, .tooCloseToWall])
        XCTAssertEqual(PlacementRejectionRules.rejections(for: far, in: room, criteria: criteria), [])
    }

    func testSeatsAndBedsAreNeverSurfacesAndATinyTableIsTooSmall() throws {
        let objects = [
            try table(center: SIMD3(-2, 0.4, 0), size: SIMD3(2, 0.8, 1), category: "sofa"),
            try table(center: SIMD3(2, 0.45, 0), size: SIMD3(0.6, 0.9, 0.6), category: "chair"),
            try table(center: SIMD3(0, 0.5, 1.5), size: SIMD3(2, 1.0, 1.5), category: "bed"),
            try table(center: SIMD3(0, 0.375, -1.5), size: SIMD3(0.25, 0.75, 0.25), category: "table"),
        ]
        let advice = advise(try AirflowTestRooms.standardRoom(objects: objects))
        XCTAssertFalse(advice.suggestions.isEmpty)
        XCTAssertTrue(advice.suggestions.allSatisfy { $0.supportingObjectID == nil && $0.requiresStand })
        XCTAssertEqual(advice.rejections.first { $0.kind == .unsuitableSurface }?.count, 3)
        XCTAssertEqual(advice.rejections.first { $0.kind == .surfaceTooSmall }?.count, 1)
    }

    func testAerosolSenseOnATableIsHigherThanApolloAndScoresBetterForHeight() throws {
        let object = try table()
        let geometry = try AirflowTestRooms.standardRoom(objects: [object])
        let room = try XCTUnwrap(PlacementRoom(geometry: geometry, annotations: RoomAnnotations(roomID: roomID), airflow: nil))
        func tableCandidates(_ intake: Double) -> [PlacementCandidate] {
            PlacementCandidateGenerator.candidates(in: room, intakeAboveSurfaceMeters: intake, criteria: criteria)
                .candidates.filter { $0.supportingObject?.id == object.id }
        }
        let apollo = try XCTUnwrap(tableCandidates(0.06).first)
        let aerosolSense = try XCTUnwrap(tableCandidates(0.41).first)
        XCTAssertEqual(apollo.heightAboveFloorMeters, 0.81, accuracy: 1e-4)
        XCTAssertEqual(aerosolSense.heightAboveFloorMeters, 1.16, accuracy: 1e-4)
        let apolloHeight = try XCTUnwrap(PlacementScoring.evaluate(apollo, in: room, criteria: criteria).part(.height))
        let aerosolHeight = try XCTUnwrap(PlacementScoring.evaluate(aerosolSense, in: room, criteria: criteria).part(.height))
        XCTAssertGreaterThan(aerosolHeight.contribution, apolloHeight.contribution)
        XCTAssertGreaterThan(
            PlacementScoring.evaluate(aerosolSense, in: room, criteria: criteria).score,
            PlacementScoring.evaluate(apollo, in: room, criteria: criteria).score
        )

        let advice = advise(geometry, kind: "Apollo")
        let apolloSuggestion = advice.suggestions.first { $0.supportingObjectID == object.id }
        if let apolloSuggestion {
            XCTAssertEqual(apolloSuggestion.heightAboveFloorMeters, 0.81, accuracy: 1e-4)
            XCTAssertTrue(apolloSuggestion.cautions.contains(.belowBreathingZone))
        }
    }

    // MARK: - Missing inputs

    func testRoomWithNoObjectsGetsOnlyStandSuggestionsAtStandHeight() throws {
        let advice = advise(try AirflowTestRooms.standardRoom())
        XCTAssertFalse(advice.suggestions.isEmpty)
        for suggestion in advice.suggestions {
            XCTAssertTrue(suggestion.requiresStand)
            XCTAssertNil(suggestion.supportingObjectID)
            XCTAssertNil(suggestion.supportingObjectCategory)
            XCTAssertEqual(suggestion.heightAboveFloorMeters, 1.2, accuracy: 1e-5)
            XCTAssertTrue(suggestion.cautions.contains(.requiresStand))
        }
    }

    func testNoVentsStillGivesSuggestionsCappedAtMediumWithACaution() throws {
        let sentence = "No vents are marked yet. Mark the room's vents for better suggestions."
        let advice = advise(try AirflowTestRooms.standardRoom(objects: [try table()]))
        XCTAssertFalse(advice.suggestions.isEmpty)
        for suggestion in advice.suggestions {
            XCTAssertNotEqual(suggestion.level, .high)
            XCTAssertTrue(suggestion.cautions.contains(.noVentsMarked))
            XCTAssertTrue(suggestion.details.contains(sentence))
        }
        XCTAssertEqual(SamplerPlacementText.sentence(for: .noVentsMarked), sentence)
        XCTAssertTrue(advice.notes.contains(sentence))
    }

    func testNoGeometryGivesNoSuggestionsAndAsksForAScan() {
        let advice = advise(nil)
        XCTAssertTrue(advice.suggestions.isEmpty)
        XCTAssertTrue(advice.notes.contains { $0.contains("scanned") })
        XCTAssertEqual(advice.roomID, roomID)
        XCTAssertEqual(advice.schemaVersion, SchemaVersion.current)
        XCTAssertEqual(advice.generatedAt, date)
    }

    func testEmptyAnnotationsAndNoAirflowDoNotCrashAndAreRepeatable() throws {
        let geometry = try AirflowTestRooms.standardRoom(objects: [try table()])
        let first = advise(geometry, kind: nil)
        let second = advise(geometry, kind: nil)
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.suggestions.allSatisfy { $0.supportingObjectID == nil || $0.cautions.contains(.samplerTypeUnknown) })
    }

    func testSuggestionsStayAwayFromPlacedSamplers() throws {
        let sampler = SamplerAnnotation(
            samplerID: "S-1", transform: try SpatialTransform(translation: SIMD3(0, 1.2, 0)), createdAt: date, updatedAt: date,
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
        let advice = advise(try AirflowTestRooms.standardRoom(), samplers: [sampler])
        XCTAssertFalse(advice.suggestions.isEmpty)
        XCTAssertTrue(advice.suggestions.allSatisfy { simd_distance($0.position.simd, SIMD3(0, 1.2, 0)) >= 1.5 })
    }

    func testPartialScanWithTwoWallsStillSuggestsSpotsInsideTheFloor() throws {
        let surfaces = try AirflowTestRooms.boxSurfaces(width: 5, length: 4, height: 2.5)
        let partial = RoomGeometry(source: .fixture, surfaces: [surfaces[0], surfaces[2], surfaces[4]], capturedAt: date)
        let advice = advise(partial)
        XCTAssertFalse(advice.suggestions.isEmpty)
        for suggestion in advice.suggestions {
            let point = suggestion.position.simd
            // At least the wall minimum from every floor edge, scanned wall or not.
            XCTAssertTrue((-2.0...2.0).contains(point.x) && (-1.5...1.5).contains(point.z), "\(point)")
        }
    }
}
