import XCTest
import simd
@testable import IndoorAirMapperCore

/// The code audit of build 96, the findings about vents, placement and airflow, one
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

    /// Rising through the top of the west wall from outside: inside, the ray meets the ceiling at the wall tops.
    func testATapRisingThroughTheNearWallLandsOnTheCeilingInside() throws {
        let geometry = try boxRoom()
        let origin = SIMD3<Float>(-4, 0.5, 0.4)
        let result = PlacementTargeting.target(origin: origin, direction: SIMD3<Float>(-2, 2.0, 0.4) - origin, surface: nil, geometry: geometry, isPlanView: false)
        guard case .hit(let hit) = result else { return XCTFail("\(result)") }
        XCTAssertGreaterThan(hit.position.x, -2, "inside the room")
        XCTAssertEqual(hit.normal.y, -1, accuracy: 1e-4, "the ceiling, facing down into the room")
    }

    // MARK: H14. Placement judges a vent by what the airflow picture draws, and says what it assumed

    private func placementRoom(_ vents: [HVACAnnotation]) throws -> PlacementGeometry {
        let roomID = PlacementTestRooms.roomID
        return try XCTUnwrap(PlacementGeometry(geometry: try AirflowTestRooms.standardRoom(), annotations: RoomAnnotations(roomID: roomID, samplers: [], hvac: vents)))
    }

    func testASupplyWithNoDirectionThrowsAsTheAirflowPictureDrawsIt() throws {
        // A wall register on the wall at x = -4, facing into the room, its direction left at "Not sure".
        let wallSupply = try AirflowTestRooms.vent(.supply, at: SIMD3(-4, 1.2, 0), surfaceNormal: SIMD3(1, 0, 0))
        let room = try placementRoom([wallSupply])
        let vent = try XCTUnwrap(room.vents.first)
        XCTAssertEqual(vent.knownDischargeDirections, AirflowVents.dischargeDirections(for: wallSupply), "the throw the airflow estimate draws")
        XCTAssertEqual(vent.knownDischargeDirections.first?.x ?? 0, 1, accuracy: 1e-4, "straight out of the wall")
        XCTAssertTrue(vent.directionIsAssumed)

        let chosen = try AirflowTestRooms.vent(.supply, at: SIMD3(-4, 1.2, 0), direction: SIMD3(0.8, -0.6, 0), surfaceNormal: SIMD3(1, 0, 0))
        let chosenRoom = try placementRoom([chosen])
        XCTAssertFalse(try XCTUnwrap(chosenRoom.vents.first).directionIsAssumed)
    }

    func testASupplyBlowingTwoWaysCountsBothStreams() throws {
        var twoWays = try AirflowTestRooms.vent(.supply, at: SIMD3(0, 2.9, 0), direction: SIMD3(1, 0, 0))
        twoWays.blowsBothWays = true
        let room = try placementRoom([twoWays])
        let vent = try XCTUnwrap(room.vents.first)
        XCTAssertEqual(vent.knownDischargeDirections.count, 2)
        XCTAssertEqual(vent.knownDischargeDirections.map(\.x).sorted(), [-1, 1])
    }

    func testAVentOfUnknownTypeIsJudgedAsAPossibleSupply() throws {
        let unknown = try AirflowTestRooms.vent(.unknown, at: SIMD3(-4, 1.2, 0), surfaceNormal: SIMD3(1, 0, 0))
        let room = try placementRoom([unknown])
        let vent = try XCTUnwrap(room.vents.first)
        XCTAssertEqual(vent.knownDischargeDirections.first?.x ?? 0, 1, accuracy: 1e-4)
        let context = PlacementGuidanceMeasure.Context(room: room, guidance: PlacementGuidance.generalGuidance)
        XCTAssertEqual(context.supplies.count, 1, "a spot near it is judged by the supply rule")
    }

    func testThePanelSaysWhatWasAssumedCalmly() throws {
        let roomID = PlacementTestRooms.roomID
        let date = PlacementTestRooms.date
        let supply = try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 2.9, -2))
        let unknown = try AirflowTestRooms.vent(.unknown, at: SIMD3(3, 2.9, 2))
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(3, 0.3, -2.9), surfaceNormal: SIMD3(0, 0, 1))
        let result = PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: try AirflowTestRooms.standardRoom(), annotations: RoomAnnotations(roomID: roomID, samplers: [], hvac: [supply, unknown, returnVent]),
            samplerKind: "Apollo", now: date
        )
        XCTAssertTrue(result.notKnown.contains("Which way Supply 1 blows isn't set, so the suggestion takes it as blowing straight out of its face."), result.notKnown.joined(separator: "\n"))
        XCTAssertTrue(result.notKnown.contains { $0.hasSuffix("isn't set, so the suggestion takes it as a supply blowing straight out of its face.") }, result.notKnown.joined(separator: "\n"))
        XCTAssertFalse(result.notKnown.contains { $0.contains("judged by distance only") })
        XCTAssertEqual(result.ventLine, "Set the vent types and which way the air blows for better spots.")
        for line in result.notKnown + [result.ventLine ?? ""] {
            XCTAssertNil(line.range(of: "detector|score|tracking|—", options: .regularExpression), line)
        }
    }

    /// The line review of 2026-12-16: with only a vent of unknown type, the panel said no supply was marked "so the
    /// supply air stream was not considered", and in the next line that the vent was taken as a supply, which the
    /// stream rule does. The first line was not true.
    func testAVentOfUnknownTypeAloneDoesNotSayTheSupplyWasNotConsidered() throws {
        let roomID = PlacementTestRooms.roomID
        let unknown = try AirflowTestRooms.vent(.unknown, at: SIMD3(3, 2.9, 2))
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(3, 0.3, -2.9), surfaceNormal: SIMD3(0, 0, 1))
        let result = PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: try AirflowTestRooms.standardRoom(), annotations: RoomAnnotations(roomID: roomID, samplers: [], hvac: [unknown, returnVent]),
            samplerKind: "Apollo", now: PlacementTestRooms.date
        )
        XCTAssertFalse(result.notKnown.contains(PlacementGuidanceAdvisor.noSupplySentence), result.notKnown.joined(separator: "\n"))
        XCTAssertTrue(result.notKnown.contains { $0.hasSuffix("isn't set, so the suggestion takes it as a supply blowing straight out of its face.") }, result.notKnown.joined(separator: "\n"))
        XCTAssertEqual(result.ventLine, "Set the vent types for better spots.", "the panel still asks for the type")
    }

    // MARK: ANNO-4. Deleting a vent deletes its reference picture

    func testDeletingAVentDeletesItsReferencePictureButNotAnotherOne() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let candidate = inCeiling(x: 0, width: 0.6, height: 0.6, grille: 0.7, sightings: 20)
        let score = HVACCandidateScore(total: 80, level: .high, surfaceContext: .ceiling)
        let picture = HVACReferencePhoto(data: Data([1, 2, 3]), fileExtension: "jpg")
        let vent = try await editor.confirmCandidate(candidate, score: score, type: .supply, referencePhoto: picture, now: AnnotationEditorTestSupport.date)
        var other = candidate
        other.id = UUID()
        other.center = CodableVector3(x: 2, y: 2.7, z: 0)
        let kept = try await editor.confirmCandidate(other, score: score, type: .supply, referencePhoto: picture, now: AnnotationEditorTestSupport.date)
        let before = await editor.current.photos
        XCTAssertEqual(before.count, 2)
        try await editor.deleteHVAC(id: vent.id)
        let photos = await editor.current.photos
        XCTAssertEqual(photos.map(\.id), [try XCTUnwrap(kept.referencePhotoID)], "only the deleted vent's picture goes")
    }

    // MARK: GEOM-6. A vent near two surfaces lies on the one nearer in angle, whatever their order in the file

    func testAVentNearTwoWallsLiesOnTheOneNearerInAngleInEitherOrder() throws {
        // A partition turned 30 degrees from the west wall (x = -2), next to it; the vent faces 25 degrees from the
        // west wall's facing, so 5 degrees from the partition's.
        let partition = try AirflowTestRooms.verticalSurface(.wall, center: SIMD3(-1.95, 1.25, 0), width: 1, height: 2.5, yaw: .pi / 3)
        let partitionNormal = SIMD3<Float>(cos(Float.pi / 6), 0, sin(Float.pi / 6))
        let facing = SIMD3<Float>(cos(25 * Float.pi / 180), 0, sin(25 * Float.pi / 180))
        let transform = try SpatialTransform.planeAligned(center: SIMD3(-1.92, 1.2, 0), normal: facing)
        let box = try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5)
        for surfaces in [box + [partition], [partition] + box] {
            let geometry = RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: AirflowTestRooms.date)
            let pose = try XCTUnwrap(VentSurfaceSnap.pose(transform: transform, measuredNormal: facing, geometry: geometry))
            XCTAssertGreaterThan(simd_dot(pose.normal, partitionNormal), cos(Float.pi / 180), "the partition, \(surfaces.first?.id == partition.id ? "first" : "last") in the file")
        }
    }

    // MARK: VENT-3. A vent model's loose boxes don't set the size and turn of a vent measured at its corners

    private func wallSighting(width: Float, height: Float, turnDegrees: Float, box: Bool, at time: TimeInterval) -> HVACWorldObservation {
        let turn = turnDegrees * Float.pi / 180
        var made = HVACWorldObservation(
            center: SIMD3(0, 1.2, -1.5), normal: SIMD3(0, 0, 1), widthMeters: width, heightMeters: height, planeFitErrorMeters: 0.002,
            visionConfidence: box ? 0.8 : 1, timestamp: time, widthDirection: SIMD3(cos(turn), sin(turn), 0)
        )
        if box {
            made.source = .detector
            made.boxSource = .detectorPlane
        }
        return made
    }

    func testLooseBoxesDoNotSetTheSizeOrTurnOfAVentMeasuredAtItsCorners() throws {
        // A 0.60 by 0.30 m grille measured at its corners, and the vent model's boxes of it with the iPad turned 30
        // degrees: 0.67 by 0.56 m, turned.
        for boxesFirst in [false, true] {
            var tracker = HVACCandidateTracker()
            let corners = (0..<5).map { wallSighting(width: 0.60, height: 0.30, turnDegrees: 0, box: false, at: TimeInterval($0)) }
            let boxes = (0..<5).map { wallSighting(width: 0.67, height: 0.56, turnDegrees: 30, box: true, at: TimeInterval(10 + $0)) }
            (boxesFirst ? boxes + corners : corners + boxes).forEach { tracker.ingest($0) }
            XCTAssertEqual(tracker.candidates.count, 1, "boxes first: \(boxesFirst)")
            let vent = try XCTUnwrap(tracker.candidates.first)
            XCTAssertEqual(vent.widthMeters, 0.60, accuracy: 0.01, "boxes first: \(boxesFirst)")
            XCTAssertEqual(vent.heightMeters, 0.30, accuracy: 0.01, "boxes first: \(boxesFirst)")
            XCTAssertEqual(abs(try XCTUnwrap(vent.widthDirection).x), 1, accuracy: 0.01, "not turned: boxes first \(boxesFirst)")
        }
        // Seen only by the vent model, its boxes still give it a size.
        var boxesOnly = HVACCandidateTracker()
        (0..<5).forEach { boxesOnly.ingest(wallSighting(width: 0.67, height: 0.56, turnDegrees: 30, box: true, at: TimeInterval($0))) }
        XCTAssertEqual(try XCTUnwrap(boxesOnly.candidates.first).widthMeters, 0.67, accuracy: 0.01)
    }

    // MARK: VENT-4. Floor and ceiling vents must lie inside the walls

    private func ceilingVent(at x: Float, _ z: Float, y: Float = 2.5) -> HVACCandidate {
        HVACCandidate(
            center: CodableVector3(x: x, y: y, z: z), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.6, heightMeters: 0.6, observationCount: 12, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.7, firstSeen: 0, lastSeen: 5, status: .stable
        )
    }

    func testADiffuserSeenThroughADoorIsNotThisRoomsCeilingVent() throws {
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: try boxRoom()))
        guard case .kept(let inside) = rules.verdict(for: ceilingVent(at: 1, 0)) else { return XCTFail("kept") }
        XCTAssertEqual(inside.surface, .ceiling)
        // In the corridor, 0.8 m past the east wall, at this room's ceiling height.
        XCTAssertEqual(rules.verdict(for: ceilingVent(at: 2.8, 0)), .setAside(.notOnARoomSurface))
        var register = ceilingVent(at: 2.6, 0.5, y: 0.01)
        register.normal = CodableVector3(x: 0, y: 1, z: 0)
        XCTAssertEqual(rules.verdict(for: register), .setAside(.notOnARoomSurface), "a floor register outside the walls")
    }

    /// When the walls of the scan don't close (a wall missing), inside and outside can't be told: kept as before.
    func testWithAnOpenOutlineTheCeilingRuleIsAsBefore() throws {
        var surfaces = try AirflowTestRooms.boxSurfaces(width: 4, length: 3, height: 2.5)
        surfaces.removeAll { $0.kind == .wall && abs($0.transform.position.x - 2) < 0.01 }
        let rules = try XCTUnwrap(HVACCandidateRoomRules(geometry: RoomGeometry(source: .fixture, surfaces: surfaces, capturedAt: AirflowTestRooms.date)))
        guard case .kept(let place) = rules.verdict(for: ceilingVent(at: 2.8, 0)) else { return XCTFail("kept") }
        XCTAssertEqual(place.surface, .ceiling)
    }

    // MARK: VENT-6. A vent the camera measured under a ceiling higher than the walls stays where it was measured

    private func ceilingVentAnnotation(y: Float, placement: PlacementMethod) throws -> HVACAnnotation {
        HVACAnnotation(
            type: .supply, transform: try SpatialTransform.planeAligned(center: SIMD3(0.5, y, 0.2), normal: SIMD3(0, -1, 0)), widthMeters: 0.6, heightMeters: 0.6,
            surfaceNormal: CodableVector3(x: 0, y: -1, z: 0), detectionMethod: .visionAutomatic, userConfirmed: true,
            createdAt: AnnotationEditorTestSupport.date, updatedAt: AnnotationEditorTestSupport.date,
            provenance: AnnotationProvenance(placementMethod: placement, classificationMethod: .userConfirmed, detectionMethod: .visionRectangle, estimated: true)
        )
    }

    func testAVentTheCameraMeasuredUnderAHigherCeilingIsNotMovedDown() throws {
        let geometry = try boxRoom()
        // A vaulted ceiling: the diffuser measured 0.5 m above the 2.5 m wall tops.
        XCTAssertNil(VentIntoRoom.move(try ceilingVentAnnotation(y: 3.0, placement: .visionProjection), geometry: geometry), "measured by the camera")
        XCTAssertNil(VentIntoRoom.move(try ceilingVentAnnotation(y: 3.0, placement: .lidarRaycast), geometry: geometry))
        // A few centimeters over the wall tops is the room's own ceiling: moved in, as task b85 does.
        let justOver = try XCTUnwrap(VentIntoRoom.move(try ceilingVentAnnotation(y: 2.55, placement: .visionProjection), geometry: geometry))
        XCTAssertTrue(justOver.isMoved)
        // Tapped on the room model above the walls: moved in, as before.
        let tapped = try XCTUnwrap(VentIntoRoom.move(try ceilingVentAnnotation(y: 3.0, placement: .roomModelTap), geometry: geometry))
        XCTAssertTrue(tapped.isMoved)
    }

    // MARK: VENT-8. A floor register the vent model saw is not called unlikely

    func testAFloorRegisterTheVentModelSawIsNotCalledUnlikely() {
        var register = HVACCandidate(
            center: CodableVector3(x: 0, y: 0.01, z: 0), normal: CodableVector3(x: 0, y: 1, z: 0), widthMeters: 0.30, heightMeters: 0.12,
            observationCount: 30, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.003, meanGrilleScore: 0.2,
            firstSeen: 0, lastSeen: 5, status: .stable
        )
        let score = HVACCandidateScore(total: 70, level: .high, surfaceContext: .floor)
        let context = RoomSpatialContext(floorY: 0, ceilingY: 2.5)
        let rectangleOnly = VentTypeRules.baseSuggestion(for: VentFeatureSummary(candidate: register, score: score, context: context, savedVents: [], imageLabels: [], recognizedText: []))
        XCTAssertEqual(rectangleOnly.likelihood, .unlikelyVent, "the rectangle search alone, as before")

        register.source = .detector
        register.seenByDetector = 30
        register.detectorConfidence = 0.95
        let seen = VentTypeRules.baseSuggestion(for: VentFeatureSummary(candidate: register, score: score, context: context, savedVents: [], imageLabels: [], recognizedText: []))
        XCTAssertNotEqual(seen.likelihood, .unlikelyVent)
        XCTAssertEqual(seen.suggestedType, .supply, "a register in the floor usually supplies air")
        for text in [seen.reason] {
            XCTAssertNil(text.range(of: "detector|model|score", options: [.regularExpression, .caseInsensitive]), text)
        }
    }

    // MARK: VENT-9. A vent placed by hand where the rules had hidden a candidate does not say "it was offered"

    func testAHandPlacedVentWhereTheRulesHidACandidateSaysWhy() throws {
        var hidden = inCeiling(x: 0, width: 0.6, height: 0.6, grille: 0.7, sightings: 20)
        hidden.status = .seenNotShown
        hidden.setAsideReason = .onFurniture
        let vent = HVACAnnotation(
            type: .supply, transform: try SpatialTransform(translation: SIMD3(0.02, 2.7, 0)), detectionMethod: .manual, userConfirmed: true,
            createdAt: AnnotationEditorTestSupport.date, updatedAt: AnnotationEditorTestSupport.date,
            provenance: AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
        let entry = HVACAnswerEntryBuilder.addedByHand(
            vent, candidates: [hidden], annotations: RoomAnnotations(roomID: UUID()), context: RoomSpatialContext(floorY: 0, ceilingY: 2.7),
            projectID: UUID(), roomID: UUID(), date: AnnotationEditorTestSupport.date
        )
        XCTAssertNotEqual(entry.hiddenReason, .wasOffered, "the rules had hidden it")
        XCTAssertEqual(entry.facts.setAsideReason, .onFurniture, "the rules' own reason is kept for the lab")
        let decoded = try JSONCoding.decoder().decode(HVACAnswerEntry.self, from: JSONCoding.encoder().encode(entry))
        XCTAssertEqual(decoded.facts.setAsideReason, .onFurniture)
    }

    // MARK: REV-6. A vent moved to another surface turns its direction with it

    func testAVentMovedToAnotherSurfaceTurnsItsDirectionWithIt() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let down = SIMD3<Float>(0, -1, 0)
        let saved = try await editor.addManualHVAC(
            type: .supply, transform: try SpatialTransform.planeAligned(center: SIMD3(0, 2.5, 0), normal: down), surfaceNormal: down,
            widthMeters: 0.3, heightMeters: 0.3, trackingQuality: .normal, now: AnnotationEditorTestSupport.date
        )
        var withDirection = saved
        withDirection.direction = CodableVector3(x: 0, y: -1, z: 0)
        try await editor.updateHVAC(withDirection, now: AnnotationEditorTestSupport.date)
        // Moved onto the west wall, facing into the room.
        let wall = SIMD3<Float>(1, 0, 0)
        let relocation = try XCTUnwrap(VentRelocation.relocate(withDirection, to: SIMD3(-2, 1.2, 0), normal: wall))
        XCTAssertTrue(relocation.clearsSize)
        try await editor.relocateHVAC(id: saved.id, to: relocation.transform, surfaceNormal: relocation.surfaceNormal, trackingQuality: .normal, clearsSize: relocation.clearsSize, now: AnnotationEditorTestSupport.date, placementMethod: .roomModelTap)
        let after = await editor.current.hvac
        let moved = try XCTUnwrap(after.first)
        XCTAssertNil(moved.widthMeters, "measured again on the new surface")
        let direction = try XCTUnwrap(moved.direction?.simd)
        XCTAssertGreaterThan(simd_dot(simd_normalize(direction), wall), 0.999, "straight out of the wall, as it was straight out of the ceiling")
    }

    // MARK: PRES-5. Turning a sampler or vent keeps "placed after the iPad found the room again"

    func testTurningKeepsTheVisitMark() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        await editor.setPlacesAfterRelocalization(true)
        let up = SIMD3<Float>(0, 1, 0)
        let vent = try await editor.addManualHVAC(
            type: .supply, transform: try SpatialTransform.planeAligned(center: SIMD3(0, 0.01, 0), normal: up), surfaceNormal: up,
            widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: AnnotationEditorTestSupport.date
        )
        XCTAssertEqual(vent.provenance.placedAfterRelocalization, true)
        // Later, in Review in 3D (no visit), it is only turned.
        await editor.setPlacesAfterRelocalization(false)
        var turned = vent.transform.simdMatrix
        turned = turned * simd_float4x4(simd_quatf(angle: 0.5, axis: SIMD3(0, 0, 1)))
        try await editor.moveHVAC(id: vent.id, to: try SpatialTransform(validating: turned), placementMethod: .roomModelTap, trackingQuality: .unknown, now: AnnotationEditorTestSupport.date)
        let after = await editor.current.hvac
        XCTAssertEqual(after.first?.provenance.placedAfterRelocalization, true, "nothing was placed, so the mark stays")
        // Moved by hand, it is placed anew: the mark goes.
        var moved = turned
        moved.columns.3 = SIMD4(0.5, 0.01, 0, 1)
        try await editor.moveHVAC(id: vent.id, to: try SpatialTransform(validating: moved), placementMethod: .roomModelTap, trackingQuality: .unknown, now: AnnotationEditorTestSupport.date)
        let later = await editor.current.hvac
        XCTAssertNil(later.first?.provenance.placedAfterRelocalization)
    }

    // MARK: PLACE-2. "I have a tripod" off reaches the advisor, as on the Diagnostics test screen

    /// Without a tripod the advisor's own rules apply (a low table is allowed), as on the Diagnostics test screen.
    func testNoTripodGivesTheSameSpotsAsTheAdvisorsOwnNoTripodRules() throws {
        let roomID = PlacementTestRooms.roomID
        // A low coffee table, 0.42 m: without a tripod the advisor relaxes the lowest intake for it.
        let geometry = try AirflowTestRooms.standardRoom(objects: [try AirflowTestRooms.object("table", center: SIMD3(1, 0.21, 1), size: SIMD3(1.2, 0.42, 0.6))])
        let annotations = RoomAnnotations(roomID: roomID, samplers: [], hvac: [try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 2.9, -2))])
        let request = PlacementSuggestionRequest.advise(
            roomID: roomID, geometry: geometry, annotations: annotations, samplerKind: "Apollo", standAvailable: false, now: PlacementTestRooms.date
        )
        let advisor = PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: geometry, annotations: annotations, samplerKind: "Apollo", standAvailable: false, now: PlacementTestRooms.date
        )
        XCTAssertFalse(advisor.suggestions.isEmpty, "the advisor finds a spot")
        XCTAssertEqual(request.suggestions.map(\.intakePosition), advisor.suggestions.filter { !$0.needsStand }.map(\.intakePosition))
        XCTAssertFalse(request.suggestions.contains { $0.needsStand })
    }

    // MARK: VENT-7. Settling a row settles every candidate the list folded into it

    func testTheSiblingPartsOfAJoinedRowAreFoundWithIt() throws {
        let left = inCeiling(x: 0.425, width: 0.17, height: 0.07, grille: 0.64, sightings: 50)
        let right = inCeiling(x: 0.575, width: 0.17, height: 0.07, grille: 0.64, sightings: 30)
        let elsewhere = inCeiling(x: 1.5, width: 0.17, height: 0.07, grille: 0.64, sightings: 30)
        let row = try XCTUnwrap(HVACCandidateSelection.select([left, right, elsewhere], rules: nil).kept.first { $0.id == left.id })
        XCTAssertEqual(row.widthMeters, 0.32, accuracy: 0.005, "the row is the whole register")
        XCTAssertEqual(HVACCandidateSelection.foldedInto(row, among: [left, right, elsewhere], rules: nil).map(\.id), [right.id])
    }

    // MARK: PIPE-5. A measurement's tap target is a thin box along its line

    func testAMeasurementsTapTargetIsAThinBoxAlongItsLine() {
        let a = SIMD3<Float>(1, 0.8, 1), b = SIMD3<Float>(3, 2.6, 4)
        let box = MeasurementTapTarget.box(from: a, to: b)
        XCTAssertEqual(box.size.y, simd_distance(a, b), accuracy: 1e-4, "as long as the measurement")
        XCTAssertEqual(box.size.x, MeasurementTapTarget.thicknessMeters, accuracy: 1e-6)
        XCTAssertEqual(box.size.z, MeasurementTapTarget.thicknessMeters, accuracy: 1e-6)
        let along = box.rotation.act(SIMD3<Float>(0, 1, 0))
        XCTAssertGreaterThan(abs(simd_dot(along, simd_normalize(b - a))), 0.9999, "turned onto the line")
        // A sampler in the middle of the old axis-aligned box, off the line, is not inside the new one.
        let sampler = SIMD3<Float>(2.5, 1.0, 1.5) - (a + b) / 2
        let local = box.rotation.inverse.act(sampler)
        XCTAssertFalse(abs(local.x) <= box.size.x / 2 && abs(local.y) <= box.size.y / 2 && abs(local.z) <= box.size.z / 2)
    }

    // MARK: PRES-6. "Straight out" chosen with the camera does not read "Custom" in Review in 3D

    func testStraightOutChosenOnTheCameraIsNotCustomInTheReview() throws {
        let geometry = try boxRoom()
        // A grille on the west wall whose placement ray read the louvers 30 degrees down from the wall's facing.
        let measured = simd_normalize(SIMD3<Float>(cos(Float.pi / 6), -sin(Float.pi / 6), 0))
        let transform = try SpatialTransform.planeAligned(center: SIMD3(-2, 1.8, 0.4), normal: measured)
        let camera = VentDirectionForm.newPlacement(transform: transform, normal: measured)
        let straightOut = VentDirectionMapping.storedValues(for: .straightOut, side: nil, frame: camera.frame)
        var vent = HVACAnnotation(
            type: .supply, transform: transform, surfaceNormal: CodableVector3(measured), detectionMethod: .manual, userConfirmed: true,
            createdAt: AnnotationEditorTestSupport.date, updatedAt: AnnotationEditorTestSupport.date,
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
        vent.direction = straightOut.direction
        vent.dischargePattern = straightOut.dischargePattern
        let review = VentDirectionForm(vent: vent, geometry: geometry)
        XCTAssertNotEqual(review.selection, .custom, "the person chose a direction the review can show")
    }

    // MARK: Review 2, M1. A saved vent's own scattered center hits stay away

    private func reviewCRegister() -> HVACCandidate {
        var made = HVACCandidate(
            center: CodableVector3(x: 0.55, y: 0.094, z: -1.45), normal: CodableVector3(simd_normalize(SIMD3<Float>(0.05, 0.674, 0.737))),
            widthMeters: 0.37, heightMeters: 0.24, observationCount: 21, positionSpreadMeters: 0.05,
            meanPlaneFitErrorMeters: 0.002, meanGrilleScore: 0.66, firstSeen: 0, lastSeen: 5, status: .stable
        )
        made.source = .detector
        made.boxSource = .detectorPlane
        made.seenByDetector = 21
        made.centerHitSightings = 21
        return made
    }

    func testASavedFloorRegistersOwnCenterHitsAreKeptAway() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        try await store.saveGeometry(try boxRoom(), projectID: projectID, roomID: roomID)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let register = reviewCRegister()
        let kept = try XCTUnwrap(HVACCandidateSelection.select([register], geometry: try boxRoom()).kept.first)
        XCTAssertEqual(kept.normal.simd, SIMD3(0, 1, 0), "laid on the floor by task 65's rule")
        _ = try await editor.confirmCandidate(kept, score: HVACCandidateScore(total: 80, level: .high, surfaceContext: .floor), type: .supply, now: AnnotationEditorTestSupport.date)
        let saved = await editor.current.hvac
        var tracker = HVACCandidateTracker(rejected: [], suppressedSpots: saved.map(HVACResolvedSpot.init(vent:)))
        for index in 0..<3 {
            var hit = HVACWorldObservation(
                center: SIMD3(0.55, 0.094, -1.45 + Float(index) * 0.01), normal: register.normal.simd, widthMeters: 0.37, heightMeters: 0.24,
                planeFitErrorMeters: 0, visionConfidence: 0.8, timestamp: TimeInterval(index), widthDirection: SIMD3(1, 0, 0)
            )
            hit.source = .detector
            hit.boxSource = .detectorPlane
            XCTAssertNil(tracker.ingest(hit), "its center hit \(index), 48 degrees from the saved facing")
        }
        // A candidate the list joined with it stays joined while it is saved.
        var joined = register
        joined.status = .seenNotShown
        joined.setAsideReason = .joinedWithConfirmedVent
        XCTAssertEqual(HVACConfirmedVentJoin.releasing([joined], vents: saved).released, [])
        // A join written by build 96 (by place only, any facing) stays joined too.
        var older = joined
        older.normal = CodableVector3(x: 0, y: 0, z: 1)
        XCTAssertEqual(HVACConfirmedVentJoin.releasing([older], vents: saved).released, [])
        XCTAssertEqual(HVACConfirmedVentJoin.releasing([older], vents: []).released.count, 1, "released once its vent is gone")
    }

    // MARK: Review 2, L2. Moved between opposite walls, out and down stays down

    func testAVentMovedToTheOppositeWallStillBlowsDown() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await AnnotationEditorTestSupport.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let west = SIMD3<Float>(1, 0, 0), east = SIMD3<Float>(-1, 0, 0)
        var vent = try await editor.addManualHVAC(
            type: .supply, transform: try SpatialTransform.planeAligned(center: SIMD3(-2, 2, 0), normal: west), surfaceNormal: west,
            widthMeters: nil, heightMeters: nil, trackingQuality: .normal, now: AnnotationEditorTestSupport.date
        )
        vent.direction = CodableVector3(x: 0.8, y: -0.6, z: 0)
        try await editor.updateHVAC(vent, now: AnnotationEditorTestSupport.date)
        try await editor.relocateHVAC(id: vent.id, to: try SpatialTransform.planeAligned(center: SIMD3(2, 2, 0), normal: east), surfaceNormal: east, trackingQuality: .normal, now: AnnotationEditorTestSupport.date)
        let after = await editor.current.hvac
        let direction = try XCTUnwrap(after.first?.direction?.simd)
        XCTAssertEqual(direction.y, -0.6, accuracy: 1e-4, "still out and down")
        XCTAssertEqual(direction.x, -0.8, accuracy: 1e-4, "out of the east wall")
    }

    // MARK: Review 2, L4. A supply with no surface is said to blow straight down, as it is drawn

    func testASupplyWithNoSurfaceIsSaidToBlowStraightDown() throws {
        let roomID = PlacementTestRooms.roomID
        let noSurface = try AirflowTestRooms.vent(.supply, at: SIMD3(-3, 2.9, -2), surfaceNormal: nil)
        let returnVent = try AirflowTestRooms.vent(.returnAir, at: SIMD3(3, 0.3, -2.9), surfaceNormal: SIMD3(0, 0, 1))
        let result = PlacementGuidanceAdvisor.advise(
            roomID: roomID, geometry: try AirflowTestRooms.standardRoom(), annotations: RoomAnnotations(roomID: roomID, samplers: [], hvac: [noSurface, returnVent]),
            samplerKind: "Apollo", now: PlacementTestRooms.date
        )
        XCTAssertTrue(result.notKnown.contains("Which way Supply 1 blows isn't set, so the suggestion takes it as blowing straight down."), result.notKnown.joined(separator: "\n"))
        XCTAssertEqual(result.ventLine, "Set which way the air blows for better spots.")
    }
}
