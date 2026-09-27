import XCTest
@testable import IndoorAirMapperCore

final class VentFeatureSummaryTests: XCTestCase {
    private typealias Label = VentFeatureSummary.ImageLabel

    private func richSummary() -> VentFeatureSummary {
        VentFeatureSummary(
            surfaceContext: .ceiling, widthMeters: 0.61, heightMeters: 0.6,
            heightAboveFloorMeters: 2.7, roomHeightMeters: 2.75, grilleScore: 0.87,
            imageLabels: [Label(name: "light", strength: .weak), Label(name: "grill", strength: .strong)],
            recognizedText: ["87%", "Room 214"],
            otherVents: [VentFeatureSummary.NearbyVent(type: .returnAir, distanceMeters: 2.345)]
        )
    }

    func testPromptDescriptionIsDeterministic() {
        XCTAssertEqual(richSummary().promptDescription, richSummary().promptDescription)
    }

    func testPromptDescriptionHasNoPercentAfterADigit() {
        let text = richSummary().promptDescription
        XCTAssertNil(text.range(of: #"\d\s*%"#, options: .regularExpression), text)
    }

    func testPromptDescriptionNeverShowsGrilleScoreAsANumber() {
        let text = richSummary().promptDescription
        XCTAssertFalse(text.contains("0.87"), text)
        XCTAssertTrue(text.contains("strong"), text)
    }

    func testPromptDescriptionUsesDotDecimalsAndPlainWords() {
        let text = richSummary().promptDescription
        XCTAssertTrue(text.contains("ceiling"), text)
        XCTAssertTrue(text.contains("0.61 m by 0.60 m"), text)
        XCTAssertTrue(text.contains("2.70 m above the floor"), text)
        XCTAssertTrue(text.contains("return"), text)
        XCTAssertTrue(text.contains("2.3 m"), text)
    }

    func testPromptDescriptionForEmptySummarySaysWhatIsUnknown() {
        let text = VentFeatureSummary(surfaceContext: .unknown).promptDescription
        XCTAssertTrue(text.contains("not known"), text)
        XCTAssertFalse(text.isEmpty)
    }

    func testLabelsAreCappedAtEightStrongestFirst() {
        let labels = (0..<12).map { Label(name: "label\($0)", strength: $0 == 11 ? .strong : .weak) }
        let summary = VentFeatureSummary(surfaceContext: .ceiling, imageLabels: labels)
        XCTAssertEqual(summary.imageLabels.count, 8)
        XCTAssertEqual(summary.imageLabels.first?.name, "label11")
    }

    func testRecognizedTextIsCappedTrimmedAndShortened() {
        let long = String(repeating: "a", count: 200)
        let summary = VentFeatureSummary(surfaceContext: .ceiling, recognizedText: ["  EXIT \n", "", long, "b", "c", "d", "e", "f"])
        XCTAssertEqual(summary.recognizedText.count, 5)
        XCTAssertEqual(summary.recognizedText.first, "EXIT")
        XCTAssertTrue(summary.recognizedText.allSatisfy { $0.count <= VentTypeRuleConstants.maximumRecognizedTextLength })
    }

    func testBuiltFromCandidateUsesRoomHeightsAndNearbySavedVents() throws {
        let candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 2.7, z: 0), normal: CodableVector3(x: 0, y: -1, z: 0),
            widthMeters: 0.6, heightMeters: 0.6, observationCount: 6, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.01, meanGrilleScore: 0.4, firstSeen: 0, lastSeen: 3, status: .stable
        )
        let score = HVACCandidateScore(total: 70, level: .high, surfaceContext: .ceiling)
        let near = HVACAnnotation(
            type: .supply, transform: try SpatialTransform(translation: SIMD3<Float>(2, 2.7, 0)),
            detectionMethod: .manual, userConfirmed: true,
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
        var far = near
        far.id = UUID()
        far.transform = try SpatialTransform(translation: SIMD3<Float>(40, 2.7, 0))

        let summary = VentFeatureSummary(
            candidate: candidate, score: score, context: RoomSpatialContext(floorY: 0, ceilingY: 2.75),
            savedVents: [far, near], imageLabels: [], recognizedText: []
        )

        XCTAssertEqual(summary.surfaceContext, .ceiling)
        XCTAssertEqual(try XCTUnwrap(summary.heightAboveFloorMeters), 2.7, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(summary.roomHeightMeters), 2.75, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(summary.grilleScore), 0.4, accuracy: 1e-9)
        XCTAssertEqual(summary.otherVents.map(\.type), [.supply])
        XCTAssertEqual(try XCTUnwrap(summary.otherVents.first).distanceMeters, 2, accuracy: 1e-4)
    }

    func testBuiltFromCandidateWithoutRoomHeightsLeavesThemNil() {
        let candidate = HVACCandidate(
            center: CodableVector3(x: 0, y: 1, z: 0), normal: CodableVector3(x: 0, y: 0, z: 1),
            widthMeters: 0.3, heightMeters: 0.3, observationCount: 4, positionSpreadMeters: 0.02,
            meanPlaneFitErrorMeters: 0.01, meanGrilleScore: nil, firstSeen: 0, lastSeen: 3, status: .stable
        )
        let summary = VentFeatureSummary(
            candidate: candidate, score: HVACCandidateScore(total: 30, level: .low, surfaceContext: .unknown),
            context: RoomSpatialContext(), savedVents: [], imageLabels: [], recognizedText: []
        )
        XCTAssertNil(summary.heightAboveFloorMeters)
        XCTAssertNil(summary.roomHeightMeters)
        XCTAssertNil(summary.grilleScore)
    }
}
