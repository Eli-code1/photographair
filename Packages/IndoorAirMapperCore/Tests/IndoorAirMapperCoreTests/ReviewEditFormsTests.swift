import XCTest
import simd
@testable import IndoorAirMapperCore

final class ReviewEditFormsTests: XCTestCase {
    private let enUS = Locale(identifier: "en_US")
    private let deDE = Locale(identifier: "de_DE")

    // MARK: Position

    func testPositionFormStartsWithTheStoredValues() {
        let form = ReviewPositionForm(position: SIMD3<Float>(1.2345, -0.5, 3), locale: enUS)
        XCTAssertEqual(form.xText, "1.2345")
        XCTAssertEqual(form.yText, "-0.5")
        XCTAssertEqual(form.zText, "3")
        XCTAssertFalse(form.isEdited)
    }

    func testPositionFormUsesTheLocaleSeparator() {
        XCTAssertEqual(ReviewPositionForm(position: SIMD3<Float>(1.5, 0, 0), locale: deDE).xText, "1,5")
    }

    func testEditedPositionParsesEitherSeparator() throws {
        var form = ReviewPositionForm(position: SIMD3<Float>(1, 1, 1), locale: enUS)
        form.xText = "2,5"
        form.zText = " -1.25 m"
        XCTAssertTrue(form.isEdited)
        let parsed = try XCTUnwrap(form.parsedPosition(locale: enUS))
        XCTAssertEqual(parsed, SIMD3<Float>(2.5, 1, -1.25))
    }

    func testUnparseablePositionIsAnIssue() {
        var form = ReviewPositionForm(position: SIMD3<Float>(1, 1, 1), locale: enUS)
        form.yText = "abc"
        XCTAssertNil(form.parsedPosition(locale: enUS))
        XCTAssertEqual(form.issue(locale: enUS), "Enter X, Y, and Z as numbers in meters.")
        form.yText = ""
        XCTAssertEqual(form.issue(locale: enUS), "Enter X, Y, and Z as numbers in meters.")
    }

    func testMovedTransformKeepsOrientation() throws {
        let rotation = simd_float4x4(simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0)))
        var matrix = rotation
        matrix.columns.3 = SIMD4<Float>(1, 3, 0, 1)
        let original = try SpatialTransform(validating: matrix)
        var form = ReviewPositionForm(position: original.position, locale: enUS)
        form.xText = "2"
        let moved = try XCTUnwrap(form.movedTransform(from: original, locale: enUS))
        XCTAssertEqual(moved.position, SIMD3<Float>(2, 3, 0))
        XCTAssertEqual(moved.simdMatrix.columns.1, original.simdMatrix.columns.1)
    }

    func testUneditedPositionGivesNoMove() throws {
        let original = try SpatialTransform(translation: SIMD3(1.23456, 0, 0))
        let form = ReviewPositionForm(position: original.position, locale: enUS)
        XCTAssertNil(form.movedTransform(from: original, locale: enUS), "Opening and saving the form must not round the stored position.")
    }

    // MARK: Sampler

    func testSamplerValuesFromAnnotation() throws {
        let sampler = SamplerAnnotation(
            samplerID: "AE-104", samplerType: "AerosolSense",
            transform: try SpatialTransform(translation: SIMD3(0, 1, 0)),
            intakeHeightMeters: 1.24, cartridgeID: "C-9", notes: "Near door",
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .fixture, classificationMethod: .userEntered, detectionMethod: .notApplicable, estimated: false)
        )
        let values = ReviewSamplerForm.values(from: sampler, locale: deDE)
        XCTAssertEqual(values, SamplerFormValues(samplerID: "AE-104", samplerType: "AerosolSense", intakeHeightText: "1,24", cartridgeID: "C-9", notes: "Near door"))
        XCTAssertEqual(ReviewSamplerForm.values(from: SamplerAnnotation(samplerID: "B", transform: .identity, createdAt: Date(), updatedAt: Date(), provenance: sampler.provenance), locale: enUS).intakeHeightText, "")
    }

    // MARK: HVAC

    func testHVACFormRoundTripsWithoutChangingStoredValues() throws {
        let hvac = try makeHVAC(width: 0.6123, height: 0.25)
        let form = ReviewHVACForm(hvac: hvac, locale: enUS)
        XCTAssertEqual(form.widthText, "0.6123")
        XCTAssertEqual(form.issues(locale: enUS), [])
        XCTAssertEqual(form.applied(to: hvac, locale: enUS), hvac)
    }

    func testHVACFormAppliesEdits() throws {
        let hvac = try makeHVAC(width: nil, height: nil)
        var form = ReviewHVACForm(hvac: hvac, locale: enUS)
        form.type = .supply
        form.widthText = "0,5"
        form.heightText = "0.4 m"
        form.dischargePattern = .linear
        form.notes = "  Grille bent  "
        let updated = try XCTUnwrap(form.applied(to: hvac, locale: enUS))
        XCTAssertEqual(updated.type, .supply)
        XCTAssertEqual(updated.widthMeters, 0.5)
        XCTAssertEqual(updated.heightMeters, 0.4)
        XCTAssertEqual(updated.dischargePattern, .linear)
        XCTAssertEqual(updated.notes, "Grille bent")
    }

    func testDischargePatternIsOnlyAskedForSupplies() throws {
        var form = ReviewHVACForm(hvac: try makeHVAC(width: 0.5, height: 0.5), locale: enUS)
        form.type = .supply
        XCTAssertTrue(form.asksDischargePattern)
        form.dischargePattern = .fourWay
        form.type = .returnAir
        XCTAssertFalse(form.asksDischargePattern)
        let updated = try XCTUnwrap(form.applied(to: try makeHVAC(width: 0.5, height: 0.5), locale: enUS))
        XCTAssertEqual(updated.dischargePattern, .unknown, "A pattern chosen for a supply is not kept on a return.")
    }

    func testClearingASizeStoresNil() throws {
        let hvac = try makeHVAC(width: 0.5, height: 0.5)
        var form = ReviewHVACForm(hvac: hvac, locale: enUS)
        form.widthText = ""
        XCTAssertNil(try XCTUnwrap(form.applied(to: hvac, locale: enUS)).widthMeters)
    }

    func testInvalidSizesBlockSaving() throws {
        let hvac = try makeHVAC(width: 0.5, height: 0.5)
        var form = ReviewHVACForm(hvac: hvac, locale: enUS)
        form.widthText = "wide"
        form.heightText = "0"
        XCTAssertEqual(form.issues(locale: enUS), [.widthInvalid, .heightInvalid])
        XCTAssertNil(form.applied(to: hvac, locale: enUS))
        XCTAssertEqual(ReviewHVACForm.message(for: .widthInvalid), "Width must be a number of meters greater than 0.")
    }

    private func makeHVAC(width: Double?, height: Double?) throws -> HVACAnnotation {
        HVACAnnotation(
            type: .returnAir,
            transform: try SpatialTransform(translation: SIMD3(3.99, 2.4, -2)),
            widthMeters: width, heightMeters: height,
            detectionMethod: .manual, userConfirmed: true,
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: .lidarRaycast, classificationMethod: .userEntered, detectionMethod: .manual, estimated: false)
        )
    }
}
