import XCTest
@testable import IndoorAirMapperCore

/// The camera stays on after the annotation screen is closed.
///
/// From the field, in two rooms: about one second after the annotation screen was closed the
/// recording says "FRAMES STALLED, the session stopped by itself". The camera view of the
/// annotation screen was the only camera view on the session, and it went with its screen.
/// So the camera view belongs to the room, not to the screen.
final class RoomCameraViewTests: XCTestCase {
    private func action(
        at moment: RoomCameraView.Moment, holdsView: Bool = false, sessionHoldsARoom: Bool = true
    ) -> RoomCameraView.Action {
        RoomCameraView.action(at: moment, holdsView: holdsView, sessionHoldsARoom: sessionHoldsARoom)
    }

    func testTheFirstOpeningOfTheAnnotationScreenMakesTheViewAndKeepsIt() {
        XCTAssertEqual(action(at: .annotationOpens), .makeAndKeep)
    }

    func testASecondOpeningShowsTheSameView() {
        XCTAssertEqual(action(at: .annotationOpens, holdsView: true), .showKept)
    }

    func testClosingTheAnnotationScreenKeepsTheView() {
        XCTAssertEqual(action(at: .annotationCloses, holdsView: true), .keep)
    }

    func testTheViewGoesWhenTheRoomEnds() {
        XCTAssertEqual(action(at: .roomEnds, holdsView: true), .release)
        XCTAssertEqual(action(at: .roomEnds, holdsView: true, sessionHoldsARoom: false), .release)
    }

    func testTheViewGoesBeforeANewScanBegins() {
        // The order that was measured: no camera view is alive while RoomPlan's capture view
        // is made, and the camera view is made after the capture view was let go.
        XCTAssertEqual(action(at: .scanBegins, holdsView: true), .release)
    }

    func testWithoutAViewThereIsNothingToLetGo() {
        XCTAssertEqual(action(at: .roomEnds), .keep)
        XCTAssertEqual(action(at: .scanBegins), .keep)
        XCTAssertEqual(action(at: .annotationCloses), .keep)
    }

    func testWithoutARoomTheViewBelongsToItsScreen() {
        // The session holds no room, so there is nothing that a view would keep alive.
        XCTAssertEqual(action(at: .annotationOpens, sessionHoldsARoom: false), .makeForThisScreen)
    }

    func testAViewOfARoomThatEndedIsNotShownAgain() {
        // Should never happen, because the view goes with the room. If it does, a new one is made.
        XCTAssertEqual(action(at: .annotationOpens, holdsView: true, sessionHoldsARoom: false), .makeForThisScreen)
    }

    func testAViewThatIsMadeWhileTheCaptureViewIsAliveMayDrawBlack() {
        XCTAssertTrue(RoomCameraView.mayDrawBlack(captureViewIsAlive: true))
        XCTAssertFalse(RoomCameraView.mayDrawBlack(captureViewIsAlive: false))
    }

    func testTheLinesOfTheRecording() {
        XCTAssertEqual(RoomCameraView.line(for: .makeAndKeep, captureViewIsAlive: false), "camera view of the room made and kept")
        XCTAssertEqual(
            RoomCameraView.line(for: .makeAndKeep, captureViewIsAlive: true),
            "camera view of the room made and kept, THE CAPTURE VIEW IS STILL ALIVE, the picture may be black"
        )
        XCTAssertEqual(RoomCameraView.line(for: .showKept, captureViewIsAlive: false), "camera view of the room shown again")
        XCTAssertEqual(RoomCameraView.line(for: .makeForThisScreen, captureViewIsAlive: false), "camera view made for this screen, the session holds no room")
        XCTAssertEqual(RoomCameraView.line(for: .release, captureViewIsAlive: false), "camera view of the room let go")
        XCTAssertNil(RoomCameraView.line(for: .keep, captureViewIsAlive: false))
    }
}
