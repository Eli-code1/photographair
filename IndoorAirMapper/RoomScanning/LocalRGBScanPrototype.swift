#if DEBUG
import ARKit
import CoreImage
import ImageIO
import SceneKit
import SwiftUI
import simd

/// Experimental, local-only capture. It deliberately never writes a production Room or starts sync.
@MainActor
struct LocalRGBScanPrototypeView: View {
    @State private var capture = LocalRGBScanCapture()

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("Local RGB prototype")
                    .font(.headline)
                Text("Engineering preview. Does not measure a finished room or place vents or samplers.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if !ARWorldTrackingConfiguration.isSupported {
                    ContentUnavailableView("Camera tracking unavailable", systemImage: "camera.fill",
                                           description: Text("Run this Debug build on an ARKit-capable iPhone or iPad to record a scan."))
                } else if let scene = capture.reviewScene {
                    SceneView(scene: scene, options: [.allowsCameraControl])
                        .accessibilityLabel("Sparse tracked room points")
                    Text("Review in 3D · \(capture.pointCount) tracked points")
                    if capture.localCapture != nil {
                        Text("Capture saved in the app’s local files.")
                    }
                    Button("Scan Again") { capture.reset() }
                } else if capture.isScanning {
                    LocalRGBCameraPreview(session: capture.session)
                        .accessibilityLabel("Live camera")
                    Text(capture.status)
                        .font(.caption)
                        .monospacedDigit()
                        .accessibilityIdentifier("rgbCaptureStatus")
                    Button("Finish Scan") { capture.finish() }
                        .buttonStyle(.borderedProminent)
                        .task {
                            while capture.isScanning && !Task.isCancelled {
                                capture.sample()
                                try? await Task.sleep(for: .milliseconds(450))
                            }
                        }
                    Button("Cancel", role: .cancel) { capture.reset() }
                } else {
                    ContentUnavailableView("Scan a room", systemImage: "viewfinder",
                                           description: Text("Walk slowly and view the same surfaces from different positions."))
                    Button("Start Scan") { capture.start() }
                        .buttonStyle(.borderedProminent)
                }
                if let notice = capture.notice {
                    Text(notice).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding()
            .navigationTitle("PhotographAir Lab")
            .onDisappear { capture.stopCamera() }
        }
    }
}

/// ARKit can estimate camera poses and visual landmarks without requesting scene depth or a mesh.
@MainActor
private struct LocalRGBCameraPreview: UIViewRepresentable {
    let session: ARSession

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session = session
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {}
}

@MainActor @Observable
private final class LocalRGBScanCapture {
    struct Frame: Codable {
        let uptimeSeconds: TimeInterval
        let jpeg: Data
        let width: Int
        let height: Int
        /// ARKit's native sensor orientation; JPEG is not rotated. Matrices are column-major.
        let intrinsicsColumnMajor: [Float]
        let cameraToWorldColumnMajor: [Float]
    }

    struct CaptureFile: Codable {
        var schemaVersion = 1
        var coordinateSystem = "ARKit world; right-handed; Y up; metres; tracking estimates, not validated"
        var frameImageOrientation = "native sensor; no EXIF rotation applied"
        let frames: [Frame]
        /// Flat xyz triples. These are sparse tracked landmarks, not surfaces or validated dimensions.
        let worldPointsXYZ: [Float]
    }

    private struct GridCell: Hashable { let x: Int; let y: Int; let z: Int }

    let session = ARSession()
    private let imageContext = CIContext(options: [.cacheIntermediates: false])
    private var frames: [Frame] = []
    private var worldPoints: [GridCell: SIMD3<Float>] = [:]
    private var lastSamplePose: simd_float4x4?
    private var lastSampleTime: TimeInterval = 0
    private var sampleInterval: TimeInterval = 0.45
    private static let maxFrames = 64
    private static let maxPoints = 80000
    private var firstTimestamp: TimeInterval?
    private(set) var isScanning = false
    private(set) var reviewScene: SCNScene?
    private(set) var localCapture: URL?
    private(set) var notice: String?
    private(set) var status = "Starting camera tracking…"
    var pointCount: Int { worldPoints.count }

    func start() {
        guard ARWorldTrackingConfiguration.isSupported else { return }
        reset()
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.isAutoFocusEnabled = true
        // In particular: no sceneDepth, smoothedSceneDepth, sceneReconstruction or RoomPlan.
        isScanning = true
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    func stopCamera() {
        session.pause()
        isScanning = false
    }

    func reset() {
        stopCamera()
        reviewScene = nil
        localCapture = nil
        notice = nil
        status = "Starting camera tracking…"
        frames.removeAll(keepingCapacity: true)
        worldPoints.removeAll(keepingCapacity: true)
        lastSamplePose = nil
        lastSampleTime = 0
        sampleInterval = 0.45
        firstTimestamp = nil
    }

    func sample() {
        guard isScanning, let frame = session.currentFrame else { return }
        guard case .normal = frame.camera.trackingState else {
            status = "Limited tracking. Move slowly past a textured surface."
            return
        }
        if let cloud = frame.rawFeaturePoints {
            for point in cloud.points {
                guard worldPoints.count < Self.maxPoints else { break }
                guard point.x.isFinite, point.y.isFinite, point.z.isFinite,
                      simd_length(point) < 1000 else { continue }
                let cell = GridCell(x: Int(floor(point.x / 0.045)),
                                    y: Int(floor(point.y / 0.045)),
                                    z: Int(floor(point.z / 0.045)))
                worldPoints[cell] = worldPoints[cell] ?? point
            }
        }
        let pose = frame.camera.transform
        if frame.timestamp > lastSampleTime + sampleInterval,
           isDistinct(from: lastSamplePose, to: pose) {
            let image = CIImage(cvPixelBuffer: frame.capturedImage)
            let scale = min(1, 1280 / max(image.extent.width, image.extent.height))
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let extent = scaled.extent.integral
            let resized = scaled.clampedToExtent().cropped(to: extent)
            guard let jpeg = imageContext.jpegRepresentation(of: resized,
                                                              colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                              options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.78])
            else { return }
            // Cover the full walk instead of silently dropping the end of a longer scan.
            if frames.count >= Self.maxFrames {
                frames = frames.enumerated().compactMap { $0.offset.isMultiple(of: 2) ? $0.element : nil }
                sampleInterval *= 2
            }
            let k = frame.camera.intrinsics
            let xs = Float(scale), ys = Float(scale)
            frames.append(Frame(uptimeSeconds: frame.timestamp,
                                jpeg: jpeg, width: Int(extent.width), height: Int(extent.height),
                                intrinsicsColumnMajor: [k.columns.0.x * xs, k.columns.0.y * ys, k.columns.0.z,
                                                        k.columns.1.x * xs, k.columns.1.y * ys, k.columns.1.z,
                                                        k.columns.2.x * xs, k.columns.2.y * ys, k.columns.2.z],
                                cameraToWorldColumnMajor: Self.columns(pose)))
            lastSampleTime = frame.timestamp
            lastSamplePose = pose
        }
        if firstTimestamp == nil { firstTimestamp = frame.timestamp }
        let seconds = Int(frame.timestamp - (firstTimestamp ?? frame.timestamp))
        status = "\(seconds / 60):\(String(format: "%02d", seconds % 60)) · \(frames.count) pictures · \(pointCount) points"
    }

    func finish() {
        sample()
        stopCamera()
        guard frames.count >= 3, pointCount >= 20, hasCaptureBaseline else {
            notice = "Not enough tracked views to review. Try a slower pass from more than one position."
            return
        }
        let points = Array(worldPoints.values)
        reviewScene = Self.makeScene(points)
        do {
            // App-private local cache. Never enters the project store, Photos, or the LabKey queue.
            let dir = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
                .appendingPathComponent("LocalRGBPrototype", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("last-capture.json")
            let document = CaptureFile(frames: frames,
                                       worldPointsXYZ: points.flatMap { [$0.x, $0.y, $0.z] })
            try JSONEncoder().encode(document).write(to: url, options: [.atomic, .completeFileProtection])
            localCapture = url
        } catch {
            notice = "The 3D review is available, but the local capture could not be saved."
        }
    }

    private var hasCaptureBaseline: Bool {
        guard let first = frames.first else { return false }
        let position: (Frame) -> SIMD3<Float> = { frame in
            let m = frame.cameraToWorldColumnMajor
            return SIMD3<Float>(m[12], m[13], m[14])
        }
        let origin = position(first)
        return frames.contains { simd_distance(origin, position($0)) >= 0.25 }
    }

    private func isDistinct(from old: simd_float4x4?, to new: simd_float4x4) -> Bool {
        guard let old else { return true }
        let delta = old.columns.3 - new.columns.3
        return simd_length(delta) >= 0.13 || simd_dot(old.columns.2, new.columns.2) < 0.972
    }

    private static func columns(_ m: simd_float4x4) -> [Float] {
        (0..<4).flatMap { c in (0..<4).map { r in m[c][r] } }
    }

    private static func makeScene(_ points: [SIMD3<Float>]) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = UIColor.black
        let vertices = SCNGeometrySource(vertices: points.map { SCNVector3($0.x, $0.y, $0.z) })
        let element = SCNGeometryElement(indices: points.indices.map(UInt32.init), primitiveType: .point)
        element.pointSize = 5
        element.minimumPointScreenSpaceRadius = 1
        element.maximumPointScreenSpaceRadius = 5
        let geometry = SCNGeometry(sources: [vertices], elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor.systemTeal
        geometry.materials = [material]
        scene.rootNode.addChildNode(SCNNode(geometry: geometry))
        let center = points.reduce(SIMD3<Float>(repeating: 0), +) / Float(points.count)
        let radius = max(1, points.map { simd_length($0 - center) }.max() ?? 1)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zFar = Double(radius * 10 + 10)
        camera.simdPosition = center + SIMD3<Float>(radius * 1.2, radius, radius * 1.4)
        camera.look(at: SCNVector3(center.x, center.y, center.z))
        scene.rootNode.addChildNode(camera)
        return scene
    }
}
#endif
