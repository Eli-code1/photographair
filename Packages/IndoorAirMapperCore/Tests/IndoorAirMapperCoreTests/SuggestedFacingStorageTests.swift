import XCTest
import simd
@testable import IndoorAirMapperCore

/// A suggested facing survives "Use This Spot" and saving, including a facing of exactly 0 radians,
/// which the stored transform alone cannot tell from "not set". The provenance's `facing` says so.
final class SuggestedFacingStorageTests: XCTestCase {
    private let date = PlacementTestRooms.date

    private func sampler(yaw: Float, facing: SamplerFacingSource?) throws -> SamplerAnnotation {
        let base = SamplerAnnotation(
            samplerID: "S-1", samplerType: "Apollo", transform: try SpatialTransform(translation: SIMD3(1, 1.2, 1)), createdAt: date, updatedAt: date,
            provenance: AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false, facing: facing)
        )
        var turned = base
        turned.transform = try SamplerDrawingPlanner.transform(for: base, facingYawRadians: yaw)
        return turned
    }

    func testAZeroFacingWithTheFlagIsASetFacing() throws {
        let set = SamplerDrawingPlanner.facing(of: try sampler(yaw: 0, facing: .suggested), geometry: try AirflowTestRooms.standardRoom())
        XCTAssertTrue(set.isSet)
        XCTAssertEqual(set.yaw, 0, accuracy: 1e-5)
        let unset = SamplerDrawingPlanner.facing(of: try sampler(yaw: 0, facing: nil), geometry: try AirflowTestRooms.standardRoom())
        XCTAssertFalse(unset.isSet, "Without the flag an untouched orientation still reads as not set")
    }

    func testNegativeAndLargeFacingsAreKept() throws {
        for yaw: Float in [-1.2, -3.0, 2.5, 0.001] {
            let facing = SamplerDrawingPlanner.facing(of: try sampler(yaw: yaw, facing: .setByUser), geometry: nil)
            XCTAssertTrue(facing.isSet)
            XCTAssertEqual(facing.yaw, yaw, accuracy: 1e-4)
        }
    }

    func testTheFlagIsSavedAndOldFilesStillDecode() throws {
        let provenance = AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false, facing: .suggestedThenTurnedByUser)
        let data = try JSONCoding.encoder().encode(provenance)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"facing\" : \"suggestedThenTurnedByUser\""))
        XCTAssertEqual(try JSONCoding.decoder().decode(AnnotationProvenance.self, from: data), provenance)
        let old = #"{"classificationMethod":"userEntered","detectionMethod":"manual","estimated":false,"placementMethod":"roomModelTap","trackingQualityAtPlacement":"unknown"}"#
        XCTAssertNil(try JSONCoding.decoder().decode(AnnotationProvenance.self, from: Data(old.utf8)).facing)
    }

    // MARK: Use This Spot

    private func demoSuggestion(kind: String = "Apollo") throws -> (PlacementGuidanceResult, PlacementGuidanceSuggestion) {
        let bundle = DemoClassroom.make(now: date)
        let result = PlacementGuidanceAdvisor.advise(roomID: bundle.room.id, geometry: bundle.geometry, annotations: bundle.annotations, samplerKind: kind, now: date)
        return (result, try XCTUnwrap(result.suggestions.first))
    }

    private let otherwise = AnnotationProvenance(placementMethod: .roomModelTap, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false, facing: .setByUser)

    func testKeepingTheSuggestedFacingRecordsItAsSuggested() throws {
        let (result, suggestion) = try demoSuggestion()
        let yaw = try XCTUnwrap(suggestion.facingYawRadians)
        let provenance = PlacementSuggestionAcceptance.provenance(placedIntakeAt: suggestion.intakePosition.simd, placedYawRadians: yaw + 2 * .pi, accepted: suggestion, from: result, otherwise: otherwise)
        XCTAssertEqual(provenance.facing, .suggested, "A full turn is the same facing")
        XCTAssertNotNil(provenance.suggestion)
    }

    func testTurningAfterPlacingRecordsThatTheUserChangedIt() throws {
        let (result, suggestion) = try demoSuggestion()
        let yaw = try XCTUnwrap(suggestion.facingYawRadians)
        let provenance = PlacementSuggestionAcceptance.provenance(placedIntakeAt: suggestion.intakePosition.simd, placedYawRadians: yaw + RoomModelPlacement.turnStepRadians, accepted: suggestion, from: result, otherwise: otherwise)
        XCTAssertEqual(provenance.facing, .suggestedThenTurnedByUser)
        XCTAssertNotNil(provenance.suggestion, "The position is still the suggested one")
    }

    func testMovedAwayKeepsTheUsersOwnFacing() throws {
        let (result, suggestion) = try demoSuggestion()
        let provenance = PlacementSuggestionAcceptance.provenance(placedIntakeAt: suggestion.intakePosition.simd + SIMD3(0.5, 0, 0), placedYawRadians: 0, accepted: suggestion, from: result, otherwise: otherwise)
        XCTAssertEqual(provenance, otherwise)
    }

    /// Task b108: who chose the facing stays in the saved provenance, never as an inspector row.
    func testTheInspectorNoLongerSaysHowTheFacingWasChosen() throws {
        let metrics = SamplerMetrics(heightAboveFloorMeters: nil, nearestVentMeters: nil, nearestSupplyMeters: nil, nearestReturnMeters: nil, nearestWallMeters: nil, nearestDoorMeters: nil)
        func row(_ source: SamplerFacingSource?) throws -> String? {
            ReviewInspectorFormatter.samplerRows(try sampler(yaw: 0.5, facing: source), metrics: metrics).first { $0.label == "Facing" }?.value
        }
        for source in [SamplerFacingSource.suggested, .suggestedThenTurnedByUser, .setByUser, nil] {
            XCTAssertNil(try row(source), "\(String(describing: source))")
        }
    }
}
