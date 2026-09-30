import ARKit
import CoreImage
import Metal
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

/// Way `layerUnderView`: the image in a layer under the camera view, and the camera view with a
/// clear background, so that only what is drawn in the room comes from RealityKit.
@MainActor
final class CameraPictureUnderView: OwnCameraPictureDrawing {
    enum Drawing: String, CaseIterable {
        /// The pixel buffer of the frame as the contents of the layer, not converted.
        case pixelBuffer
        /// Converted to an image by Core Image, at half the size.
        case rendered
    }

    var drawing: Drawing = .pixelBuffer
    private let pictureLayer = CALayer()
    private weak var arView: ARView?
    private let backgroundBefore: ARView.Environment.Background
    private let viewWasOpaque: Bool
    private let colorBefore: UIColor?
    private let layersBefore: [(layer: CALayer, wasOpaque: Bool)]
    private lazy var imageContext = CIContext()

    var recordName: String {
        "layerUnderView.\(drawing.rawValue)"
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
        let contents: Any?
        switch drawing {
        case .pixelBuffer:
            contents = frame.capturedImage
        case .rendered:
            let image = CIImage(cvPixelBuffer: frame.capturedImage).transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
            contents = imageContext.createCGImage(image, from: image.extent)
        }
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

/// Way `sceneBackground`: the image on a plane in the scene, far behind everything that is
/// drawn in the room, put where the camera of the frame sees it. RealityKit then turns and
/// cuts it the way it draws everything else, so no display transform is needed.
@MainActor
final class CameraPictureBehindScene: OwnCameraPictureDrawing {
    /// Markers farther than this from the iPad are behind the picture. Rooms are smaller.
    static let distanceMeters: Float = 10
    /// The texture has half the size of the camera image.
    static let textureScale = 0.5

    /// Core Image and RealityKit do not count the rows of a texture from the same side.
    var flipsVertically = true
    private let anchor = AnchorEntity(world: matrix_identity_float4x4)
    private var plane: ModelEntity?
    private var texture: LowLevelTexture?
    private var hasFailed = false
    private let queue: MTLCommandQueue?
    private let imageContext: CIContext?
    private weak var arView: ARView?

    var recordName: String {
        "sceneBackground.flipped=\(flipsVertically)" + (hasFailed ? ".failed" : "")
    }

    init(arView: ARView) {
        self.arView = arView
        let device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        imageContext = device.map { CIContext(mtlDevice: $0) }
        arView.scene.addAnchor(anchor)
    }

    func draw(_ frame: ARFrame, orientation: UIInterfaceOrientation, viewSize: CGSize) {
        let resolution = frame.camera.imageResolution
        guard !hasFailed, let plane = plane ?? makePlane(for: resolution), let texture, let queue, let imageContext,
              let buffer = queue.makeCommandBuffer() else { return }
        let width = CGFloat(texture.descriptor.width)
        let height = CGFloat(texture.descriptor.height)
        var image = CIImage(cvPixelBuffer: frame.capturedImage)
            .transformed(by: CGAffineTransform(scaleX: width / resolution.width, y: height / resolution.height))
        if flipsVertically {
            image = image.transformed(by: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height))
        }
        let target = texture.replace(using: buffer)
        imageContext.render(
            image, to: target, commandBuffer: buffer, bounds: CGRect(x: 0, y: 0, width: width, height: height),
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        )
        buffer.commit()
        plane.setTransformMatrix(frame.camera.transform * Self.placement(of: frame.camera), relativeTo: nil)
    }

    /// Where the image lies in the space of the camera of the frame: at `distanceMeters` in
    /// front of it, as large as the camera sees there. ARKit's camera looks along minus z,
    /// with x to the right and y up of the image as the sensor delivers it.
    private static func placement(of camera: ARCamera) -> simd_float4x4 {
        let intrinsics = camera.intrinsics
        let focalX = intrinsics.columns.0.x, focalY = intrinsics.columns.1.y
        let centerX = intrinsics.columns.2.x, centerY = intrinsics.columns.2.y
        let width = Float(camera.imageResolution.width), height = Float(camera.imageResolution.height)
        let distance = distanceMeters
        var matrix = matrix_identity_float4x4
        matrix.columns.0.x = width / focalX * distance
        matrix.columns.1.y = height / focalY * distance
        matrix.columns.3 = SIMD4<Float>(
            (width / 2 - centerX) / focalX * distance,
            -(height / 2 - centerY) / focalY * distance,
            -distance,
            1
        )
        return matrix
    }

    private func makePlane(for resolution: CGSize) -> ModelEntity? {
        let descriptor = LowLevelTexture.Descriptor(
            pixelFormat: .bgra8Unorm,
            width: Int(resolution.width * Self.textureScale),
            height: Int(resolution.height * Self.textureScale),
            depth: 1,
            mipmapLevelCount: 1,
            textureUsage: [.shaderRead, .shaderWrite]
        )
        guard let texture = try? LowLevelTexture(descriptor: descriptor), let resource = try? TextureResource(from: texture) else {
            hasFailed = true
            return nil
        }
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = .init(tint: .white, texture: .init(resource))
        let plane = ModelEntity(mesh: .generatePlane(width: 1, height: 1), materials: [material])
        anchor.addChild(plane)
        self.texture = texture
        self.plane = plane
        return plane
    }

    func remove() {
        arView?.scene.removeAnchor(anchor)
        plane = nil
        texture = nil
    }
}
