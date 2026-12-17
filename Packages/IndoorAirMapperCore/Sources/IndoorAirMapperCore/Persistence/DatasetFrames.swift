import Foundation
import simd

/// Task 59, point 3: camera pictures of a scan saved for the lab's dataset, so real frames can be
/// boxed by hand and the vent detector measured on them (docs/VENT-DETECTOR.md; the owner's own rooms
/// are a test set, never trained on). While Settings, Research pictures, "Save scan pictures" is on
/// (`FeatureFlags.datasetFrameCapture`, on by default).
///
/// One picture every `intervalSeconds` of the capture, at most `maximumPerScan` per scan, the
/// camera image at its own size as a JPEG of quality `jpegQuality`, nothing of the detection drawn
/// on it. Each picture has a sidecar of the same name: the time of the camera image, the camera's
/// pose in the frame of the scan, its intrinsics, and the image size.
///
///     rooms/<room-id>/dataset-frames/frame-0001.jpg, frame-0001.json, ...
///
/// They are raw pictures of the rooms: the export leaves them out and its README doesn't name them.
/// Once checked like any picture they go to the lab as `dataset-frames` (docs/SYNC.md); they also
/// come off the iPad with the room's files. Deleting the room deletes them.
public enum DatasetFrames {
    public static let switchTitle = "Save scan pictures for the dataset"
    public static let folderName = "dataset-frames"
    public static let intervalSeconds: TimeInterval = 2
    public static let maximumPerScan = 150
    public static let jpegQuality = 0.85
    static let imageExtension = "jpg"
    static let sidecarExtension = "json"
    private static let prefix = "frame-"

    /// The room screen's line, when the folder exists.
    public static func savedLine(count: Int) -> String {
        "\(count) scan \(count == 1 ? "picture" : "pictures") saved for the dataset."
    }

    public static func baseName(number: Int) -> String {
        prefix + String(format: "%04ld", number)
    }

    public static func folder(inRoomDirectory roomDirectory: URL) -> URL {
        roomDirectory.appendingPathComponent(folderName, isDirectory: true)
    }

    /// The picture first, then its sidecar: a picture without a sidecar is what a stopped save
    /// left behind, and it is not counted.
    public static func write(jpeg: Data, sidecar: DatasetFrameSidecar, number: Int, roomDirectory: URL) throws {
        let folder = folder(inRoomDirectory: roomDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = baseName(number: number)
        try jpeg.write(to: folder.appendingPathComponent(name + "." + imageExtension), options: [.atomic])
        try JSONCoding.encoder().encode(sidecar).write(to: folder.appendingPathComponent(name + "." + sidecarExtension), options: [.atomic])
    }

    /// Pictures with their sidecar. Nil when the folder does not exist.
    public static func savedCount(inRoomDirectory roomDirectory: URL) -> Int? {
        guard let names = fileNames(inRoomDirectory: roomDirectory) else { return nil }
        let stems = Set(names.filter { $0.hasSuffix("." + sidecarExtension) }.map { String($0.dropLast(sidecarExtension.count + 1)) })
        return names.filter { $0.hasSuffix("." + imageExtension) && stems.contains(String($0.dropLast(imageExtension.count + 1))) }.count
    }

    /// The highest number of any file of the folder, 0 without one: a new scan goes on after it,
    /// so the pictures of an earlier scan of the room are kept.
    public static func highestNumber(inRoomDirectory roomDirectory: URL) -> Int {
        (fileNames(inRoomDirectory: roomDirectory) ?? []).compactMap { name -> Int? in
            guard name.hasPrefix(prefix) else { return nil }
            return Int(name.dropFirst(prefix.count).prefix { $0.isNumber })
        }.max() ?? 0
    }

    private static func fileNames(inRoomDirectory roomDirectory: URL) -> [String]? {
        let folder = folder(inRoomDirectory: roomDirectory)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        return (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }
}

/// Task 139 (store recheck, pass 17): the numbers of a room's dataset pictures. Each scan's recorder read the highest
/// number on disk when it started, so a picture of the scan before that was still being written when Scan Again
/// started had the same number as the new scan's first, and the later write replaced it. Numbers now come from one
/// place for the whole app: a room's first number goes on after its files, and a number once handed out is never
/// handed out again, whether or not its file is on disk yet.
public final class DatasetFrameNumbers: @unchecked Sendable {
    /// The one the app's recorders share.
    public static let shared = DatasetFrameNumbers()

    private let lock = NSLock()
    private var highestHandedOut: [String: Int] = [:]

    public init() {}

    /// The next free number of the room's pictures.
    public func next(inRoomDirectory roomDirectory: URL) -> Int {
        let key = roomDirectory.standardizedFileURL.path
        return lock.withLock {
            let highest = highestHandedOut[key] ?? DatasetFrames.highestNumber(inRoomDirectory: roomDirectory)
            let number = highest + 1
            highestHandedOut[key] = number
            return number
        }
    }
}

/// When the next picture of a scan is due. One per scan, started with the capture.
public struct DatasetFrameSchedule: Equatable, Sendable {
    public private(set) var savedCount = 0
    private var lastSavedAt: TimeInterval?

    public init() {}

    public func isDue(at now: TimeInterval) -> Bool {
        guard now.isFinite, savedCount < DatasetFrames.maximumPerScan else { return false }
        guard let lastSavedAt else { return true }
        return now - lastSavedAt >= DatasetFrames.intervalSeconds
    }

    public mutating func didSave(at now: TimeInterval) {
        savedCount += 1
        lastSavedAt = now
    }
}

/// The sidecar of one picture.
/// A version of its own (`SchemaVersionedDocument`), so `FileStore` reads version 2 as well as 1 (sync reads the pose and
/// time of a picture from here).
public struct DatasetFrameSidecar: Codable, Equatable, Sendable, SchemaVersionedDocument {
    /// Version 2 (task b98, App Store review N11): `secondsSinceScanStart` took the place of `frameTimestamp`, the camera
    /// image's own time (`ARFrame.timestamp`), which counts from the iPad's start and so told the lab when it was
    /// switched on.
    public static let currentSchemaVersion = 2

    public var schemaVersion = DatasetFrameSidecar.currentSchemaVersion
    /// Seconds from the start of the scan's pictures to this camera image. Nil only in a sidecar of version 1, whose
    /// `frameTimestamp` counted from the iPad's start and isn't read.
    public var secondsSinceScanStart: TimeInterval?
    public var savedAt: Date
    /// When the capture of the scan started, to tell the scans of a room apart.
    public var scanStartedAt: Date
    /// Camera to world, in the frame of the scan, column major (16 numbers). Nil while the frame
    /// of the scan was not verified (docs/AR-SESSION-RULES.md rule 11): no pose is stored then.
    public var cameraTransform: simd_float4x4?
    /// The camera's intrinsics for the image at its own size, column major (9 numbers).
    public var intrinsics: simd_float3x3?
    /// The image as stored: the camera's own landscape orientation, not turned.
    public var imageWidth: Int
    public var imageHeight: Int

    public init(
        secondsSinceScanStart: TimeInterval, savedAt: Date, scanStartedAt: Date, cameraTransform: simd_float4x4?,
        intrinsics: simd_float3x3?, imageWidth: Int, imageHeight: Int
    ) {
        self.secondsSinceScanStart = secondsSinceScanStart
        self.savedAt = savedAt
        self.scanStartedAt = scanStartedAt
        self.cameraTransform = cameraTransform
        self.intrinsics = intrinsics
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
    }

    /// The camera image's time (`ARFrame.timestamp`) less the uptime when the scan's pictures started; a camera image
    /// from a hair before that counts as the start.
    public static func secondsSinceScanStart(frameTimestamp: TimeInterval, scanStartedUptime: TimeInterval) -> TimeInterval {
        max(0, frameTimestamp - scanStartedUptime)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, secondsSinceScanStart, savedAt, scanStartedAt, cameraTransform, intrinsics, imageWidth, imageHeight
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        // A version 1 sidecar has `frameTimestamp` instead, which is left unread.
        secondsSinceScanStart = try container.decodeIfPresent(TimeInterval.self, forKey: .secondsSinceScanStart)
        savedAt = try container.decode(Date.self, forKey: .savedAt)
        scanStartedAt = try container.decode(Date.self, forKey: .scanStartedAt)
        imageWidth = try container.decode(Int.self, forKey: .imageWidth)
        imageHeight = try container.decode(Int.self, forKey: .imageHeight)
        if let values = try container.decodeIfPresent([Float].self, forKey: .cameraTransform), values.count == 16 {
            cameraTransform = simd_float4x4(
                SIMD4(values[0], values[1], values[2], values[3]), SIMD4(values[4], values[5], values[6], values[7]),
                SIMD4(values[8], values[9], values[10], values[11]), SIMD4(values[12], values[13], values[14], values[15])
            )
        }
        if let values = try container.decodeIfPresent([Float].self, forKey: .intrinsics), values.count == 9 {
            intrinsics = simd_float3x3(
                SIMD3(values[0], values[1], values[2]), SIMD3(values[3], values[4], values[5]), SIMD3(values[6], values[7], values[8])
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encodeIfPresent(secondsSinceScanStart, forKey: .secondsSinceScanStart)
        try container.encode(savedAt, forKey: .savedAt)
        try container.encode(scanStartedAt, forKey: .scanStartedAt)
        try container.encode(imageWidth, forKey: .imageWidth)
        try container.encode(imageHeight, forKey: .imageHeight)
        if let cameraTransform {
            let columns = [cameraTransform.columns.0, cameraTransform.columns.1, cameraTransform.columns.2, cameraTransform.columns.3]
            try container.encode(columns.flatMap { [$0.x, $0.y, $0.z, $0.w] }, forKey: .cameraTransform)
        }
        if let intrinsics {
            let columns = [intrinsics.columns.0, intrinsics.columns.1, intrinsics.columns.2]
            try container.encode(columns.flatMap { [$0.x, $0.y, $0.z] }, forKey: .intrinsics)
        }
    }
}
