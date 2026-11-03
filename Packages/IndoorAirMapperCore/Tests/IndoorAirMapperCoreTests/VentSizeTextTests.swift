import XCTest
@testable import IndoorAirMapperCore

/// Task b80 (item 14): one spelling of a vent's size on every screen, "61 × 61 cm", to the
/// centimeter. The export keeps meters.
final class VentSizeTextTests: XCTestCase {
    private let english = Locale(identifier: "en_US")

    func testTheSizeIsInWholeCentimeters() {
        XCTAssertEqual(VentSizeText.onScreen(widthMeters: 0.61, heightMeters: 0.61), "61 × 61 cm")
        XCTAssertEqual(VentSizeText.onScreen(widthMeters: 0.312, heightMeters: 0.068), "31 × 7 cm")
        XCTAssertEqual(VentSizeText.onScreen(widthMeters: 1.0, heightMeters: 0.254), "100 × 25 cm")
    }

    func testTheVentsTabUsesIt() {
        XCTAssertEqual(VentOutlineTexts.size(widthMeters: 0.61, heightMeters: 0.61), VentSizeText.onScreen(widthMeters: 0.61, heightMeters: 0.61))
    }

    func testTheInspectorSizeRowUsesIt() throws {
        let hvac = try vent(width: 0.61, height: 0.25)
        let rows = ReviewInspectorFormatter.hvacRows(hvac, locale: english)
        XCTAssertEqual(rows.first { $0.label == "Size" }?.value, "61 × 25 cm")
    }

    func testVentsFoundAndIsThisAVentUseIt() {
        XCTAssertEqual(HVACCandidateText.placeAndSize(.ceiling, widthMeters: 0.61, heightMeters: 0.61), "Ceiling, 61 × 61 cm")
        XCTAssertEqual(HVACCandidateText.placeAndSize(.floor, widthMeters: 0.31, heightMeters: 0.07), "Floor, 31 × 7 cm")
    }

    /// Whole centimeters need no decimal separator, so the spelling is the same in every language.
    func testTheSameInEveryLocale() throws {
        let german = Locale(identifier: "de_DE")
        let hvac = try vent(width: 0.61, height: 0.254)
        XCTAssertEqual(ReviewInspectorFormatter.hvacRows(hvac, locale: german).first { $0.label == "Size" }?.value, "61 × 25 cm")
    }

    private func vent(width: Double, height: Double) throws -> HVACAnnotation {
        HVACAnnotation(
            type: .supply, transform: try SpatialTransform(translation: SIMD3(0, 3, 0)),
            widthMeters: width, heightMeters: height, detectionMethod: .manual, userConfirmed: true,
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }
}
