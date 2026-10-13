import XCTest
import simd
@testable import IndoorAirMapperCore

final class ModelCodingTests: XCTestCase {
    // Whole seconds, because JSONCoding writes ISO 8601 without fractional seconds.
    private let created = Date(timeIntervalSince1970: 1_790_000_000)
    private let updated = Date(timeIntervalSince1970: 1_790_000_600)

    private func roundTrip<T: Codable>(_ value: T) throws -> T {
        let data = try JSONCoding.encoder().encode(value)
        return try JSONCoding.decoder().decode(T.self, from: data)
    }

    private func jsonString<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try JSONCoding.encoder().encode(value), as: UTF8.self)
    }

    private func jsonObject<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONCoding.encoder().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private var provenance: AnnotationProvenance {
        AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false, trackingQualityAtPlacement: .normal)
    }

    private func makeSampler() throws -> SamplerAnnotation {
        SamplerAnnotation(
            samplerID: "TEST-001",
            samplerType: "AerosolSense",
            transform: try SpatialTransform(translation: SIMD3(1.25, 1.1, -2.5)),
            surfaceNormal: CodableVector3(x: 0, y: 1, z: 0),
            intakeHeightMeters: 1.1,
            cartridgeID: "CART-42",
            notes: "Near window, \"drafty\", 2nd shelf",
            createdAt: created,
            updatedAt: updated,
            provenance: provenance
        )
    }

    private func makeHVAC(type: HVACType = .supply) throws -> HVACAnnotation {
        HVACAnnotation(
            type: type,
            transform: try SpatialTransform(translation: SIMD3(0, 2.7, 0)),
            widthMeters: 0.6,
            heightMeters: 0.6,
            surfaceNormal: CodableVector3(x: 0, y: -1, z: 0),
            direction: CodableVector3(x: 0, y: -1, z: 0),
            dischargePattern: .fourWay,
            detectionMethod: .visionAutomatic,
            detectionScore: 78,
            userConfirmed: true,
            notes: "Ceiling diffuser",
            createdAt: created,
            updatedAt: updated,
            provenance: AnnotationProvenance(placementMethod: .visionProjection, classificationMethod: .userConfirmed, detectionMethod: .visionRectangle, estimated: false)
        )
    }

    private func makeAnnotations() throws -> RoomAnnotations {
        let roomID = UUID()
        var annotations = RoomAnnotations(roomID: roomID)
        annotations.samplers = [try makeSampler()]
        annotations.hvac = [try makeHVAC(), try makeHVAC(type: .returnAir)]
        annotations.photos = [PhotoAnnotation(roomID: roomID, relativePath: "photos/001.heic", category: .hvac, note: "Return grille", capturedAt: created, cameraTransform: .identity)]
        annotations.measurements = [MeasurementAnnotation(label: "Vent width", pointA: CodableVector3(x: 0, y: 0, z: 0), pointB: CodableVector3(x: 0.6, y: 0, z: 0), createdAt: created, provenance: provenance)]
        annotations.referencePoints = [ReferencePointAnnotation(label: "Door hinge", transform: try SpatialTransform(translation: SIMD3(2, 0, 1)), notes: "Left hinge", createdAt: created, provenance: provenance)]
        annotations.rejectedHVACCandidates = [RejectedHVACCandidate(center: CodableVector3(x: 1, y: 1.5, z: -3), widthMeters: 0.3, heightMeters: 0.3, rejectedAt: created)]
        return annotations
    }

    private func makeProject() -> Project {
        Project(name: "Engineering 214", site: "Main campus", investigator: "E. O'Connor", date: created, notes: "Morning visit", roomIDs: [UUID(), UUID()], createdAt: created, updatedAt: updated)
    }

    private func makeRoom() -> RoomRecord {
        RoomRecord(
            projectID: UUID(),
            name: "Room 214",
            roomNumber: "214",
            building: "Engineering",
            floor: "2",
            approximateOccupancy: 24,
            activity: "Lecture",
            notes: "Windows sealed",
            doorState: .closed,
            windowState: .partiallyOpen,
            hvacOperatingState: .on,
            scanStatus: .complete,
            geometrySource: .roomPlan,
            scanCompletedAt: updated,
            createdAt: created,
            updatedAt: updated
        )
    }

    private func makeGeometry() throws -> RoomGeometry {
        let wall = RoomSurface(kind: .wall, transform: try SpatialTransform(translation: SIMD3(0, 1.25, -3)), dimensions: CodableVector3(x: 6, y: 2.5, z: 0), confidence: .high)
        let door = RoomSurface(kind: .door, transform: try SpatialTransform(translation: SIMD3(1, 1, -3)), dimensions: CodableVector3(x: 0.9, y: 2, z: 0), confidence: .medium, doorIsOpen: true, parentID: wall.id)
        let table = RoomObject(category: "table", transform: try SpatialTransform(translation: SIMD3(0, 0.4, 0)), dimensions: CodableVector3(x: 1.5, y: 0.75, z: 0.8), confidence: .low)
        return RoomGeometry(source: .roomPlan, surfaces: [wall, door], objects: [table], capturedAt: created)
    }

    private func makeAirflow() -> AirflowDocument {
        var document = AirflowDocument(roomID: UUID())
        document.settings = AirflowSettings(isEnabled: true, disclaimerAcknowledged: true, showStreamlines: false, gridResolutionMeters: 0.25)
        let hvacID = UUID()
        document.estimate = AirflowEstimate(
            arrows: [AirflowArrow(hvacID: hvacID, kind: .supplyDischarge, origin: CodableVector3(x: 0, y: 2.7, z: 0), direction: CodableVector3(x: 0, y: -1, z: 0))],
            streamlines: [AirflowStreamline(sourceHVACID: hvacID, points: [CodableVector3(x: 0, y: 2.7, z: 0), CodableVector3(x: 0.2, y: 2.4, z: 0)], termination: .hitWall)],
            generatedAt: created
        )
        return document
    }

    // MARK: Round trips

    func testSamplerAnnotationRoundTrip() throws {
        let value = try makeSampler()
        XCTAssertEqual(try roundTrip(value), value)
    }

    func testHVACAnnotationRoundTrip() throws {
        let value = try makeHVAC()
        XCTAssertEqual(try roundTrip(value), value)
    }

    func testRoomAnnotationsRoundTrip() throws {
        let value = try makeAnnotations()
        XCTAssertEqual(try roundTrip(value), value)
    }

    func testRoomRecordRoundTrip() throws {
        let value = makeRoom()
        XCTAssertEqual(try roundTrip(value), value)
    }

    func testProjectRoundTrip() throws {
        let value = makeProject()
        XCTAssertEqual(try roundTrip(value), value)
    }

    func testRoomGeometryRoundTrip() throws {
        let value = try makeGeometry()
        XCTAssertEqual(try roundTrip(value), value)
    }

    func testAirflowDocumentRoundTrip() throws {
        let value = makeAirflow()
        XCTAssertEqual(try roundTrip(value), value)
    }

    func testFeatureFlagsRoundTripAndDefaults() throws {
        let flags = FeatureFlags.defaults
        XCTAssertTrue(flags.automaticHVACDetection)
        XCTAssertTrue(flags.qualitativeAirflow)
        XCTAssertTrue(flags.airflowStreamlines)
        XCTAssertFalse(flags.hvacTrainingDataCapture)
        XCTAssertTrue(flags.worldMapPersistence)
        XCTAssertEqual(try roundTrip(flags), flags)
    }

    func testHVACCandidateRoundTrip() throws {
        let candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.7, z: 0),
            normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.6,
            heightMeters: 0.6,
            observationCount: 5,
            positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.01,
            meanGrilleScore: 0.8,
            firstSeen: 10,
            lastSeen: 12.5,
            status: .stable
        )
        XCTAssertEqual(try roundTrip(candidate), candidate)
    }

    // MARK: Schema version

    func testRootDocumentsContainSchemaVersionOne() throws {
        XCTAssertTrue(try jsonString(makeAnnotations()).contains(#""schemaVersion" : 1"#))
        XCTAssertTrue(try jsonString(makeRoom()).contains(#""schemaVersion" : 1"#))
        XCTAssertTrue(try jsonString(makeProject()).contains(#""schemaVersion" : 1"#))
        XCTAssertTrue(try jsonString(makeGeometry()).contains(#""schemaVersion" : 1"#))
        // Task 50: airflow.json has its own version. Task 74: version 4, the jet picture.
        XCTAssertTrue(try jsonString(makeAirflow()).contains(#""schemaVersion" : 4"#))
    }

    func testRootDocumentsStateMetersAsCoordinateUnits() throws {
        XCTAssertEqual(try jsonObject(makeAnnotations())["coordinateUnits"] as? String, "meters")
        XCTAssertEqual(try jsonObject(makeGeometry())["coordinateUnits"] as? String, "meters")
    }

    // MARK: HVAC encoding

    func testReturnAirEncodesAsReturnAirAndReservedFieldsAreAbsent() throws {
        let hvac = try makeHVAC(type: .returnAir)
        XCTAssertTrue(try jsonString(hvac).contains(#""returnAir""#))

        let object = try jsonObject(hvac)
        for key in ["measuredVelocityMetersPerSecond", "measuredFlowCFM", "temperatureCelsius", "pressurePascals"] {
            XCTAssertTrue(object[key] == nil || object[key] is NSNull, "\(key) should be absent or null")
        }
    }

    func testHVACAreaIsWidthTimesHeightOnlyWhenBothExist() throws {
        var hvac = try makeHVAC()
        hvac.widthMeters = 0.5
        hvac.heightMeters = 0.4
        XCTAssertEqual(try XCTUnwrap(hvac.areaSquareMeters), 0.2, accuracy: 1e-12)
        hvac.heightMeters = nil
        XCTAssertNil(hvac.areaSquareMeters)
    }

    // MARK: Provenance

    func testProvenanceEncodesRequiredKeys() throws {
        let object = try jsonObject(provenance)
        for key in ["placementMethod", "classificationMethod", "detectionMethod", "estimated"] {
            XCTAssertNotNil(object[key], "missing \(key)")
        }
        XCTAssertEqual(object["placementMethod"] as? String, "lidarRaycast")
    }

    func testProvenanceTrackingQualityDefaultsToUnknown() {
        let value = AnnotationProvenance(placementMethod: .manualEntry, classificationMethod: .userEntered, detectionMethod: .notApplicable, estimated: true)
        XCTAssertEqual(value.trackingQualityAtPlacement, .unknown)
    }

    func testAirflowEstimateProvenanceIsQualitativeAndEstimated() throws {
        let estimate = AirflowEstimate(arrows: [], streamlines: [], generatedAt: created)
        let object = try jsonObject(estimate)
        let provenance = try XCTUnwrap(object["provenance"] as? [String: Any])

        XCTAssertEqual(provenance["method"] as? String, "qualitativeJetAndDraw", "task 74")
        XCTAssertEqual(provenance["estimated"] as? Bool, true)
        XCTAssertEqual(provenance["measured"] as? Bool, false)
        XCTAssertEqual(object["label"] as? String, "Estimated Air Movement")
    }

    func testAirflowDocumentDefaults() {
        let document = AirflowDocument(roomID: UUID())
        XCTAssertEqual(document.schemaVersion, AirflowDocument.currentSchemaVersion, "task 50")
        XCTAssertNil(document.estimate)
        XCTAssertFalse(document.settings.isEnabled)
        XCTAssertFalse(document.settings.disclaimerAcknowledged)
        XCTAssertTrue(document.settings.showStreamlines)
        XCTAssertEqual(document.settings.gridResolutionMeters, 0.35)
    }

    // MARK: Measurement

    func testMeasurementDistanceIsComputedAndEncoded() throws {
        let measurement = MeasurementAnnotation(pointA: CodableVector3(x: 0, y: 0, z: 0), pointB: CodableVector3(x: 3, y: 4, z: 0), createdAt: created, provenance: provenance)
        XCTAssertEqual(measurement.distanceMeters, 5)

        let object = try jsonObject(measurement)
        XCTAssertEqual((object["distanceMeters"] as? NSNumber)?.doubleValue, 5)
        XCTAssertEqual(try roundTrip(measurement), measurement)
    }

    // MARK: Defaults

    func testEmptyAnnotationsForRoom() {
        let roomID = UUID()
        let annotations = RoomAnnotations(roomID: roomID)
        XCTAssertEqual(annotations.roomID, roomID)
        XCTAssertEqual(annotations.schemaVersion, 1)
        XCTAssertEqual(annotations.coordinateUnits, "meters")
        XCTAssertTrue(annotations.samplers.isEmpty)
        XCTAssertTrue(annotations.hvac.isEmpty)
        XCTAssertTrue(annotations.photos.isEmpty)
        XCTAssertTrue(annotations.measurements.isEmpty)
        XCTAssertTrue(annotations.referencePoints.isEmpty)
        XCTAssertTrue(annotations.rejectedHVACCandidates.isEmpty)
    }

    func testRoomRecordStateDefaultsToUnknownAndNotScanned() {
        let room = RoomRecord(projectID: UUID(), name: "Lab", createdAt: created, updatedAt: created)
        XCTAssertEqual(room.doorState, .unknown)
        XCTAssertEqual(room.windowState, .unknown)
        XCTAssertEqual(room.hvacOperatingState, .unknown)
        XCTAssertEqual(room.scanStatus, .notScanned)
        XCTAssertNil(room.geometrySource)
    }

    // MARK: Encoder safety

    func testEncoderRefusesNaN() throws {
        XCTAssertThrowsError(try JSONCoding.encoder().encode([Double.nan]))
        var hvac = try makeHVAC()
        hvac.widthMeters = .nan
        XCTAssertThrowsError(try JSONCoding.encoder().encode(hvac))
    }
}
