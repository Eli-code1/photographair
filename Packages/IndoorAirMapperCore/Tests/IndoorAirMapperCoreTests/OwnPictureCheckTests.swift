import XCTest
@testable import IndoorAirMapperCore

/// The self test `ownPicture` judges the app's own camera picture by what the user sees: a
/// snapshot of the screen region of the view, compared with the camera image of the frame
/// turned and cut the way the view shows it.
final class OwnPictureCheckTests: XCTestCase {
    func testTheSamePictureAgreesFully() {
        let grid = [0.1, 0.5, 0.9, 0.3, 0.7, 0.2]
        XCTAssertEqual(OwnPictureCheck.agreement(grid, grid) ?? 0, 1, accuracy: 1e-9)
    }

    func testAPictureUpsideDownDoesNotAgree() {
        let grid = [0.1, 0.2, 0.3, 0.7, 0.8, 0.9]
        let flipped = [0.7, 0.8, 0.9, 0.1, 0.2, 0.3]
        XCTAssertLessThan(OwnPictureCheck.agreement(grid, flipped) ?? 1, 0)
    }

    func testBrighterOrDarkerStillAgrees() {
        // The screen and the camera image are not equally bright, and that says nothing about where things lie.
        let grid = [0.1, 0.5, 0.9, 0.3]
        let brighter = grid.map { $0 * 0.8 + 0.15 }
        XCTAssertEqual(OwnPictureCheck.agreement(grid, brighter) ?? 0, 1, accuracy: 1e-9)
    }

    func testAPictureWithoutContrastCannotBeCompared() {
        XCTAssertNil(OwnPictureCheck.agreement([0.4, 0.4, 0.4], [0.1, 0.5, 0.9]))
        XCTAssertNil(OwnPictureCheck.agreement([0.1, 0.5], [0.1, 0.5, 0.9]))
        XCTAssertNil(OwnPictureCheck.agreement([], []))
    }

    func testAPictureThatIsSeenAgreesAndLinesUpWithTheCrossPasses() {
        XCTAssertEqual(OwnPictureCheck.failures(seenBrightness: 0.45, agreement: 0.93, crossOffsetPoints: 1.2), [])
    }

    func testEachFaultIsNamed() {
        let failures = OwnPictureCheck.failures(seenBrightness: 0.01, agreement: 0.2, crossOffsetPoints: 30)
        XCTAssertEqual(failures, ["the screen shows no picture", "the picture on screen is not the camera image in its place",
                                  "a point placed at the cross is not drawn at the cross"])
        XCTAssertEqual(OwnPictureCheck.failures(seenBrightness: nil, agreement: nil, crossOffsetPoints: nil).count, 3)
    }

    func testTheLimits() {
        XCTAssertEqual(OwnPictureCheck.failures(seenBrightness: 0.021, agreement: 0.6, crossOffsetPoints: 6), [])
        XCTAssertEqual(OwnPictureCheck.failures(seenBrightness: 0.02, agreement: 0.6, crossOffsetPoints: 6).count, 1)
        XCTAssertEqual(OwnPictureCheck.failures(seenBrightness: 0.5, agreement: 0.59, crossOffsetPoints: 6).count, 1)
        XCTAssertEqual(OwnPictureCheck.failures(seenBrightness: 0.5, agreement: 0.6, crossOffsetPoints: 6.1).count, 1)
    }
}
