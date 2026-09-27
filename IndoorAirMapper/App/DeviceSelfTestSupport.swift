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
        case .guidance: return "guidance"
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
struct DeviceSelfTestGate<Content: View>: View {
    @State private var selfTest = DeviceSelfTest.requested(in: ProcessInfo.processInfo.arguments)
    @ViewBuilder let content: () -> Content

    var body: some View {
        if let selfTest {
            DeviceSelfTestView(selfTest: selfTest)
                .environment(selfTest.environment)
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
            } else {
                Color(.systemBackground).ignoresSafeArea()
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

/// Passes every call to the wrapped store and remembers the size of each artifact it was given.
/// The in-memory store cannot hand artifacts back, so this is how the self test sees what was stored.
actor ArtifactRecordingStore: ProjectStoring {
    private let wrapped: any ProjectStoring
    private var sizes: [UUID: [RoomArtifact: Int]] = [:]

    init(wrapping wrapped: any ProjectStoring) {
        self.wrapped = wrapped
    }

    func saveArtifact(_ data: Data, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        try await wrapped.saveArtifact(data, kind: kind, projectID: projectID, roomID: roomID)
        sizes[roomID, default: [:]][kind] = data.count
    }

    func importArtifact(from sourceURL: URL, kind: RoomArtifact, projectID: UUID, roomID: UUID) async throws {
        let size = try? sourceURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
        try await wrapped.importArtifact(from: sourceURL, kind: kind, projectID: projectID, roomID: roomID)
        sizes[roomID, default: [:]][kind] = size ?? 0
    }

    func artifactSizes(roomID: UUID) -> [RoomArtifact: Int] {
        sizes[roomID] ?? [:]
    }

    func listProjects() async throws -> [ProjectSummary] { try await wrapped.listProjects() }
    func createProject(_ draft: ProjectDraft) async throws -> Project { try await wrapped.createProject(draft) }
    func loadProject(id: UUID) async throws -> Project { try await wrapped.loadProject(id: id) }
    func saveProject(_ project: Project) async throws { try await wrapped.saveProject(project) }
    func deleteProject(id: UUID) async throws { try await wrapped.deleteProject(id: id) }
    func createRoom(projectID: UUID, name: String) async throws -> RoomRecord {
        try await wrapped.createRoom(projectID: projectID, name: name)
    }
    func roomSummaries(projectID: UUID) async throws -> [RoomSummary] { try await wrapped.roomSummaries(projectID: projectID) }
    func loadRoom(projectID: UUID, roomID: UUID) async throws -> RoomRecord {
        try await wrapped.loadRoom(projectID: projectID, roomID: roomID)
    }
    func saveRoom(_ room: RoomRecord) async throws { try await wrapped.saveRoom(room) }
    func deleteRoom(projectID: UUID, roomID: UUID) async throws {
        try await wrapped.deleteRoom(projectID: projectID, roomID: roomID)
    }
    func loadAnnotations(projectID: UUID, roomID: UUID) async throws -> RoomAnnotations {
        try await wrapped.loadAnnotations(projectID: projectID, roomID: roomID)
    }
    func saveAnnotations(_ annotations: RoomAnnotations, projectID: UUID) async throws {
        try await wrapped.saveAnnotations(annotations, projectID: projectID)
    }
    func loadGeometry(projectID: UUID, roomID: UUID) async throws -> RoomGeometry? {
        try await wrapped.loadGeometry(projectID: projectID, roomID: roomID)
    }
    func saveGeometry(_ geometry: RoomGeometry, projectID: UUID, roomID: UUID) async throws {
        try await wrapped.saveGeometry(geometry, projectID: projectID, roomID: roomID)
    }
    func loadAirflow(projectID: UUID, roomID: UUID) async throws -> AirflowDocument {
        try await wrapped.loadAirflow(projectID: projectID, roomID: roomID)
    }
    func saveAirflow(_ document: AirflowDocument, projectID: UUID) async throws {
        try await wrapped.saveAirflow(document, projectID: projectID)
    }
    func artifactURL(_ kind: RoomArtifact, projectID: UUID, roomID: UUID) async -> URL? {
        await wrapped.artifactURL(kind, projectID: projectID, roomID: roomID)
    }
    func savePhoto(_ data: Data, fileExtension: String, projectID: UUID, roomID: UUID) async throws -> String {
        try await wrapped.savePhoto(data, fileExtension: fileExtension, projectID: projectID, roomID: roomID)
    }
    func deletePhoto(relativePath: String, projectID: UUID, roomID: UUID) async throws {
        try await wrapped.deletePhoto(relativePath: relativePath, projectID: projectID, roomID: roomID)
    }
    func fileURL(relativePath: String, projectID: UUID, roomID: UUID) async -> URL? {
        await wrapped.fileURL(relativePath: relativePath, projectID: projectID, roomID: roomID)
    }
    func saveTrainingSample(
        image: Data,
        fileExtension: String,
        metadata: HVACTrainingSample,
        projectID: UUID,
        roomID: UUID
    ) async throws {
        try await wrapped.saveTrainingSample(
            image: image,
            fileExtension: fileExtension,
            metadata: metadata,
            projectID: projectID,
            roomID: roomID
        )
    }
    func roomDirectoryURL(projectID: UUID, roomID: UUID) async -> URL? {
        await wrapped.roomDirectoryURL(projectID: projectID, roomID: roomID)
    }
}
#endif
