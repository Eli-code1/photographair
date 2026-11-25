import XCTest
import simd
@testable import IndoorAirMapperCore

/// The saved sampler keeps the suggestion's provenance only while the person left the ghost within
/// 0.10 m of the suggested spot. Farther, the spot is theirs.
final class PlacementSuggestionAcceptanceTests: XCTestCase {
    private let date = PlacementTestRooms.date
    private let tapped = AnnotationProvenance(
        placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual,
        estimated: false, trackingQualityAtPlacement: .notAvailable
    )

    private func demo() throws -> (result: PlacementGuidanceResult, suggestion: PlacementGuidanceSuggestion) {
        let bundle = DemoClassroom.make(now: date)
        let result = PlacementGuidanceAdvisor.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations, samplerKind: "AerosolSense", now: date)
        return (result, try XCTUnwrap(result.suggestions.first))
    }

    private func provenance(movedBy offset: SIMD3<Float>) throws -> AnnotationProvenance {
        let (result, suggestion) = try demo()
        return PlacementSuggestionAcceptance.provenance(
            placedIntakeAt: suggestion.intakePosition.simd + offset, accepted: suggestion, from: result, otherwise: tapped
        )
    }

    func testTheRuleIsTenCentimeters() {
        XCTAssertEqual(PlacementSuggestionAcceptance.maximumAdjustmentMeters, 0.10)
    }

    func testPlacedWhereSuggestedKeepsTheSuggestion() throws {
        let (result, suggestion) = try demo()
        // Audit REV-15: placed by a tap on the room model, as it was, with the suggestion's record added (before task 96
        // it was saved as typed in, `manualEntry`).
        var expected = tapped
        expected.suggestion = PlacementGuidanceAdvisor.provenance(accepting: suggestion, from: result).suggestion
        // Review of task 96, L7: with how far it stands from the spot, here nowhere.
        expected.suggestion?.offsetFromSuggestedSpot = CodableVector3(x: 0, y: 0, z: 0)
        XCTAssertEqual(try provenance(movedBy: .zero), expected)
        XCTAssertEqual(try provenance(movedBy: .zero).placementMethod, .roomModelTap)
        XCTAssertEqual(try provenance(movedBy: .zero).suggestion?.suggestedByAppConfirmedByUser, true)
    }

    func testASmallAdjustmentStillCountsAsTheSuggestion() throws {
        XCTAssertNotNil(try provenance(movedBy: SIMD3(0.06, 0, 0.06)).suggestion, "0.085 m away")
        XCTAssertNotNil(try provenance(movedBy: SIMD3(0, 0.099, 0)).suggestion)
    }

    func testMovedFartherIsThePersonsOwnSpot() throws {
        XCTAssertEqual(try provenance(movedBy: SIMD3(0.08, 0, 0.08)), tapped, "0.113 m away")
        XCTAssertEqual(try provenance(movedBy: SIMD3(0, 0.15, 0)), tapped, "Raised 15 cm counts as moved too")
    }

    func testNoAcceptedSuggestionGivesTheNormalProvenance() throws {
        let (result, suggestion) = try demo()
        XCTAssertEqual(PlacementSuggestionAcceptance.provenance(placedIntakeAt: suggestion.intakePosition.simd, accepted: nil, from: result, otherwise: tapped), tapped)
        XCTAssertEqual(PlacementSuggestionAcceptance.provenance(placedIntakeAt: suggestion.intakePosition.simd, accepted: suggestion, from: nil, otherwise: tapped), tapped)
    }

    func testANonFinitePositionIsNeverTakenForTheSuggestion() throws {
        XCTAssertEqual(try provenance(movedBy: SIMD3(.nan, 0, 0)), tapped)
    }

    /// Task b108 (the owner: "irrelevant, does not need to stay showing there"): the fact is kept in
    /// the saved provenance and the export, never as an inspector row.
    func testTheInspectorNoLongerSaysTheAppSuggestedIt() throws {
        let (result, suggestion) = try demo()
        let sampler = SamplerAnnotation(
            samplerID: "S-9", samplerType: "AerosolSense", transform: try SpatialTransform(translation: suggestion.intakePosition.simd),
            createdAt: date, updatedAt: date, provenance: PlacementGuidanceAdvisor.provenance(accepting: suggestion, from: result)
        )
        let rows = ReviewInspectorFormatter.samplerRows(sampler, metrics: SamplerMetrics(heightAboveFloorMeters: nil, nearestVentMeters: nil, nearestSupplyMeters: nil, nearestReturnMeters: nil, nearestWallMeters: nil, nearestDoorMeters: nil))
        XCTAssertEqual(sampler.provenance.suggestion?.suggestedByAppConfirmedByUser, true)
        XCTAssertNil(rows.first { $0.label == "Placement" })
    }
}
