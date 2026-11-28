import ARKit
import CoreImage
import Foundation
import IndoorAirMapperCore

/// Carries the camera image of one frame from the main actor to the encoding task. Safe for the
/// same reasons as the HVAC pipeline's handoff: the frame is a local of one tick, ARKit never
/// writes into a captured image after delivering it, and only the encoding task reads it.
private struct DatasetImageHandoff: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer
}

/// Task 59, point 3: while the Diagnostics switch "Save scan pictures for the dataset" is on, a
/// scan saves one camera picture every 2 seconds into the room folder (`DatasetFrames`), at most
/// 150, each with a sidecar of its time and the camera's pose. Nothing of the detection is drawn
/// on them. The export leaves them out.
///
/// Driven by the capture loop of the scan flow, which reads the frame on its own timer (never the
/// session delegate, docs/AR-SESSION-RULES.md rule 8). The frame is read through
/// `currentFrameWhileRunning` (rule 8a), and the pose only through `verifiedCameraTransform(for:)`
/// (rule 11): nil while the frame of the scan is not verified, and the sidecar says nil then.
/// The JPEG is made and written off the main thread, one picture at a time; a picture that is not
/// done when the next is due is simply the one picture of that moment.
@MainActor
final class DatasetFrameRecorder {
    private let sessionManager: ARSessionManager
    private let roomID: UUID
    private let roomDirectory: URL
    private let scanStartedAt: Date
    /// Task b98: the uptime when the recorder started, so a sidecar says the seconds since then and never the camera
    /// image's own time, which counts from the iPad's start.
    private let scanStartedUptime: TimeInterval
    private var schedule = DatasetFrameSchedule()
    /// Task 139: the numbers come from `DatasetFrameNumbers.shared`, so a picture of the scan before that is still being
    /// written never shares its number with one of this scan.
    private let numbers: DatasetFrameNumbers
    private var isWriting = false
    private var failures = 0

    init(sessionManager: ARSessionManager, roomID: UUID, roomDirectory: URL, scanStartedAt: Date, numbers: DatasetFrameNumbers = .shared) {
        self.sessionManager = sessionManager
        self.roomID = roomID
        self.roomDirectory = roomDirectory
        self.scanStartedAt = scanStartedAt
        scanStartedUptime = ProcessInfo.processInfo.systemUptime
        self.numbers = numbers
        AppLog.record("scan", "dataset pictures on")
    }

    var savedCount: Int { schedule.savedCount }

    func tick() {
        guard !isWriting, let frame = sessionManager.currentFrameWhileRunning, schedule.isDue(at: frame.timestamp) else { return }
        schedule.didSave(at: frame.timestamp)
        let number = numbers.next(inRoomDirectory: roomDirectory)
        if schedule.savedCount == 1 { AppLog.record("scan", "dataset pictures first number \(number)") }
        let resolution = frame.camera.imageResolution
        let sidecar = DatasetFrameSidecar(
            secondsSinceScanStart: DatasetFrameSidecar.secondsSinceScanStart(frameTimestamp: frame.timestamp, scanStartedUptime: scanStartedUptime),
            savedAt: Date(), scanStartedAt: scanStartedAt,
            cameraTransform: sessionManager.verifiedCameraTransform(for: roomID), intrinsics: frame.camera.intrinsics,
            imageWidth: Int(resolution.width), imageHeight: Int(resolution.height)
        )
        let handoff = DatasetImageHandoff(pixelBuffer: frame.capturedImage)
        let roomDirectory = roomDirectory
        isWriting = true
        Task { [weak self] in
            let saved = await Task.detached(priority: .utility) {
                DatasetFrameWriter.write(handoff, sidecar: sidecar, number: number, roomDirectory: roomDirectory)
            }.value
            self?.finished(saved: saved)
        }
    }

    /// The flight recorder's line at the end of the capture.
    func recordSummary() {
        AppLog.record("scan", "dataset pictures saved=\(schedule.savedCount) failed=\(failures) limit=\(DatasetFrames.maximumPerScan)")
    }

    private func finished(saved: Bool) {
        isWriting = false
        if !saved {
            failures += 1
            if failures == 1 { AppLog.record("scan", "dataset picture could not be saved") }
        }
    }
}

/// The JPEG and the files, off the main thread.
private enum DatasetFrameWriter {
    /// Created once: a CIContext is expensive to make and safe to use from several threads.
    static let context = CIContext(options: [.cacheIntermediates: false])

    static func write(_ handoff: DatasetImageHandoff, sidecar: DatasetFrameSidecar, number: Int, roomDirectory: URL) -> Bool {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return false }
        let image = CIImage(cvPixelBuffer: handoff.pixelBuffer)
        let options = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): DatasetFrames.jpegQuality]
        guard let jpeg = context.jpegRepresentation(of: image, colorSpace: colorSpace, options: options) else { return false }
        do {
            try DatasetFrames.write(jpeg: jpeg, sidecar: sidecar, number: number, roomDirectory: roomDirectory)
            return true
        } catch {
            return false
        }
    }
}
