import ARKit
import IndoorAirMapperCore
import RealityKit
import UIKit

/// Switches the camera view of the annotation screen between RealityKit's picture and the
/// app's own (`OwnCameraPicture` in the package). Silent: no text on screen. The recording
/// says which picture is shown.
@MainActor
final class OwnCameraPictureSwitch {
    private(set) var source: OwnCameraPicture.Source = .realityKit
    private(set) var drawer: (any OwnCameraPictureDrawing)?
    /// Frames drawn since the last reading, for the recording.
    private var drawnFrames = 0
    /// The timestamp of the frame drawn last. The self test compares it with the newest frame,
    /// so a picture that is not renewed shows even on an iPad that stands still.
    private(set) var lastDrawnFrameTime: TimeInterval?

    var isDrawing: Bool {
        drawer != nil
    }

    /// What the recording says about the picture.
    var recordName: String {
        drawer.map { "own.\($0.recordName)" } ?? source.recordName
    }

    /// Frames drawn since the last call.
    func takeDrawnFrames() -> Int {
        defer { drawnFrames = 0 }
        return drawnFrames
    }

    /// Returns true when the picture changed.
    @discardableResult
    func show(_ newSource: OwnCameraPicture.Source, arView: ARView, container: CameraPictureContainer) -> Bool {
        guard newSource != source else { return false }
        remove()
        switch newSource {
        case .realityKit:
            drawer = nil
        case .own(.layerUnderView):
            drawer = CameraPictureUnderView(arView: arView, under: container.pictureView)
        }
        source = newSource
        return true
    }

    func draw(_ frame: ARFrame, orientation: UIInterfaceOrientation, viewSize: CGSize) {
        guard let drawer else { return }
        drawer.draw(frame, orientation: orientation, viewSize: viewSize)
        drawnFrames += 1
        lastDrawnFrameTime = frame.timestamp
    }

    func remove() {
        drawer?.remove()
        drawer = nil
        source = .realityKit
        lastDrawnFrameTime = nil
    }
}
