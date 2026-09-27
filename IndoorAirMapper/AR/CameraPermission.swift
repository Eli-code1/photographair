import AVFoundation
import IndoorAirMapperCore

/// Camera access for scanning. ARKit and RoomPlan show only a black view when access is missing,
/// so the scan flow checks first and shows a specific message instead.
enum CameraPermission {
    /// Asks the user when they have not decided yet. Returns true only when the camera may be used.
    static func ensureGranted() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            AppLog.scan.info("Camera access was requested, granted: \(granted, privacy: .public)")
            return granted
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }
}
