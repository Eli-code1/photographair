import Foundation
import IndoorAirMapperCore
import simd
import UIKit

/// A stand-in for RoomPlan so the scan flow can be shown in the simulator and in previews (spec §108).
///
/// It is used only when the device has no LiDAR AND the app was launched with `-useMockRoomCapture`.
/// Its geometry is saved with the source `fixture`, so it can never be mistaken for a real scan (spec §8).
@MainActor
final class MockRoomCaptureService: RoomCapturing {
    static let launchArgument = "-useMockRoomCapture"
    static let processingDelay: Duration = .seconds(2)

    let captureView: UIView
    private(set) var hasStarted = false
    private let outcome = RoomCaptureOutcomeBox()
    private var deliveryTask: Task<Void, Never>?

    #if DEBUG && targetEnvironment(simulator)
    private var replayTask: Task<Void, Never>?
    private(set) var replaySample: ScanReplay.Sample?
    private var scenario: ScanReplay?

    init(replay: ScanReplay) {
        scenario = replay
        let view = ReplayCameraView()
        view.backgroundColor = .black
        view.isAccessibilityElement = true
        view.accessibilityLabel = "Simulated room capture"
        view.accessibilityIdentifier = "scan.mockCaptureView"
        captureView = view
    }
    #endif

    init() {
        let label = UILabel()
        label.text = "Simulated room capture"
        label.textAlignment = .center
        label.textColor = .white
        label.backgroundColor = .darkGray
        label.accessibilityIdentifier = "scan.mockCaptureView"
        captureView = label
    }

    func startCapture() {
        #if DEBUG && targetEnvironment(simulator)
        if let scenario {
            let start = ProcessInfo.processInfo.systemUptime
            replayTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
                    let sample = scenario.sample(elapsed)
                    self.replaySample = sample
                    self.hasStarted = sample.started
                    (self.captureView as? ReplayCameraView)?.sample = sample
                    do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                }
            }
            return
        }
        #endif
        hasStarted = true
    }

    func finishCapture() {
        guard hasStarted else { return }
        #if DEBUG && targetEnvironment(simulator)
        replayTask?.cancel()
        #endif
        deliveryTask?.cancel()
        deliveryTask = Task { [weak self] in
            try? await Task.sleep(for: Self.processingDelay)
            guard !Task.isCancelled else { return }
            self?.outcome.resolve(.success(.fixture(Self.makeGeometry(capturedAt: Date()))))
        }
    }

    func cancelCapture() {
        #if DEBUG && targetEnvironment(simulator)
        replayTask?.cancel()
        #endif
        deliveryTask?.cancel()
        outcome.resolve(.failure(CancellationError()))
    }

    func result() async throws -> RoomCaptureResult {
        try await outcome.value()
    }

    // MARK: - Fixed geometry

    /// A 4 m by 3 m room, 2.5 m high, with the floor at y = 0 and the center of the floor at the
    /// world origin. One door, one window, one table.
    static func makeGeometry(capturedAt: Date) -> RoomGeometry {
        let width: Float = 4
        let length: Float = 3
        let height: Float = 2.5
        let quarterTurn = Float.pi / 2

        var surfaces: [RoomSurface] = []
        var objects: [RoomObject] = []

        // A surface is a rectangle in its local XY plane with the normal along local Z.
        // Turning about world Y by an angle points that normal toward (sin angle, 0, cos angle).
        let walls: [(center: SIMD3<Float>, yaw: Float, width: Float)] = [
            (SIMD3(0, height / 2, -length / 2), 0, width),
            (SIMD3(0, height / 2, length / 2), .pi, width),
            (SIMD3(-width / 2, height / 2, 0), quarterTurn, length),
            (SIMD3(width / 2, height / 2, 0), -quarterTurn, length),
        ]
        var wallIDs: [UUID] = []
        for wall in walls {
            guard let transform = yawed(wall.yaw, at: wall.center) else { continue }
            let surface = RoomSurface(
                kind: .wall,
                transform: transform,
                dimensions: CodableVector3(x: wall.width, y: height, z: 0),
                confidence: .high
            )
            wallIDs.append(surface.id)
            surfaces.append(surface)
        }

        if let transform = yawed(0, at: SIMD3(1.2, 1.0, -length / 2)) {
            surfaces.append(RoomSurface(
                kind: .door,
                transform: transform,
                dimensions: CodableVector3(x: 0.9, y: 2.0, z: 0),
                confidence: .high,
                doorIsOpen: false,
                parentID: wallIDs.first
            ))
        }
        if let transform = yawed(.pi, at: SIMD3(-0.8, 1.4, length / 2)) {
            surfaces.append(RoomSurface(
                kind: .window,
                transform: transform,
                dimensions: CodableVector3(x: 1.2, y: 1.0, z: 0),
                confidence: .medium,
                parentID: wallIDs.dropFirst().first
            ))
        }

        // Turning about X by minus a quarter turn points the local Z normal straight up.
        let floorRotation = simd_float4x4(simd_quatf(angle: -quarterTurn, axis: SIMD3(1, 0, 0)))
        if let transform = try? SpatialTransform(validating: floorRotation) {
            surfaces.append(RoomSurface(
                kind: .floor,
                transform: transform,
                dimensions: CodableVector3(x: width, y: length, z: 0),
                confidence: .high
            ))
        }

        if let transform = try? SpatialTransform(translation: SIMD3(0.5, 0.37, 0.2)) {
            objects.append(RoomObject(
                category: "table",
                transform: transform,
                dimensions: CodableVector3(x: 1.4, y: 0.74, z: 0.7),
                confidence: .medium
            ))
        }

        return RoomGeometry(source: .fixture, surfaces: surfaces, objects: objects, capturedAt: capturedAt)
    }

    private static func yawed(_ radians: Float, at center: SIMD3<Float>) -> SpatialTransform? {
        try? SpatialTransform(translation: center).rotatedAboutWorldY(radians: radians)
    }
}

#if DEBUG && targetEnvironment(simulator)
@MainActor
private final class ReplayCameraView: UIView {
    var sample: ScanReplay.Sample? {
        didSet {
            if sample?.started == true { accessibilityValue = "Scanner started" }
            else if sample?.fresh == true { accessibilityValue = "Frames without scanner" }
            else { accessibilityValue = "Waiting for pictures" }
            setNeedsDisplay()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), bounds.height > 0, bounds.width > 0,
              let sample, let time = sample.frameMS else { return }
        context.setFillColor(UIColor(red: 0.06, green: 0.11, blue: 0.18, alpha: 1).cgColor)
        context.fill(bounds)
        for line in ScanReplay.scene(frameMS: time, scanning: sample.started, aspect: bounds.width / bounds.height) {
            let color: UIColor = switch line.kind {
            case "edge": .systemMint
            case "opening": .systemOrange
            case "grid": .darkGray
            default: .lightGray
            }
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(line.kind == "edge" || line.kind == "opening" ? 4 : 1)
            context.move(to: CGPoint(x: line.a.x * bounds.width, y: line.a.y * bounds.height))
            context.addLine(to: CGPoint(x: line.b.x * bounds.width, y: line.b.y * bounds.height))
            context.strokePath()
        }
    }
}
#endif
