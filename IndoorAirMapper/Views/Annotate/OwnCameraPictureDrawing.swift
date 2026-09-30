import ARKit
import RealityKit
import UIKit

/// Draws the camera image of the session's frames where RealityKit's picture is black
/// (`OwnCameraPicture` in the package). Made only then: where RealityKit's picture is fine,
/// none exists and nothing is drawn twice.
@MainActor
protocol OwnCameraPictureDrawing: AnyObject {
    /// Called on every update of the scene, with the newest frame. The frame is used only here.
    func draw(_ frame: ARFrame, orientation: UIInterfaceOrientation, viewSize: CGSize)
    /// Takes back everything that was added to the camera view, which lives on with its room.
    func remove()
    /// What the drawing does, for the recording.
    var recordName: String { get }
}

/// Holds the camera view of the room and, under it, the place for the app's own picture.
final class CameraPictureContainer: UIView {
    let pictureView = UIView()
    let arView: ARView

    init(arView: ARView) {
        self.arView = arView
        super.init(frame: .zero)
        backgroundColor = .black
        pictureView.isUserInteractionEnabled = false
        addSubview(pictureView)
        addSubview(arView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        pictureView.frame = bounds
        arView.frame = bounds
    }
}

/// The image in a layer under the camera view, and the camera view with a
/// clear background, so that only what is drawn in the room comes from RealityKit.
@MainActor
final class CameraPictureUnderView: OwnCameraPictureDrawing {
    private let pictureLayer = CALayer()
    private weak var arView: ARView?
    private let backgroundBefore: ARView.Environment.Background
    private let viewWasOpaque: Bool
    private let colorBefore: UIColor?
    private let layersBefore: [(layer: CALayer, wasOpaque: Bool)]

    var recordName: String {
        "layerUnderView"
    }

    init(arView: ARView, under pictureView: UIView) {
        self.arView = arView
        backgroundBefore = arView.environment.background
        viewWasOpaque = arView.isOpaque
        colorBefore = arView.backgroundColor
        let layers = [arView.layer] + (arView.layer.sublayers ?? [])
        layersBefore = layers.map { ($0, $0.isOpaque) }
        pictureLayer.anchorPoint = .zero
        pictureLayer.contentsGravity = .resize
        pictureView.layer.addSublayer(pictureLayer)
        arView.environment.background = .color(.clear)
        arView.isOpaque = false
        arView.backgroundColor = .clear
        for layer in layers {
            layer.isOpaque = false
        }
    }

    func draw(_ frame: ARFrame, orientation: UIInterfaceOrientation, viewSize: CGSize) {
        guard viewSize.width > 0, viewSize.height > 0 else { return }
        // The pixel buffer of the frame is the contents, not converted. Measured on the iPad
        // Pro 12.9: it shows as well as an image converted by Core Image (screen 0.441 against
        // 0.468, agreement 0.661 against 0.653), at no cost of conversion.
        let contents = frame.capturedImage
        // The contents fill the layer, so a point of the layer is an image point times the
        // size. The display transform turns image points into view points, both from 0 to 1.
        let toImage = CGAffineTransform(scaleX: 1 / viewSize.width, y: 1 / viewSize.height)
        let toView = CGAffineTransform(scaleX: viewSize.width, y: viewSize.height)
        let transform = toImage
            .concatenating(frame.displayTransform(for: orientation, viewportSize: viewSize))
            .concatenating(toView)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pictureLayer.bounds = CGRect(origin: .zero, size: viewSize)
        pictureLayer.position = .zero
        pictureLayer.contents = contents
        pictureLayer.setAffineTransform(transform)
        CATransaction.commit()
    }

    func remove() {
        pictureLayer.removeFromSuperlayer()
        pictureLayer.contents = nil
        guard let arView else { return }
        arView.environment.background = backgroundBefore
        arView.isOpaque = viewWasOpaque
        arView.backgroundColor = colorBefore
        for (layer, wasOpaque) in layersBefore {
            layer.isOpaque = wasOpaque
        }
    }
}
