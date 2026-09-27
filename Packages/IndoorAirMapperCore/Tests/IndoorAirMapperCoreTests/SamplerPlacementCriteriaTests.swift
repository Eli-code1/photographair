import XCTest
@testable import IndoorAirMapperCore

final class SamplerPlacementCriteriaTests: XCTestCase {
    func testGeneralPracticeHasTheBriefDefaults() {
        let criteria = SamplerPlacementCriteria.generalPractice
        XCTAssertEqual(criteria.name, "generalPractice")
        XCTAssertEqual(criteria.version, 1)
        XCTAssertEqual(criteria.preferredHeightRangeMeters.value, 1.0...1.5)
        XCTAssertEqual(criteria.acceptableHeightRangeMeters.value, 0.6...1.8)
        XCTAssertEqual(criteria.minimumDistanceFromSupplyMeters.value, 1.0)
        XCTAssertEqual(criteria.supplyJetHalfAngleDegrees.value, 35)
        XCTAssertEqual(criteria.supplyJetReachMeters.value, 2.5)
        XCTAssertEqual(criteria.minimumDistanceFromReturnMeters.value, 0.5)
        XCTAssertEqual(criteria.minimumDistanceFromDoorOrWindowMeters.value, 1.0)
        XCTAssertEqual(criteria.minimumDistanceFromWallMeters.value, 0.5)
        XCTAssertEqual(criteria.minimumSurfaceSideMeters.value, 0.30)
        XCTAssertEqual(criteria.minimumSpacingBetweenSuggestionsMeters.value, 1.5)
        XCTAssertEqual(criteria.maximumSuggestions.value, 3)
        XCTAssertEqual(criteria.minimumDistanceFromExistingSamplerMeters.value, 1.5)
        XCTAssertEqual(criteria.surfaceGridSpacingMeters.value, 0.25)
        XCTAssertEqual(criteria.surfaceEdgeInsetMeters.value, 0.10)
        XCTAssertEqual(criteria.standHeightMeters.value, 1.2)
        XCTAssertEqual(criteria.standGridSpacingMeters.value, 0.5)
        XCTAssertEqual(criteria.objectFootprintMarginMeters.value, 0.2)
        XCTAssertEqual(criteria.intakeHeightAboveSurfaceMeters.value["Apollo"], 0.06)
        XCTAssertEqual(criteria.intakeHeightAboveSurfaceMeters.value["AerosolSense"], 0.41)
    }

    func testEveryProvisionalCriterionIsMarkedAsAReasonedEstimate() throws {
        let data = try JSONCoding.encoder().encode(SamplerPlacementCriteria.generalPractice)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let criterionEntries = object.filter { $0.key != "name" && $0.key != "version" }
        XCTAssertGreaterThan(criterionEntries.count, 20)
        for (key, entry) in criterionEntries {
            let criterion = try XCTUnwrap(entry as? [String: Any], key)
            XCTAssertEqual(criterion["evidence"] as? String, "reasonedEstimate", key)
            XCTAssertEqual(criterion["source"] as? String, "Provisional default, to be replaced by the literature review.", key)
            XCTAssertNotNil(criterion["value"], key)
        }
    }

    func testRoundTripPreservesEveryValue() throws {
        var criteria = SamplerPlacementCriteria.generalPractice
        criteria.name = "labProtocol"
        criteria.version = 7
        criteria.preferredHeightRangeMeters = PlacementCriterion(1.1...1.4, source: "Lab SOP 3.2", evidence: .standardOrAgencyGuidance)
        criteria.minimumDistanceFromWallMeters.value = 0.8
        criteria.maximumSuggestions.value = 5
        criteria.supportingSurfaceCategories.value = ["table"]
        criteria.intakeHeightAboveSurfaceMeters.value["Other"] = 0.2
        criteria.scoreWeights.value.coverage = 12
        criteria.highLevelMinimumScore.value = 80

        let data = try JSONCoding.encoder().encode(criteria)
        let decoded = try JSONCoding.decoder().decode(SamplerPlacementCriteria.self, from: data)
        XCTAssertEqual(decoded, criteria)
    }

    func testMissingKeysDecodeWithTheirDefaults() throws {
        let json = #"{"name": "partial", "minimumDistanceFromWallMeters": {"value": 0.9, "source": "Lab", "evidence": "commonPractice"}, "scoreWeights": {"value": {"height": 40}, "source": "Lab", "evidence": "commonPractice"}}"#
        let decoded = try JSONCoding.decoder().decode(SamplerPlacementCriteria.self, from: Data(json.utf8))
        let defaults = SamplerPlacementCriteria.generalPractice
        XCTAssertEqual(decoded.name, "partial")
        XCTAssertEqual(decoded.version, defaults.version)
        XCTAssertEqual(decoded.minimumDistanceFromWallMeters.value, 0.9)
        XCTAssertEqual(decoded.minimumDistanceFromWallMeters.evidence, .commonPractice)
        XCTAssertEqual(decoded.minimumDistanceFromSupplyMeters, defaults.minimumDistanceFromSupplyMeters)
        XCTAssertEqual(decoded.preferredHeightRangeMeters, defaults.preferredHeightRangeMeters)
        XCTAssertEqual(decoded.scoreWeights.value.height, 40)
        XCTAssertEqual(decoded.scoreWeights.value.supplyDistance, defaults.scoreWeights.value.supplyDistance)
        XCTAssertEqual(decoded.intakeHeightAboveSurfaceMeters, defaults.intakeHeightAboveSurfaceMeters)
    }

    func testEmptyObjectDecodesToGeneralPractice() throws {
        let decoded = try JSONCoding.decoder().decode(SamplerPlacementCriteria.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded, .generalPractice)
    }
}
