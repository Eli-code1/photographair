import XCTest
import simd
@testable import IndoorAirMapperCore

final class VentSizeFormTests: XCTestCase {
    func testUnknownSizeStartsSwitchedOffAtTheDefault() throws {
        let form = VentSizeForm(hvac: try makeHVAC(width: nil, height: nil))
        XCTAssertFalse(form.isKnown)
        XCTAssertEqual(form.widthCentimeters, VentSizeForm.defaultCentimeters)
        XCTAssertEqual(form.heightCentimeters, VentSizeForm.defaultCentimeters)
        XCTAssertFalse(form.showsMeasuredNote)
        XCTAssertFalse(form.canReturnToMeasured)
    }

    func testOpeningAndSavingKeepsTheStoredMetersExactly() throws {
        let hvac = try makeHVAC(width: 0.6123, height: 0.2549)
        let form = VentSizeForm(hvac: hvac)
        XCTAssertEqual(form.widthCentimeters, 61)
        XCTAssertEqual(form.heightCentimeters, 25)
        XCTAssertFalse(form.isEdited)
        XCTAssertEqual(form.applied(to: hvac), hvac)
    }

    func testChangingOneSideKeepsTheOtherExactly() throws {
        let hvac = try makeHVAC(width: 0.6123, height: 0.2549)
        var form = VentSizeForm(hvac: hvac)
        form.step(.width, by: 1)
        let updated = form.applied(to: hvac)
        XCTAssertEqual(updated.widthMeters, 0.62)
        XCTAssertEqual(updated.heightMeters, 0.2549)
        XCTAssertEqual(updated.sizeSource, .userEntered)
    }

    func testSteppingAndSettingStayInRange() throws {
        var form = VentSizeForm(hvac: try makeHVAC(width: 0.05, height: 1.5))
        form.step(.width, by: -1)
        form.step(.height, by: 1)
        XCTAssertEqual(form.widthCentimeters, 5)
        XCTAssertEqual(form.heightCentimeters, 151, "audit PRES-11: the sliders reach 3 m")
        form.set(.width, centimeters: 400)
        XCTAssertEqual(form.widthCentimeters, 300)
    }

    func testAStoredSizeOutsideTheSliderRangeIsShownAsItIs() throws {
        let hvac = try makeHVAC(width: 2.0, height: 0.1)
        let form = VentSizeForm(hvac: hvac)
        XCTAssertEqual(form.widthCentimeters, 200, "A long slot is not shortened just by opening the sheet.")
        XCTAssertEqual(form.applied(to: hvac), hvac)
    }

    func testCommonSizeSetsBothSidesAndSwitchesTheSizeOn() throws {
        let hvac = try makeHVAC(width: nil, height: nil)
        var form = VentSizeForm(hvac: hvac)
        form.choose(VentCommonSizes.all[5])
        XCTAssertTrue(form.isKnown)
        let updated = form.applied(to: hvac)
        XCTAssertEqual(updated.widthMeters, 0.6)
        XCTAssertEqual(updated.heightMeters, 0.3)
        XCTAssertEqual(updated.sizeSource, .userEntered)
    }

    func testSwitchingTheSizeOffStoresNoSize() throws {
        let hvac = try makeHVAC(width: 0.5, height: 0.5)
        var form = VentSizeForm(hvac: hvac)
        form.isKnown = false
        let updated = form.applied(to: hvac)
        XCTAssertNil(updated.widthMeters)
        XCTAssertNil(updated.heightMeters)
        XCTAssertNil(updated.sizeSource)
    }

    func testASizeMeasuredByTheAppCanBeRestoredExactly() throws {
        var hvac = try makeHVAC(width: 0.6123, height: 0.3049)
        hvac.sizeSource = .measuredByApp
        var form = VentSizeForm(hvac: hvac)
        XCTAssertTrue(form.showsMeasuredNote)
        XCTAssertFalse(form.canReturnToMeasured)
        form.step(.height, by: 3)
        XCTAssertFalse(form.showsMeasuredNote)
        XCTAssertTrue(form.canReturnToMeasured)
        form.returnToMeasured()
        XCTAssertTrue(form.showsMeasuredNote)
        XCTAssertEqual(form.applied(to: hvac), hvac, "Back to measured restores the measurement, not its rounded value.")
    }

    func testBackToMeasuredAlsoUndoesSizeNotKnown() throws {
        var hvac = try makeHVAC(width: 0.4, height: 0.4)
        hvac.sizeSource = .measuredByApp
        var form = VentSizeForm(hvac: hvac)
        form.isKnown = false
        XCTAssertTrue(form.canReturnToMeasured)
        form.returnToMeasured()
        XCTAssertTrue(form.isKnown)
        XCTAssertEqual(form.applied(to: hvac), hvac)
    }

    func testAUserEnteredSizeIsNotCalledMeasured() throws {
        var hvac = try makeHVAC(width: 0.4, height: 0.4, placement: .lidarRaycast)
        hvac.sizeSource = .userEntered
        XCTAssertFalse(VentSizeForm(hvac: hvac).showsMeasuredNote)
    }

    func testOlderFilesWithoutASizeSourceAreInferred() throws {
        // Before the size source was stored, a manual vent got a size only from the three corner taps in AR,
        // and an automatic one only from the detection.
        XCTAssertTrue(VentSizeForm(hvac: try makeHVAC(width: 0.4, height: 0.4, placement: .lidarRaycast)).showsMeasuredNote)
        XCTAssertTrue(VentSizeForm(hvac: try makeHVAC(width: 0.4, height: 0.4, placement: .visionProjection, detection: .visionAutomatic)).showsMeasuredNote)
        XCTAssertFalse(VentSizeForm(hvac: try makeHVAC(width: 0.4, height: 0.4, placement: .fixture)).showsMeasuredNote)
        XCTAssertFalse(VentSizeForm(hvac: try makeHVAC(width: 0.4, height: 0.4, placement: .manualEntry)).showsMeasuredNote)
    }

    func testOldFilesWithoutASizeSourceStillLoad() throws {
        let hvac = try makeHVAC(width: 0.4, height: 0.4)
        let data = try JSONCoding.encoder().encode(hvac)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(json.contains("sizeSource"))
        XCTAssertEqual(try JSONCoding.decoder().decode(HVACAnnotation.self, from: data), hvac)
    }

    private func makeHVAC(width: Double?, height: Double?, placement: PlacementMethod = .fixture, detection: DetectionMethod = .manual) throws -> HVACAnnotation {
        HVACAnnotation(
            type: .supply,
            transform: try SpatialTransform(translation: SIMD3(1, 2.4, -1)),
            widthMeters: width, heightMeters: height,
            detectionMethod: detection, userConfirmed: true,
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0),
            provenance: AnnotationProvenance(placementMethod: placement, classificationMethod: .userEntered, detectionMethod: detection == .manual ? .manual : .visionRectangle, estimated: false)
        )
    }
}
