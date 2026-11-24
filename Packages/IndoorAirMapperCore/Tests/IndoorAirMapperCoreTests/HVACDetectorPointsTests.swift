import XCTest
import simd
@testable import IndoorAirMapperCore

/// Task 60, point 1: the trained detector's best confidence gives points by degree, it is kept in
/// the file and the answers, and the detector's label feeds the type suggestion.
final class HVACDetectorPointsTests: XCTestCase {
    private func candidate(confidence: Double? = nil, seenByDetector: Int = 0, shape: HVACCandidateShape = .rectangle) -> HVACCandidate {
        var made = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.5, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0), widthMeters: 0.3, heightMeters: 0.3,
            observationCount: 8, positionSpreadMeters: 0.02, meanPlaneFitErrorMeters: 0.005, firstSeen: 0, lastSeen: 4, status: .stable
        )
        made.detectorConfidence = confidence
        made.seenByDetector = seenByDetector
        made.shape = shape
        return made
    }

    private func observation(timestamp: TimeInterval, source: HVACCandidateSource, confidence: Float) -> HVACWorldObservation {
        var observation = HVACWorldObservation(
            center: SIMD3(1, 2.7, -1), normal: SIMD3(0, -1, 0), widthMeters: 0.6, heightMeters: 0.6, planeFitErrorMeters: 0.005,
            visionConfidence: confidence, timestamp: timestamp, widthDirection: SIMD3(1, 0, 0)
        )
        observation.source = source
        if source == .detector { observation.shape = .square }
        return observation
    }

    // MARK: - The points

    func testTheNumbersAreTheControllers() {
        // Task 80: chosen on the new model's validation pictures, never the test buildings (ledger 2026-11-24).
        XCTAssertEqual(HVACDetectorSettings.confidenceForNoPoints, 0.5)
        XCTAssertEqual(HVACDetectorSettings.confidenceForAllPoints, 0.75)
        XCTAssertEqual(HVACDetectorSettings.detectorPoints, 20)
    }

    func testThePointsGrowByDegreeFromTheBestConfidence() {
        XCTAssertEqual(HVACCandidateScorer.detectorPoints(0.5), 0)
        XCTAssertEqual(HVACCandidateScorer.detectorPoints(0.625), 10)
        XCTAssertEqual(HVACCandidateScorer.detectorPoints(0.75), 20)
        XCTAssertEqual(HVACCandidateScorer.detectorPoints(1.0), 20)
        XCTAssertEqual(HVACCandidateScorer.detectorPoints(nil), 0)
        XCTAssertEqual(HVACCandidateScorer.detectorPoints(.nan), 0)
    }

    func testTheScoreGetsThePointsAndNeverLosesAny() {
        let context = RoomSpatialContext(floorY: 0, ceilingY: 2.6)
        let scorer = HVACCandidateScorer()
        let never = scorer.score(candidate(), context: context)
        XCTAssertNil(never.components["ventDetector"], "a candidate the detector never saw loses nothing")
        for (confidence, points) in [(0.5, 0), (0.625, 10), (0.75, 20), (1.0, 20)] {
            let seen = scorer.score(candidate(confidence: confidence, seenByDetector: 3, shape: .square), context: context)
            XCTAssertEqual(seen.components["ventDetector"], points == 0 ? nil : points, "\(confidence)")
            XCTAssertEqual(seen.components.filter { $0.key != "ventDetector" }, never.components, "nothing else changes")
        }
    }

    // MARK: - The tracker keeps the best

    func testTheTrackerKeepsTheDetectorsBestConfidenceOnly() throws {
        var tracker = HVACCandidateTracker()
        tracker.ingest(observation(timestamp: 0, source: .rectangle, confidence: 1.0))
        XCTAssertNil(tracker.candidates.first?.detectorConfidence, "a rectangle's confidence is not the detector's")
        tracker.ingest(observation(timestamp: 1, source: .detector, confidence: 0.62))
        tracker.ingest(observation(timestamp: 2, source: .detector, confidence: 0.81))
        tracker.ingest(observation(timestamp: 3, source: .detector, confidence: 0.55))
        let seen = try XCTUnwrap(tracker.candidates.first)
        XCTAssertEqual(tracker.candidates.count, 1)
        XCTAssertEqual(try XCTUnwrap(seen.detectorConfidence), 0.81, accuracy: 1e-6)
        XCTAssertEqual(seen.seenByDetector, 3)
    }

    // MARK: - The file and the answers

    func testTheFileKeepsTheConfidenceAndOlderFilesReadAsBefore() throws {
        let seen = candidate(confidence: 0.83, seenByDetector: 2, shape: .round)
        let data = try JSONCoding.encoder().encode(seen)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(object["detectorConfidence"] as? Double), 0.83, accuracy: 1e-9)
        XCTAssertEqual(try JSONCoding.decoder().decode(HVACCandidate.self, from: data), seen)

        object["detectorConfidence"] = nil
        let older = try JSONCoding.decoder().decode(HVACCandidate.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(older.detectorConfidence)

        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(candidate())) as? [String: Any])
        XCTAssertNil(plain["detectorConfidence"], "never seen by the detector: not written")
        let rectangle = candidate()
        XCTAssertEqual(try JSONCoding.decoder().decode(HVACCandidate.self, from: JSONCoding.encoder().encode(rectangle)), rectangle)
    }

    func testTheAnswersKeepTheConfidenceAndTheReadmeSaysIt() throws {
        let context = RoomSpatialContext(floorY: 0, ceilingY: 2.5)
        let facts = HVACAnswerEntryBuilder.facts(of: candidate(confidence: 0.77, seenByDetector: 2), surface: .ceiling, context: context)
        XCTAssertEqual(try XCTUnwrap(facts.detectorConfidence), 0.77, accuracy: 1e-9)
        let decoded = try JSONCoding.decoder().decode(HVACAnswerFacts.self, from: JSONCoding.encoder().encode(facts))
        XCTAssertEqual(try XCTUnwrap(decoded.detectorConfidence), 0.77, accuracy: 1e-9)

        let without = HVACAnswerEntryBuilder.facts(of: candidate(), surface: .ceiling, context: context)
        XCTAssertNil(without.detectorConfidence)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONCoding.encoder().encode(without)) as? [String: Any])
        XCTAssertNil(written["detectorConfidence"])
        let older = try JSONCoding.decoder().decode(HVACAnswerFacts.self, from: Data(#"{"surfaceContext":"ceiling"}"#.utf8))
        XCTAssertNil(older.detectorConfidence)

        let readme = ExportReadme.text(projectName: "Test", appVersion: "1", exportedAt: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(readme.contains("detectorConfidence"))
    }

    // MARK: - The type suggestion from the detector's shape

    private func suggestion(_ shape: HVACCandidateShape, surface: HVACSurfaceContext, width: Double = 0.4, height: Double = 0.4) -> VentTypeSuggestion {
        var features = VentFeatureSummary(surfaceContext: surface, widthMeters: width, heightMeters: height)
        features.detectedShape = shape
        return RuleBasedVentTypeSuggester().suggestion(for: features)
    }

    func testTheSummaryTakesTheShapeOnlyFromTheDetector() {
        let score = HVACCandidateScore(total: 50, level: .medium, surfaceContext: .ceiling)
        let context = RoomSpatialContext()
        let seen = VentFeatureSummary(candidate: candidate(confidence: 0.8, seenByDetector: 2, shape: .round), score: score, context: context, savedVents: [], imageLabels: [], recognizedText: [])
        XCTAssertEqual(seen.detectedShape, .round)
        let rectangle = VentFeatureSummary(candidate: candidate(), score: score, context: context, savedVents: [], imageLabels: [], recognizedText: [])
        XCTAssertNil(rectangle.detectedShape)
        XCTAssertFalse(rectangle.promptDescription.contains("detector"), "without the detector the prompt is as before")
        XCTAssertTrue(seen.promptDescription.contains("Vent detector: a round diffuser."))
    }

    func testDiffuserShapesSuggestASupply() {
        // A round diffuser of 0.4 m on the ceiling: the rectangle rules would only call it square.
        for shape in [HVACCandidateShape.square, .round, .slot] {
            let made = suggestion(shape, surface: .ceiling)
            XCTAssertEqual(made.suggestedType, .supply, shape.rawValue)
            XCTAssertEqual(made.likelihood, .likelyVent)
            XCTAssertEqual(made.confidence, .medium, "rules never go above medium")
            XCTAssertEqual(made.source, .rules)
        }
        // A size the rectangle rules have no word for still gets a supply from a round label.
        XCTAssertEqual(suggestion(.round, surface: .ceiling, width: 0.2, height: 0.2).suggestedType, .supply)
        XCTAssertEqual(suggestion(.round, surface: .unknown, width: 0.2, height: 0.2).suggestedType, .supply)
    }

    func testFloorAndWallGoByTheSurface() {
        XCTAssertEqual(suggestion(.floor, surface: .floor).suggestedType, .supply, "a register on the floor")
        XCTAssertEqual(suggestion(.wall, surface: .floor).suggestedType, .supply)
        XCTAssertEqual(suggestion(.floor, surface: .upperWall).suggestedType, .returnAir)
        XCTAssertEqual(suggestion(.wall, surface: .lowerWall).suggestedType, .returnAir, "a grille in a wall")
        XCTAssertEqual(suggestion(.wall, surface: .ceiling).suggestedType, .returnAir)
        // Without a known surface the label says which.
        XCTAssertEqual(suggestion(.floor, surface: .unknown).suggestedType, .supply)
        XCTAssertEqual(suggestion(.wall, surface: .unknown).suggestedType, .returnAir)
        // A furniture top stays as the rules have it.
        XCTAssertEqual(suggestion(.floor, surface: .furnitureHeightSurface).suggestedType, .unknown)
    }

    func testAFanSuggestsAnExhaust() {
        XCTAssertEqual(suggestion(.fan, surface: .ceiling).suggestedType, .exhaust)
        XCTAssertEqual(suggestion(.fan, surface: .upperWall).suggestedType, .exhaust)
    }

    func testWhatIsNotAVentStillWinsAndNoLabelIsAsBefore() {
        var window = VentFeatureSummary(surfaceContext: .ceiling, widthMeters: 0.4, heightMeters: 0.4, imageLabels: [.init(name: "window", strength: .strong)])
        window.detectedShape = .round
        XCTAssertEqual(RuleBasedVentTypeSuggester().suggestion(for: window).suggestedType, .unknown)
        let plain = VentFeatureSummary(surfaceContext: .ceiling, widthMeters: 0.4, heightMeters: 0.4)
        var rectangle = plain
        rectangle.detectedShape = .rectangle
        XCTAssertEqual(RuleBasedVentTypeSuggester().suggestion(for: rectangle), RuleBasedVentTypeSuggester().suggestion(for: plain))
    }

    func testTheReasonsAndTheBecauseLineNameTheDetector() {
        for shape in [HVACCandidateShape.square, .round, .slot, .floor, .wall, .fan] {
            let reason = suggestion(shape, surface: .unknown).reason
            XCTAssertTrue(reason.hasPrefix("The vent detector saw"), reason)
            XCTAssertFalse(reason.contains("\u{2014}"))
        }
        var features = VentFeatureSummary(surfaceContext: .ceiling, widthMeters: 0.4, heightMeters: 0.4)
        features.detectedShape = .slot
        XCTAssertEqual(VentSuggestionText.shortSuggestedBecause(features), "Suggested because: on the ceiling, seen by the vent detector as a slot diffuser")
    }
}
