import Foundation
import IndoorAirMapperCore

/// What a camera screen tells when it closes (`RoomSessionController`; a test hands in one that writes it down).
@MainActor
protocol CameraScreenClosing {
    func beginClosingCameraScreen(_ event: SessionLifetimeEvent, projectID: UUID, roomID: UUID)
}

extension RoomSessionController: CameraScreenClosing {}

/// Audit TEST-4 and ANNO-10: the whole of the camera screen's close (Done, Close on the screen that says the camera
/// isn't available, Scan Again, Review in 3D, the end of placing the CO2 sensor), out of the view so a test runs it.
/// Task 73: the camera runs only while a camera screen shows. The model's tasks end, the close is reported once
/// (`.annotationClosed`), and `SessionLifetimeRules` ends the session of the room (the camera stops). In the session of
/// the scan the map is taken once more while the camera still runs; a come back keeps the map of the scan. The screen
/// doesn't wait for that.
enum AnnotateScreenClose {
    @MainActor
    static func close(model: AnnotateModel?, controller: some CameraScreenClosing, projectID: UUID, roomID: UUID, dismiss: () -> Void) {
        model?.close()
        controller.beginClosingCameraScreen(.annotationClosed, projectID: projectID, roomID: roomID)
        dismiss()
    }
}
