#if DEBUG
// Debug builds only. Supporting types of DeviceSelfTest.

import ARKit
import AVFoundation
import IndoorAirMapperCore
import SwiftUI

struct SelfTestFailure: Error {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

/// Plain values copied out of one ARFrame. The frame is released before `read` returns.
struct FrameSample {
    var timestamp: TimeInterval
    var cameraPosition: SIMD3<Float>
    /// Direction the back camera looks in, in world space.
    var cameraForward: SIMD3<Float>
    var tracking: TrackingQuality
    /// Tracking state with the reason, for example "limited(insufficientFeatures)".
    var trackingDetail: String
    var meshAnchorIDs: Set<UUID>
    var anchorCount: Int
    /// Position of the probe anchor as seen from the camera, nil when the anchor is not in the session.
    var probeInCamera: SIMD3<Float>?

    var summary: String {
        "camera=\(SelfTestText.describe(cameraPosition)) forward=\(SelfTestText.describe(cameraForward)) "
            + "tracking=\(trackingDetail) anchors=\(anchorCount) "
            + "meshAnchors=\(meshAnchorIDs.count) probePresent=\(probeInCamera != nil)"
    }

    @MainActor
    static func read(from session: ARSession, probeID: UUID?) -> FrameSample? {
        guard let frame = session.currentFrame else { return nil }
        let cameraTransform = frame.camera.transform
        var meshIDs = Set<UUID>()
        var probeInCamera: SIMD3<Float>?
        for anchor in frame.anchors {
            if anchor is ARMeshAnchor {
                meshIDs.insert(anchor.identifier)
            }
            if anchor.identifier == probeID {
                let local = cameraTransform.inverse * anchor.transform.columns.3
                probeInCamera = SIMD3(local.x, local.y, local.z)
            }
        }
        let camera = cameraTransform.columns.3
        // An ARKit camera looks along its local minus Z axis.
        let backward = cameraTransform.columns.2
        return FrameSample(
            timestamp: frame.timestamp,
            cameraPosition: SIMD3(camera.x, camera.y, camera.z),
            cameraForward: -SIMD3(backward.x, backward.y, backward.z),
            tracking: ARSessionStatus.quality(of: frame.camera.trackingState),
            trackingDetail: SelfTestText.describe(frame.camera.trackingState),
            meshAnchorIDs: meshIDs,
            anchorCount: frame.anchors.count,
            probeInCamera: probeInCamera
        )
    }
}

/// Turns values into the short text of the SELFTEST lines.
enum SelfTestText {
    /// Tracking states that mean ARKit started tracking again instead of continuing.
    static let restartStates: Set<String> = ["limited(initializing)", "notAvailable"]

    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    static func describe(_ vector: SIMD3<Float>) -> String {
        String(format: "(%.3f,%.3f,%.3f)", vector.x, vector.y, vector.z)
    }

    static func describe(_ value: Float?) -> String {
        value.map { String(format: "%.4f", $0) } ?? "none"
    }

    static func describe(_ value: Int?) -> String {
        value.map(String.init) ?? "none"
    }

    static func describe(_ phase: ScanFlowModel.Phase) -> String {
        switch phase {
        case .preparing: return "preparing"
        case .rescanBlocked: return "rescanBlocked"
        case .guidance: return "guidance"
        case .starting: return "starting"
        case .capturing: return "capturing"
        case .processing: return "processing"
        case .complete: return "complete"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        }
    }

    static func describe(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown"
        }
    }

    static func describe(_ state: ARCamera.TrackingState) -> String {
        switch state {
        case .normal:
            return "normal"
        case .notAvailable:
            return "notAvailable"
        case .limited(let reason):
            switch reason {
            case .initializing: return "limited(initializing)"
            case .excessiveMotion: return "limited(excessiveMotion)"
            case .insufficientFeatures: return "limited(insufficientFeatures)"
            case .relocalizing: return "limited(relocalizing)"
            @unknown default: return "limited(unknown)"
            }
        }
    }

    static func describe(_ configuration: ARConfiguration?) -> String {
        guard let configuration else { return "none" }
        var parts = ["type=\(type(of: configuration))"]
        let format = configuration.videoFormat
        parts.append("video=\(Int(format.imageResolution.width))x\(Int(format.imageResolution.height))@\(format.framesPerSecond)")
        parts.append("worldAlignment=\(configuration.worldAlignment.rawValue)")
        parts.append("frameSemantics=\(configuration.frameSemantics.rawValue)")
        if let world = configuration as? ARWorldTrackingConfiguration {
            parts.append("sceneReconstruction=\(world.sceneReconstruction.rawValue)")
            parts.append("planeDetection=\(world.planeDetection.rawValue)")
        }
        return parts.joined(separator: " ")
    }
}

/// Shows the device self test instead of `content` when the launch arguments ask for it.
/// The self test works with the app's own environment, so it saves through the real project store.
struct DeviceSelfTestGate<Content: View>: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var selfTest: DeviceSelfTest?
    @ViewBuilder let content: () -> Content

    private var isRequested: Bool {
        DeviceSelfTest.requestedMode(in: ProcessInfo.processInfo.arguments) != nil
    }

    var body: some View {
        if isRequested {
            Group {
                if let selfTest {
                    DeviceSelfTestView(selfTest: selfTest)
                } else {
                    Color(.systemBackground).ignoresSafeArea()
                }
            }
            .task {
                if selfTest == nil {
                    selfTest = DeviceSelfTest.requested(in: ProcessInfo.processInfo.arguments, environment: environment)
                }
            }
        } else {
            content()
        }
    }
}

/// Shows the real scan flow while the self test drives it, and the printed lines underneath.
struct DeviceSelfTestView: View {
    let selfTest: DeviceSelfTest

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let target = selfTest.target {
                ScanFlowView(projectID: target.projectID, roomID: target.roomID, model: target.model)
                    .id(target.id)
            } else if selfTest.showsCamera {
                SelfTestCameraView()
            } else {
                Color(.systemBackground).ignoresSafeArea()
            }
            if let annotation = selfTest.annotation {
                AnnotateView(projectID: annotation.projectID, roomID: annotation.roomID, model: annotation)
                    .id(annotation.roomID)
            }
            if let instruction = selfTest.instruction {
                SelfTestInstructionView(text: instruction, countdown: selfTest.countdown)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(selfTest.lines.suffix(6).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.caption2.monospaced())
                        .lineLimit(1)
                }
            }
            .padding(8)
            .background(.black.opacity(0.6))
            .foregroundStyle(.white)
            .allowsHitTesting(false)
        }
        .task { await selfTest.run() }
    }
}
#endif
