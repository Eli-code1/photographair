import XCTest
@testable import IndoorAirMapperCore

/// The contract additions of the vent type suggestion: stored record, provenance, confirm,
/// feature flag, and export.
final class VentTypeSuggestionRecordTests: XCTestCase {
    private typealias Support = AnnotationEditorTestSupport

    private let candidate = HVACCandidate(
        center: CodableVector3(x: 0, y: 2.98, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
        widthMeters: 0.61, heightMeters: 0.61, observationCount: 6, positionSpreadMeters: 0.02,
        meanPlaneFitErrorMeters: 0.005, meanGrilleScore: 0.8, firstSeen: 0, lastSeen: 3, status: .stable
    )
    private let score = HVACCandidateScore(total: 85, level: .high, surfaceContext: .ceiling)
    private let suggestion = VentTypeSuggestion(suggestedType: .supply, likelihood: .likelyVent, confidence: .medium, reason: "Square diffuser.", source: .appleIntelligence)

    // MARK: Record

    func testRecordAcceptedWhenTheChosenTypeIsTheSuggestedType() {
        let record = VentTypeSuggestionRecord(suggestion: suggestion, chosenType: .supply, suggestedAt: Support.date)
        XCTAssertTrue(record.acceptedByUser)
        XCTAssertEqual(record.classificationMethod, .aiSuggestedUserConfirmed)
        XCTAssertEqual(record.source, .appleIntelligence)
    }

    func testRecordNotAcceptedWhenThePersonChangedTheType() {
        let record = VentTypeSuggestionRecord(suggestion: suggestion, chosenType: .returnAir, suggestedAt: Support.date)
        XCTAssertFalse(record.acceptedByUser)
        XCTAssertEqual(record.classificationMethod, .userConfirmed)
    }

    func testKeepingASuggestedUnknownIsThePersonsOwnChoice() {
        var unknown = suggestion
        unknown.suggestedType = .unknown
        let record = VentTypeSuggestionRecord(suggestion: unknown, chosenType: .unknown, suggestedAt: Support.date)
        XCTAssertTrue(record.acceptedByUser)
        XCTAssertEqual(record.classificationMethod, .userConfirmed)
    }

    // MARK: Coding

    func testOldHVACAnnotationWithoutTypeSuggestionDecodes() throws {
        let hvac = try makeHVAC(typeSuggestion: nil)
        let data = try JSONCoding.encoder().encode(hvac)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(json.contains("typeSuggestion"))
        let decoded = try JSONCoding.decoder().decode(HVACAnnotation.self, from: data)
        XCTAssertNil(decoded.typeSuggestion)
        XCTAssertEqual(decoded, hvac)
    }

    func testHVACAnnotationWithTypeSuggestionRoundTrips() throws {
        let record = VentTypeSuggestionRecord(suggestion: suggestion, chosenType: .supply, suggestedAt: Support.date)
        let hvac = try makeHVAC(typeSuggestion: record)
        let data = try JSONCoding.encoder().encode(hvac)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"appleIntelligence\""), json)
        XCTAssertFalse(json.contains("Square diffuser"), "the reason text is never stored")
        let decoded = try JSONCoding.decoder().decode(HVACAnnotation.self, from: data)
        XCTAssertEqual(decoded.typeSuggestion, record)
    }

    func testOlderClassificationMethodsStillDecode() throws {
        for raw in ["userConfirmed", "userEntered", "unclassified", "aiSuggestedUserConfirmed"] {
            let decoded = try JSONCoding.decoder().decode(ClassificationMethod.self, from: Data("\"\(raw)\"".utf8))
            XCTAssertEqual(decoded.rawValue, raw)
        }
    }

    // MARK: Confirm

    func testConfirmWithAcceptedSuggestionStoresRecordAndProvenance() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let record = VentTypeSuggestionRecord(suggestion: suggestion, chosenType: .supply, suggestedAt: Support.date)

        let hvac = try await editor.confirmCandidate(candidate, score: score, type: .supply, typeSuggestion: record, now: Support.date)

        XCTAssertEqual(hvac.typeSuggestion, record)
        XCTAssertEqual(hvac.provenance.classificationMethod, .aiSuggestedUserConfirmed)
        let stored = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        XCTAssertEqual(stored.hvac.first?.typeSuggestion, record)
    }

    func testConfirmRecomputesAcceptedFromTheSavedType() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        // A stale record says accepted, but the person saved another type.
        let stale = VentTypeSuggestionRecord(suggestion: suggestion, chosenType: .supply, suggestedAt: Support.date)

        let hvac = try await editor.confirmCandidate(candidate, score: score, type: .exhaust, typeSuggestion: stale, now: Support.date)

        XCTAssertEqual(hvac.typeSuggestion?.acceptedByUser, false)
        XCTAssertEqual(hvac.provenance.classificationMethod, .userConfirmed)
    }

    func testConfirmWithoutSuggestionIsUnchanged() async throws {
        let store = InMemoryProjectStore()
        let (projectID, roomID) = try await Support.makeProjectAndRoom(in: store)
        let editor = AnnotationEditor(store: store, projectID: projectID, roomID: roomID)
        let hvac = try await editor.confirmCandidate(candidate, score: score, type: .supply, now: Support.date)
        XCTAssertNil(hvac.typeSuggestion)
        XCTAssertEqual(hvac.provenance.classificationMethod, .userConfirmed)
    }

    // MARK: Feature flag

    func testVentTypeSuggestionIsOnByDefault() {
        XCTAssertTrue(FeatureFlags.defaults.ventTypeSuggestion)
    }

    func testSnapshotWithoutTheKeyDecodesItAsOn() throws {
        let json = """
        {"schemaVersion": 1, "flags": {"automaticHVACDetection": false}, "developerDiagnostics": false}
        """
        let snapshot = try XCTUnwrap(FeatureFlagSnapshot.decode(Data(json.utf8)))
        XCTAssertTrue(snapshot.flags.ventTypeSuggestion)
        XCTAssertFalse(snapshot.flags.automaticHVACDetection)
    }

    func testSnapshotRoundTripsTheFlagWhenOff() throws {
        var flags = FeatureFlags.defaults
        flags.ventTypeSuggestion = false
        let data = try JSONCoding.encoder().encode(FeatureFlagSnapshot(flags: flags))
        XCTAssertEqual(FeatureFlagSnapshot.decode(data)?.flags.ventTypeSuggestion, false)
    }

    func testLegacyBareFlagsWithoutTheKeyStillDecode() throws {
        let json = """
        {"automaticHVACDetection": false, "qualitativeAirflow": true, "airflowStreamlines": true, "hvacTrainingDataCapture": true, "worldMapPersistence": false}
        """
        let snapshot = try XCTUnwrap(FeatureFlagSnapshot.decodeLegacyFlags(Data(json.utf8)))
        XCTAssertTrue(snapshot.flags.hvacTrainingDataCapture)
        XCTAssertTrue(snapshot.flags.ventTypeSuggestion)
    }

    // MARK: Export

    func testExportedHVACContainsTheSuggestion() throws {
        let record = VentTypeSuggestionRecord(suggestion: suggestion, chosenType: .returnAir, suggestedAt: Support.date)
        let exported = ExportHVAC(try makeHVAC(typeSuggestion: record))
        let object = try jsonObject(exported)
        let exportedRecord = try XCTUnwrap(object["typeSuggestion"] as? [String: Any])
        XCTAssertEqual(exportedRecord["suggestedType"] as? String, "supply")
        XCTAssertEqual(exportedRecord["source"] as? String, "appleIntelligence")
        XCTAssertEqual(exportedRecord["acceptedByUser"] as? Bool, false)
        XCTAssertEqual(exportedRecord["confidence"] as? String, "medium")
        XCTAssertNil(exportedRecord["reason"])
    }

    func testExportedHVACWithoutSuggestionHasExplicitNull() throws {
        let object = try jsonObject(ExportHVAC(try makeHVAC(typeSuggestion: nil)))
        XCTAssertTrue(object.keys.contains("typeSuggestion"))
        XCTAssertTrue(object["typeSuggestion"] is NSNull)
    }

    func testReadmeExplainsTheSuggestion() {
        // The README breaks its lines at 90 characters, so a sentence can span two lines.
        let text = ExportReadme.text(projectName: "P", appVersion: "1", exportedAt: Support.date)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(text.contains("typeSuggestion"))
        XCTAssertTrue(text.contains("aiSuggestedUserConfirmed"))
        XCTAssertTrue(text.contains("suggested by software and confirmed or changed by a person"))
        XCTAssertTrue(text.contains("The suggestion is not a measurement"))
        XCTAssertFalse(text.contains("—"))
    }

    // MARK: Helpers

    private func makeHVAC(typeSuggestion: VentTypeSuggestionRecord?) throws -> HVACAnnotation {
        HVACAnnotation(
            type: .supply, transform: try Support.transform(x: 1, y: 2.9),
            widthMeters: 0.6, heightMeters: 0.6, detectionMethod: .visionAutomatic, detectionScore: 70,
            userConfirmed: true, createdAt: Support.date, updatedAt: Support.date,
            provenance: AnnotationProvenance(placementMethod: .visionProjection, classificationMethod: .userConfirmed, detectionMethod: .visionRectangle, estimated: true),
            typeSuggestion: typeSuggestion
        )
    }

    private func jsonObject(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONCoding.encoder().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
