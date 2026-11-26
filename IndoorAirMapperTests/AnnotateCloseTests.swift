import XCTest
import IndoorAirMapperCore
@testable import IndoorAirMapper

/// Audit TEST-4 and ANNO-10: the camera screen's Done (`AnnotateView.close`) was never run by a test: the form harness
/// closes only its model. `AnnotateScreenClose.close` is the whole of that close, and the view calls nothing else, so
/// here it runs with the real model of the screen and a controller that only writes down what it was told.
@MainActor
final class AnnotateCloseTests: XCTestCase {
    private final class RecordingController: CameraScreenClosing {
        var events: [(SessionLifetimeEvent, UUID, UUID)] = []
        func beginClosingCameraScreen(_ event: SessionLifetimeEvent, projectID: UUID, roomID: UUID) {
            events.append((event, projectID, roomID))
        }
    }

    func testDoneClosesTheModelReportsTheCloseOnceAndDismisses() {
        let environment = AppEnvironment(projectStore: InMemoryProjectStore(), featureFlags: .defaults, isLiDARSupported: false)
        let projectID = UUID()
        let roomID = UUID()
        let model = AnnotateModel(projectID: projectID, roomID: roomID, environment: environment)
        let controller = RecordingController()
        var dismissed = 0
        XCTAssertNil(model.debugCloseActions, "not closed yet")

        AnnotateScreenClose.close(model: model, controller: controller, projectID: projectID, roomID: roomID) { dismissed += 1 }

        XCTAssertNotNil(model.debugCloseActions, "the model closed (its tasks ended)")
        XCTAssertEqual(controller.events.count, 1, "the close is reported once")
        XCTAssertEqual(controller.events.first?.0, .annotationClosed)
        XCTAssertEqual(controller.events.first?.1, projectID)
        XCTAssertEqual(controller.events.first?.2, roomID)
        XCTAssertEqual(dismissed, 1)
    }

    /// The screen that says the camera isn't available has no model, and its Close still reports the close (review of
    /// task 95, Low 6), so the rules end a session that holds this room.
    func testCloseWithoutAModelStillReportsTheClose() {
        let controller = RecordingController()
        var dismissed = 0
        let roomID = UUID()
        AnnotateScreenClose.close(model: nil, controller: controller, projectID: UUID(), roomID: roomID) { dismissed += 1 }
        XCTAssertEqual(controller.events.map(\.0), [.annotationClosed])
        XCTAssertEqual(controller.events.first?.2, roomID)
        XCTAssertEqual(dismissed, 1)
    }

    /// Task 111: the screen that placed the CO2 sensor from the Room Scanned screen reports that it goes back there, so
    /// the scan's session goes on; its model leaves the vent search of that screen on.
    func testPlacingFromTheRoomScannedScreenGoesBackThereAndKeepsTheVentSearch() {
        let environment = AppEnvironment(projectStore: InMemoryProjectStore(), featureFlags: .defaults, isLiDARSupported: false)
        let projectID = UUID()
        let roomID = UUID()
        environment.arSessionManager.beginRoom(roomID)
        defer { environment.arSessionManager.endRoom() }
        let model = AnnotateModel(projectID: projectID, roomID: roomID, environment: environment)
        model.returnsToTheScan = true
        let controller = RecordingController()
        var dismissed = 0
        AnnotateScreenClose.close(model: model, controller: controller, projectID: projectID, roomID: roomID, event: .co2PlacingClosedBackToTheScan) { dismissed += 1 }
        XCTAssertEqual(controller.events.map(\.0), [.co2PlacingClosedBackToTheScan])
        XCTAssertEqual(model.debugCloseActions, [], "the vent search of the Room Scanned screen goes on")
        XCTAssertEqual(dismissed, 1)
        XCTAssertEqual(SessionLifetimeRules.decision(for: .co2PlacingClosedBackToTheScan, sessionHoldsThisRoom: true), .keep)
    }
}
