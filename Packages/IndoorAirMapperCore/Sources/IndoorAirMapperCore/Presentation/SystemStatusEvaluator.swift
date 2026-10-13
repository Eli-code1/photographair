import Foundation

/// Thresholds for the "Storage available" row of the field readiness checklist (spec §136).
public enum SystemStatusConstants {
    public static let lowStorageWarningBytes: Int64 = 500_000_000
    public static let criticalStorageBytes: Int64 = 100_000_000
}

public enum SystemStatusLevel: Equatable, Sendable { case ok, warning, critical }

/// Mirrors `AVAuthorizationStatus` without the app target needing to import AVFoundation into the
/// package (package code never imports UIKit-adjacent frameworks).
public enum CameraPermissionState: Equatable, Sendable { case authorized, notDetermined, denied, restricted }

/// What the app target found when it tried to write a probe file into the project store root.
public enum StorageWritableState: Equatable, Sendable {
    case writable
    case notWritable
    /// The in-memory UI testing environment has no disk root to probe.
    case inMemoryTesting
}

public struct SystemStatusRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var level: SystemStatusLevel
    public var detail: String
    public var showsOpenSettingsAction: Bool

    public init(id: String, title: String, level: SystemStatusLevel, detail: String, showsOpenSettingsAction: Bool = false) {
        self.id = id
        self.title = title
        self.level = level
        self.detail = detail
        self.showsOpenSettingsAction = showsOpenSettingsAction
    }
}

/// Plain values gathered by the app target. Kept separate from how they were obtained (AVFoundation
/// permission checks, ARKit capability checks, a filesystem probe) so the decision logic below is a
/// pure function that runs anywhere `swift test` runs.
public struct SystemStatusInput: Equatable, Sendable {
    public var isLiDARSupported: Bool
    public var cameraPermission: CameraPermissionState
    public var sceneReconstructionSupported: Bool
    public var freeBytes: Int64?
    public var storageWritable: StorageWritableState
    /// Set when `AppEnvironment` fell back to an in-memory store. When present it takes over the
    /// storage-writable row regardless of `storageWritable`, since there is nothing left to probe.
    public var storageWarning: String?
    public var automaticHVACEnabled: Bool
    public var airflowEnabled: Bool
    /// `VentSuggestionText.availability(_:)` for the current state, or nil to leave the row out.
    public var ventTypeSuggestionDetail: String?

    public init(
        isLiDARSupported: Bool,
        cameraPermission: CameraPermissionState,
        sceneReconstructionSupported: Bool,
        freeBytes: Int64?,
        storageWritable: StorageWritableState,
        storageWarning: String?,
        automaticHVACEnabled: Bool,
        airflowEnabled: Bool,
        ventTypeSuggestionDetail: String? = nil
    ) {
        self.isLiDARSupported = isLiDARSupported
        self.cameraPermission = cameraPermission
        self.sceneReconstructionSupported = sceneReconstructionSupported
        self.freeBytes = freeBytes
        self.storageWritable = storageWritable
        self.storageWarning = storageWarning
        self.automaticHVACEnabled = automaticHVACEnabled
        self.airflowEnabled = airflowEnabled
        self.ventTypeSuggestionDetail = ventTypeSuggestionDetail
    }
}

/// The field readiness checklist of spec §136, as a pure function: given plain values, returns the
/// rows a researcher checks before walking into a site. No permission API, filesystem call, or
/// SwiftUI type appears here, so this is tested without a simulator.
public enum SystemStatusEvaluator {
    public static func evaluate(_ input: SystemStatusInput) -> [SystemStatusRow] {
        let rows = [
            lidarRow(input),
            cameraRow(input),
            sceneReconstructionRow(input),
            storageAvailableRow(input),
            storageWritableRow(input),
            featureFlagRow(id: "automaticHVAC", title: "Automatic HVAC", enabled: input.automaticHVACEnabled),
            featureFlagRow(id: "airflow", title: "Airflow", enabled: input.airflowEnabled)
        ]
        // Always ok: when Apple Intelligence is missing the built-in rules still suggest (spec §135).
        guard let detail = input.ventTypeSuggestionDetail else { return rows }
        return rows + [SystemStatusRow(id: "ventTypeSuggestions", title: VentSuggestionText.statusRowTitle, level: .ok, detail: detail)]
    }

    /// Always uses "." as the decimal separator, regardless of `locale`: this text is read by
    /// whoever is holding the iPad, but the number itself follows the project-wide rule that
    /// numbers never depend on device region (Review Focus 5).
    public static func formatFreeSpace(_ bytes: Int64, locale: Locale = .current) -> String {
        let gigabyte = 1_000_000_000.0
        let megabyte = 1_000_000.0
        let value = Double(bytes)
        if value >= gigabyte {
            return "\(fixedPointDecimal(value / gigabyte, fractionDigits: 1)) GB free"
        }
        return "\(fixedPointDecimal(value / megabyte, fractionDigits: 0)) MB free"
    }

    /// `en_US_POSIX` is pinned on purpose so the caller's `locale` parameter (which exists to
    /// document that this function was checked against locale input, per Review Focus 5) can never
    /// change the decimal separator that ends up in the string.
    private static func fixedPointDecimal(_ value: Double, fractionDigits: Int) -> String {
        String(format: "%.\(fractionDigits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func lidarRow(_ input: SystemStatusInput) -> SystemStatusRow {
        guard input.isLiDARSupported else {
            return SystemStatusRow(
                id: "lidar", title: "LiDAR", level: .critical,
                detail: ScanError.unsupportedDevice.errorDescription ?? "This iPad does not have LiDAR."
            )
        }
        return SystemStatusRow(id: "lidar", title: "LiDAR", level: .ok, detail: "LiDAR is available on this iPad.")
    }

    private static func cameraRow(_ input: SystemStatusInput) -> SystemStatusRow {
        switch input.cameraPermission {
        case .authorized:
            return SystemStatusRow(id: "camera", title: "Camera", level: .ok, detail: "Camera access is allowed.")
        case .notDetermined:
            return SystemStatusRow(
                id: "camera", title: "Camera", level: .warning,
                detail: "Camera access has not been requested yet. It will be requested the first time you scan a room."
            )
        case .denied:
            return SystemStatusRow(
                id: "camera", title: "Camera", level: .critical,
                detail: "Camera access is denied. Allow camera access for \(AppIdentity.screenName) in Settings to scan a room.",
                showsOpenSettingsAction: true
            )
        case .restricted:
            return SystemStatusRow(
                id: "camera", title: "Camera", level: .critical,
                detail: "Camera access is restricted on this iPad, for example by a device management profile."
            )
        }
    }

    private static func sceneReconstructionRow(_ input: SystemStatusInput) -> SystemStatusRow {
        guard input.sceneReconstructionSupported else {
            return SystemStatusRow(
                id: "sceneReconstruction", title: "Scene reconstruction", level: .critical,
                detail: "Scene reconstruction with classification is not supported on this iPad."
            )
        }
        return SystemStatusRow(
            id: "sceneReconstruction", title: "Scene reconstruction", level: .ok,
            detail: "Scene reconstruction with classification is supported."
        )
    }

    private static func storageAvailableRow(_ input: SystemStatusInput) -> SystemStatusRow {
        guard let freeBytes = input.freeBytes else {
            return SystemStatusRow(
                id: "storageAvailable", title: "Storage available", level: .critical,
                detail: "Free storage space could not be determined."
            )
        }
        let formatted = formatFreeSpace(freeBytes)
        if freeBytes < SystemStatusConstants.criticalStorageBytes {
            return SystemStatusRow(
                id: "storageAvailable", title: "Storage available", level: .critical,
                detail: "\(formatted). Free up space before scanning a room."
            )
        }
        if freeBytes < SystemStatusConstants.lowStorageWarningBytes {
            return SystemStatusRow(
                id: "storageAvailable", title: "Storage available", level: .warning,
                detail: "\(formatted). Consider freeing up space soon."
            )
        }
        return SystemStatusRow(id: "storageAvailable", title: "Storage available", level: .ok, detail: formatted)
    }

    /// A non-nil `storageWarning` means `AppEnvironment` already gave up on disk storage, so it
    /// takes over this row instead of a fresh probe result.
    private static func storageWritableRow(_ input: SystemStatusInput) -> SystemStatusRow {
        if let warning = input.storageWarning {
            return SystemStatusRow(id: "storageWritable", title: "Project storage writable", level: .critical, detail: warning)
        }
        switch input.storageWritable {
        case .writable:
            return SystemStatusRow(id: "storageWritable", title: "Project storage writable", level: .ok, detail: "Project storage is writable.")
        case .notWritable:
            return SystemStatusRow(
                id: "storageWritable", title: "Project storage writable", level: .critical,
                detail: "Project storage could not be written to. Check available storage space, then try again."
            )
        case .inMemoryTesting:
            return SystemStatusRow(id: "storageWritable", title: "Project storage writable", level: .ok, detail: "In-memory store (testing)")
        }
    }

    private static func featureFlagRow(id: String, title: String, enabled: Bool) -> SystemStatusRow {
        SystemStatusRow(id: id, title: title, level: .ok, detail: enabled ? "Experimental, on" : "Experimental, off")
    }
}
