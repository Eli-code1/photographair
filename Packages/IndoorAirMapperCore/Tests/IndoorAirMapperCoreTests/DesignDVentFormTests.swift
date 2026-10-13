import XCTest
@testable import IndoorAirMapperCore

/// Design batch D, point 1 (review D, rank 8, H5 to H7): the vent form shows the measured size as
/// a value with "Change", and the sliders only once Change is tapped; Direction is one folded row.
final class DesignDVentFormTests: XCTestCase {
    private let transform = SpatialTransform.identity
    private let outline = VentMeasuredSize(widthMeters: 0.4, heightMeters: 0.2, source: .measuredByApp)

    func testAVentWithoutASizeSaysNotKnownAndSavesNone() {
        let size = VentFormSize(transform: transform)
        XCTAssertFalse(size.isOpen, "the sliders are folded when the form opens")
        XCTAssertEqual(size.value, "Not known")
        XCTAssertNil(size.note)
        XCTAssertEqual(size.toSave, .none)
    }

    func testAMeasuredSizeIsTheValueAndIsSavedAsMeasured() {
        var size = VentFormSize(transform: transform)
        size.setMeasured(outline)
        XCTAssertEqual(size.value, "40 × 20 cm")
        XCTAssertEqual(size.note, VentOutlineTexts.measuredNote)
        XCTAssertEqual(size.toSave, VentSizeToSave(widthMeters: 0.4, heightMeters: 0.2, source: .measuredByApp))
    }

    func testAnOutlineSetByThePersonSaysSo() {
        var size = VentFormSize(transform: transform)
        size.setMeasured(VentMeasuredSize(widthMeters: 0.3, heightMeters: 0.3, source: .userEntered))
        XCTAssertEqual(size.note, VentOutlineTexts.setByYouNote)
        XCTAssertEqual(size.toSave.source, .userEntered)
    }

    func testChangeOpensTheSlidersOnTheMeasuredSizeAndKeepsItUntilMoved() {
        var size = VentFormSize(transform: transform)
        size.setMeasured(outline)
        size.toggle()
        XCTAssertTrue(size.isOpen)
        XCTAssertEqual(size.entered.centimeters(.width), 40)
        XCTAssertEqual(size.entered.centimeters(.height), 20)
        XCTAssertEqual(size.toSave.source, .measuredByApp, "opening Change alone changes nothing")
        size.entered.set(.width, centimeters: 50)
        XCTAssertEqual(size.value, "50 × 20 cm")
        XCTAssertNil(size.note, "the value is now the person's")
        XCTAssertEqual(size.toSave, VentSizeToSave(widthMeters: 0.5, heightMeters: 0.2, source: .userEntered))
        XCTAssertTrue(size.entered.canReturnToMeasured)
    }

    func testAChosenCommonSizeIsSavedAsSetByThePerson() {
        var size = VentFormSize(transform: transform)
        size.toggle()
        size.entered.choose(VentCommonSizes.all[0])
        XCTAssertEqual(size.toSave.source, .userEntered)
        XCTAssertNotNil(size.toSave.widthMeters)
        XCTAssertEqual(size.value, VentOutlineTexts.size(widthMeters: size.toSave.widthMeters!, heightMeters: size.toSave.heightMeters!))
    }

    func testANewMeasurementReplacesWhatWasSetAndFoldsTheSliders() {
        var size = VentFormSize(transform: transform)
        size.toggle()
        size.entered.choose(VentCommonSizes.all[0])
        size.setMeasured(outline)
        XCTAssertFalse(size.isOpen)
        XCTAssertEqual(size.toSave.source, .measuredByApp)
    }

    func testSizeNotKnownAfterAMeasurementSavesNone() {
        var size = VentFormSize(transform: transform)
        size.setMeasured(outline)
        size.toggle()
        size.entered.isKnown = false
        XCTAssertEqual(size.value, "Not known")
        XCTAssertEqual(size.toSave, .none)
    }

    func testTheLinkSaysChangeThenDone() {
        var size = VentFormSize(transform: transform)
        XCTAssertEqual(size.linkTitle, "Change")
        size.toggle()
        XCTAssertEqual(size.linkTitle, "Done")
    }

    func testTheDirectionRowShowsTheChoiceInOneLine() {
        let form = VentDirectionForm.newPlacement(transform: transform, normal: SIMD3<Float>(0, -1, 0))
        XCTAssertEqual(VentFormText.directionTitle, "Direction")
        XCTAssertEqual(VentFormText.directionValue(form), "Not sure")
    }

    func testTheFormsWordsAreInTheTable() {
        let words = AppMessage.annotationWords.texts
        for word in [VentFormText.sizeTitle, VentFormText.change, VentFormText.done, VentFormText.notKnown, VentFormText.directionTitle] {
            XCTAssertTrue(words.contains(word), word)
        }
    }
}
