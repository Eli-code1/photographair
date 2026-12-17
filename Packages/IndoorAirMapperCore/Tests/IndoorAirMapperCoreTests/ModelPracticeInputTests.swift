import XCTest
@testable import IndoorAirMapperCore

/// Task 102. Build 97 on the owner's iPad: "people check model unavailable: the practice prediction gave no usable answer", so
/// every picture became "couldn't check". The practice input was an `MLMultiArray(shape:dataType:)` that was never
/// filled, and Apple's header says of it: "The contents of the object are left uninitialized; the client must initialize
/// it." Leftover memory can hold numbers that aren't numbers. Both models' practice now gets a plain mid grey picture,
/// filled the way a real picture is (`fillInput`).
final class ModelPracticeInputTests: XCTestCase {
    func testThePracticePictureIsAPlainMidGreyWhateverTheMemoryHeld() {
        let side = 4
        var values = [Float](repeating: .nan, count: 3 * side * side)
        values.withUnsafeMutableBufferPointer { RFDETRVentModel.fillPracticeInput($0, side: side) }
        XCTAssertTrue(values.allSatisfy(\.isFinite), "every leftover value is written over")
        for channel in 0..<3 {
            let expected = (0.5 - RFDETRVentModel.mean[channel]) / RFDETRVentModel.spread[channel]
            for value in values[(channel * side * side)..<((channel + 1) * side * side)] {
                XCTAssertEqual(value, expected, accuracy: 1e-5, "channel \(channel)")
            }
        }
    }

    func testThePracticePictureIsTheSameAsAGreyPictureFilledLikeAPhoto() {
        let side = 3
        var practice = [Float](repeating: 7, count: 3 * side * side)
        var photo = [Float](repeating: -7, count: 3 * side * side)
        practice.withUnsafeMutableBufferPointer { RFDETRVentModel.fillPracticeInput($0, side: side) }
        photo.withUnsafeMutableBufferPointer {
            RFDETRVentModel.fillInput($0, side: side, source: PlainPicture(width: 10, height: 6, color: SIMD3(repeating: 0.5)),
                                      quarterTurns: 0, normalize: true)
        }
        XCTAssertEqual(practice, photo)
    }

    private struct PlainPicture: RFDETRPixelSource {
        let width: Int
        let height: Int
        let color: SIMD3<Float>
        func rgb(x: Int, y: Int) -> SIMD3<Float> { color }
    }
}
