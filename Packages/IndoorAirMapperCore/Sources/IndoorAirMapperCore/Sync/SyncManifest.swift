import CryptoKit
import simd
import Foundation

/// Task 81: what kind of file a room's file is, and which folder of the lab's file store it goes to.
/// The folders follow docs/SYNC.md: `devices/<device>/projects/<project>/rooms/<room>/<folder>/<name>.<12 of the sha256>.<ext>`.
public enum SyncFileKind: String, Codable, Sendable, CaseIterable {
    /// The room's own JSON files: room.json, annotations.json, airflow.json, hvac-candidates.json and the rest.
    case roomFile
    /// Task 62: the picture of an answered vent candidate, and its sidecar.
    case answeredPicture, answeredPictureSidecar
    /// The person's own photos of the room.
    case photo
    /// Task 59: the camera pictures saved during the scan, and their sidecars.
    case scanPicture, scanPictureSidecar
    case worldMap
    /// The RoomPlan model, room.usdz.
    case model
    /// project.json, under the project's folder.
    case projectFile
    /// Task 82: the room's CO2 readings, co2-readings.csv.
    case sensor
    /// A sensor's whole log, saved before its interval changed (`CO2SensorLogFile`). Its own kind,
    /// because the CO2Readings rows follow `sensor`, and this file must never become rows.
    case sensorLog
    /// Task 87: the app's flight recorder and self-test logs, under `devices/<device>/logs/`.
    case log
    /// Task b99: the lab's record of the person's yes (`ConsentLabRecord`), under `devices/<device>/consent/`.
    case consent
    /// Task b102: the lab's term map (`OntologyLabRecord`), under `devices/<device>/ontology/`.
    case ontology

    public var folder: String {
        switch self {
        case .roomFile: return "room"
        case .sensor, .sensorLog: return "sensor"
        case .answeredPicture, .answeredPictureSidecar: return HVACAnsweredPictures.folderName
        case .photo: return StoreFileNaming.photosFolder
        case .scanPicture, .scanPictureSidecar: return DatasetFrames.folderName
        case .worldMap: return "worldmap"
        case .model: return "model"
        case .projectFile: return "project"
        case .log: return "logs"
        case .consent: return "consent"
        case .ontology: return "ontology"
        }
    }

    /// The `kind` of the Pictures row. Nil for a file that gets no row.
    public var pictureKind: String? {
        switch self {
        case .scanPicture: return "scan"
        case .answeredPicture: return "answered"
        case .photo: return "photo"
        case .roomFile, .answeredPictureSidecar, .scanPictureSidecar, .worldMap, .model, .projectFile, .sensor, .sensorLog, .log, .consent, .ontology: return nil
        }
    }
}

/// What the Pictures row says about a picture, read from its sidecar (or, for a photo, from annotations.json).
public struct SyncPictureFacts: Codable, Equatable, Sendable {
    /// Camera to world in the frame of the scan, column major, 16 numbers. Nil when the sidecar has none.
    public var pose: [Float]?
    public var takenAt: Date
    /// For an answered picture: the answer, "confirmed supply", "rejected", "addedByHand returnAir".
    public var answer: String?

    public init(pose: [Float]?, takenAt: Date, answer: String?) {
        self.pose = pose
        self.takenAt = takenAt
        self.answer = answer
    }
}

/// A local change prevented an upload attempt. The next run builds a fresh plan.
public enum SyncUploadDeferred: String, Error, Sendable {
    case sourceChanged = "the local file changed after planning"
    case localCopyUnavailable = "the local upload copy could not be prepared"
    case pictureApprovalChanged = "a picture is no longer approved"
}

/// One file a room owns that is worth sending.
public struct SyncFile: Equatable, Sendable, Identifiable {
    struct PictureApproval: Equatable, Sendable {
        var directory: URL
        var hashes: Set<String>
    }

    public var id: String { labKeyPath }
    public var kind: SyncFileKind
    public var localURL: URL
    /// Relative to the room (or project) folder on the iPad, "dataset-frames/frame-0001.jpg".
    public var relativePath: String
    /// SHA-256 of the bytes, lowercase hex.
    public var sha256: String
    public var bytes: Int64
    /// Where it goes under the lab's file root: its own name with 12 of its hash (task 88). A sidecar
    /// takes its picture's hash, so the two sit together.
    public var labKeyPath: String
    /// Set for a picture that gets a Pictures row.
    public var picture: SyncPictureFacts?
    /// Replacement bytes prepared for the lab, while localURL still identifies the original file.
    var uploadData: Data? = nil
    private var originalSHA256: String?
    var pictureApproval: PictureApproval?

    /// The saved source before applying any preference about pictures. Row versions follow this hash.
    public var sourceSHA256: String { originalSHA256 ?? sha256 }

    /// The system can send a handoff later, without the app able to recheck a person's marks.
    public var allowsBackgroundHandoff: Bool {
        pictureApproval == nil && kind.pictureKind == nil && kind != .scanPictureSidecar && kind != .answeredPictureSidecar
    }

    public init(kind: SyncFileKind, localURL: URL, relativePath: String, sha256: String, bytes: Int64, labKeyPath: String, picture: SyncPictureFacts?) {
        self.kind = kind
        self.localURL = localURL
        self.relativePath = relativePath
        self.sha256 = sha256
        self.bytes = bytes
        self.labKeyPath = labKeyPath
        self.picture = picture
    }

    mutating func setUploadData(_ data: Data) {
        originalSHA256 = sourceSHA256
        uploadData = data
        sha256 = SyncManifest.sha256(of: data)
        bytes = Int64(data.count)
    }

    func checkedSourceData() throws -> Data {
        let data = try Data(contentsOf: localURL)
        guard SyncManifest.sha256(of: data) == sourceSHA256 else { throw SyncUploadDeferred.sourceChanged }
        return data
    }

    /// Vent and sampler rows use the annotation snapshot. Their fields exclude photo references.
    public func annotationsForRows() throws -> RoomAnnotations {
        let data = try uploadData ?? checkedSourceData()
        return try SchemaMigration.decode(RoomAnnotations.self, from: data, file: relativePath)
    }

    /// Task 133, review 1: the snapshot with its positions in the scan's frame, as every row says they are: a file of a
    /// room with a scan frame offset that the app hasn't opened since it was written by an older build holds positions
    /// placed on the model in the model's numbers (`HandPlacedFrame`). `alignment` is the room's scan-alignment.json
    /// from this run (`scanAlignmentForRows(roomID:)`).
    public func annotationsForRows(alignment: ScanAlignmentDocument?) throws -> RoomAnnotations {
        HandPlacedFrame.inTheScansFrame(try annotationsForRows(), offset: alignment?.scanFrameOffset)
    }

    /// Task 133, review 1: the room's scan-alignment.json from the bytes this run sends, nil when this is another file,
    /// it can't be read, or it names another room.
    public func scanAlignmentForRows(roomID: UUID) -> ScanAlignmentDocument? {
        guard relativePath == RoomArtifact.scanAlignment.fileName else { return nil }
        return CameraRoomModel.alignment(from: uploadData ?? (try? checkedSourceData()), roomID: roomID)
    }

    public var stillApprovedForUpload: Bool {
        guard let approval = pictureApproval else { return true }
        guard let book = SyncPeopleBook.loadIfReadable(fromDirectory: approval.directory) else { return false }
        return approval.hashes.allSatisfy { book.lets(sha256: $0) }
    }

    /// A snapshot is hashed after copying so a concurrent edit cannot change an agreed payload.
    public func stageUpload(at destination: URL) throws {
        let manager = FileManager.default
        guard !manager.fileExists(atPath: destination.path) else {
            throw SyncUploadDeferred.localCopyUnavailable
        }
        do {
            if let uploadData {
                try uploadData.write(to: destination, options: .withoutOverwriting)
            } else {
                try manager.copyItem(at: localURL, to: destination)
            }
            guard try SyncManifest.sha256(ofFileAt: destination) == sha256 else {
                throw SyncUploadDeferred.sourceChanged
            }
        } catch let deferred as SyncUploadDeferred {
            try? manager.removeItem(at: destination)
            throw deferred
        } catch {
            try? manager.removeItem(at: destination)
            throw SyncUploadDeferred.localCopyUnavailable
        }
    }

    func put(using client: LabKeyClient) async throws -> LabKeyAnswer {
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent("sync-payload-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staged) }
        try stageUpload(at: staged)
        try Task.checkCancellation()
        guard stillApprovedForUpload else { throw SyncUploadDeferred.pictureApprovalChanged }
        return try await client.putFile(at: staged, to: labKeyPath)
    }
}

/// Task 81: what a room owns that is worth sending, in the order of the design: the room's files
/// first (the facts of a room reach the lab in a minute on any link), the CO2 readings (task 82),
/// then the answered pictures, the photos, the scan pictures with their sidecars, the world map,
/// the model. Task 88: every file keeps its own name with the first 12 of its hash before the
/// extension (`room-geometry.22b98a45e061.json`), so a person can read the lab's file browser and a
/// second send of the same bytes still lands on the same name, where the refusal means "already there".
///
/// A picture counts only with its sidecar (a picture without one is what a stopped save left
/// behind). The record of what was sent (`SendRecord.fileName`), half written files
/// (`FileStore.temporaryMarker`) and hidden files stay out. A file that cannot be read is left out
/// of this run and tried again next time.
public enum SyncManifest {
    private static let roomJSONFiles = Set([
        "room.json", "annotations.json", "room-geometry.json", "airflow.json",
        CO2SessionsFile.fileName, OpeningStateLog.fileName, HVACAnswerLog.fileName, VentMoveLog.fileName,
        // Task 111: the CO2 sensor's spot placed on the Room Scanned screen; nothing in it stays on the iPad.
        CO2SensorSpotFromTheScan.fileName,
    ] + RoomArtifact.allCases.map(\.fileName).filter { $0.hasSuffix(".json") })

    /// Task 88 (code audit PIPE-2): the files that hold Vision's feature prints of candidate pictures. Those pictures never
    /// pass the picture check (they never leave the iPad), and the export already leaves the print out
    /// (`ExportHVACAnswers`), so the upload does too: the file goes with bytes of its own, everything else in it kept.
    /// Review of task 98: the CO2 sessions' steady clock mark (`CO2SessionsFile.keysKeptOnTheIPad`) stays the same way.
    static let keysKeptOnTheIPad: [String: Set<String>] = [
        RoomArtifact.hvacCandidates.fileName: ["featurePrint"],
        HVACAnswerLog.fileName: ["featurePrint"],
        CO2SessionsFile.fileName: CO2SessionsFile.keysKeptOnTheIPad,
    ]

    /// Files that go with their own bytes when they hold none of the keys kept back. Every sessions file written before
    /// task 98 has no mark, and the lab already holds those bytes under their own name, so they are not sent again.
    /// (The two vent files have gone re-encoded since build 97, so they stay that way: changing them now would send
    /// every one again.)
    static let sentAsTheyAreWithoutKeptKeys: Set<String> = [CO2SessionsFile.fileName]

    /// Review 2 of task 101 (should fix 1): what an answered vent picture's sidecar keeps on the iPad, the same print as
    /// hvac-answers.json.
    static let answeredSidecarKeysKeptOnTheIPad: Set<String> = ["featurePrint"]

    /// What of a room's file may leave the iPad: the file as it is, bytes of its own, or nothing (it can't be read).
    enum LeavingBytes: Equatable {
        case asItIs
        case bytes(Data)
        case unreadable
    }

    /// Review of task 101 (must fix 1): the one rule for what leaves the iPad of a file, for the lab and for Share Pictures
    /// for Research alike, so the two can't drift. A file of `keysKeptOnTheIPad` goes without those keys; an answered
    /// vent picture's sidecar without its feature print; a scan picture's sidecar goes as today's version, which has no
    /// `frameTimestamp` (the camera's time since the iPad started, in sidecars written before task b98).
    /// Review 2 of task 101 (minor 1): one old time still goes. Vent candidates carried in an hvac-candidates.json
    /// written before task b98 keep `firstSeen` and `lastSeen` as the iPad saved them then (seconds since it started).
    /// Taking them out would change every candidates file's bytes, and with them its name at the lab, so the lab would
    /// get every file again; newer files count those times from a moment of each launch. `relativePath` is the path in
    /// the room folder.
    static func leavingBytes(ofFileAt url: URL, relativePath: String) -> LeavingBytes {
        let name = (relativePath as NSString).lastPathComponent
        if let keys = keysKeptOnTheIPad[name], !relativePath.contains("/") {
            guard let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) else { return .unreadable }
            if sentAsTheyAreWithoutKeptKeys.contains(name), !holds(keys, object) { return .asItIs }
            guard let stripped = try? JSONSerialization.data(withJSONObject: dropping(keys, object), options: [.sortedKeys]) else { return .unreadable }
            return .bytes(stripped)
        }
        // Review 2 of task 101 (should fix 1): an answered vent picture's sidecar carries the candidate's feature print in
        // its facts, so it goes without it. Its lab name comes from its picture's hash, so the stripped bytes keep the
        // name and nothing is sent again. One without a print goes as it is.
        if relativePath.hasPrefix(HVACAnsweredPictures.folderName + "/"), relativePath.hasSuffix(".json") {
            let keys = answeredSidecarKeysKeptOnTheIPad
            guard let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) else { return .unreadable }
            guard holds(keys, object) else { return .asItIs }
            guard let stripped = try? JSONSerialization.data(withJSONObject: dropping(keys, object), options: [.sortedKeys]) else { return .unreadable }
            return .bytes(stripped)
        }
        if relativePath.hasPrefix(DatasetFrames.folderName + "/"), relativePath.hasSuffix(".json") {
            guard var frame = try? FileStore().read(DatasetFrameSidecar.self, from: url) else { return .unreadable }
            frame.schemaVersion = DatasetFrameSidecar.currentSchemaVersion
            guard let data = try? JSONCoding.encoder().encode(frame) else { return .unreadable }
            return .bytes(data)
        }
        return .asItIs
    }

    /// The file as it may leave the iPad (`leavingBytes`), named by the bytes that go; nil (left out of this run, as a
    /// file that can't be read) when it isn't JSON.
    static func leaving(_ file: SyncFile) -> SyncFile? {
        switch leavingBytes(ofFileAt: file.localURL, relativePath: file.relativePath) {
        case .asItIs:
            return file
        case .unreadable:
            return nil
        case .bytes(let data):
            var upload = file
            upload.setUploadData(data)
            let folder = (file.labKeyPath as NSString).deletingLastPathComponent
            upload.labKeyPath = folder + "/" + labFileName(for: file.relativePath, sha256: upload.sha256)
            return upload
        }
    }

    private static func holds(_ keys: Set<String>, _ value: Any) -> Bool {
        if let object = value as? [String: Any] {
            return object.contains { keys.contains($0.key) || holds(keys, $0.value) }
        }
        if let array = value as? [Any] { return array.contains { holds(keys, $0) } }
        return false
    }

    private static func dropping(_ keys: Set<String>, _ value: Any) -> Any {
        if let object = value as? [String: Any] {
            var kept: [String: Any] = [:]
            for (key, inner) in object where !keys.contains(key) { kept[key] = dropping(keys, inner) }
            return kept
        }
        if let array = value as? [Any] { return array.map { dropping(keys, $0) } }
        return value
    }

    public static func projectFolder(deviceID: String, projectID: UUID) -> String {
        "devices/\(deviceID)/projects/\(projectID.uuidString)"
    }

    public static func roomFolder(deviceID: String, projectID: UUID, roomID: UUID) -> String {
        projectFolder(deviceID: deviceID, projectID: projectID) + "/rooms/" + roomID.uuidString
    }

    /// Task 94 (code audit SYNC-16): `hashes` keeps each file's hash by its size and change date, so a run with nothing new
    /// doesn't read gigabytes again (the copy made before each PUT is hashed again anyway).
    public static func files(forRoomDirectory room: URL, deviceID: String, projectID: UUID, roomID: UUID, hashes: PictureHashCache? = nil) -> [SyncFile] {
        guard isDirectory(room) else { return [] }
        let base = roomFolder(deviceID: deviceID, projectID: projectID, roomID: roomID)
        let annotations = try? FileStore().read(RoomAnnotations.self, from: room.appendingPathComponent("annotations.json"))
        var result: [SyncFile] = []
        // Only known research records go. Local preferences, decision books and recovery files stay.
        for name in regularFileNames(in: room) where roomJSONFiles.contains(name) {
            let found = file(.roomFile, at: room.appendingPathComponent(name), relativePath: name, base: base, facts: nil, hashes: hashes)
            result += keysKeptOnTheIPad[name] == nil ? found : found.compactMap(leaving)
        }
        // Task 82: the CO2 readings, right after the room's files: they are small and the lab wants them soon.
        let readings = room.appendingPathComponent(CO2ReadingsFile.fileName)
        if isRegularFile(readings) {
            result += file(.sensor, at: readings, relativePath: CO2ReadingsFile.fileName, base: base, facts: nil, hashes: hashes)
        }
        for name in regularFileNames(in: room) where CO2SensorLogFile.isLogFile(name) {
            result += file(.sensorLog, at: room.appendingPathComponent(name), relativePath: name, base: base, facts: nil, hashes: hashes)
        }
        result += pictures(in: room, kind: .answeredPicture, sidecarKind: .answeredPictureSidecar, base: base, hashes: hashes) { sidecar in
            guard let answer = try? FileStore().read(HVACAnsweredPictureSidecar.self, from: sidecar) else { return nil }
            let text = [answer.outcome.rawValue, answer.assignedType?.rawValue].compactMap { $0 }.joined(separator: " ")
            return SyncPictureFacts(pose: nil, takenAt: answer.date, answer: text)
        }
        let photos = room.appendingPathComponent(StoreFileNaming.photosFolder, isDirectory: true)
        for name in regularFileNames(in: photos) {
            let relativePath = StoreFileNaming.photosFolder + "/" + name
            let url = photos.appendingPathComponent(name)
            let annotation = annotations?.photos.first { $0.relativePath == relativePath }
            let takenAt = annotation?.capturedAt ?? modificationDate(of: url)
            let facts = SyncPictureFacts(pose: annotation?.cameraTransform?.matrix, takenAt: takenAt, answer: nil)
            result += file(.photo, at: url, relativePath: relativePath, base: base, facts: facts, hashes: hashes)
        }
        result += pictures(in: room, kind: .scanPicture, sidecarKind: .scanPictureSidecar, base: base, hashes: hashes) { sidecar in
            guard let frame = try? FileStore().read(DatasetFrameSidecar.self, from: sidecar) else { return nil }
            return SyncPictureFacts(pose: frame.cameraTransform.map(flatten), takenAt: frame.savedAt, answer: nil)
        }
        let worldMap = room.appendingPathComponent(RoomArtifact.worldMap.fileName)
        if isRegularFile(worldMap) {
            result += file(.worldMap, at: worldMap, relativePath: RoomArtifact.worldMap.fileName, base: base, facts: nil, hashes: hashes)
        }
        let model = room.appendingPathComponent(RoomArtifact.usdz.fileName)
        if isRegularFile(model) {
            result += file(.model, at: model, relativePath: RoomArtifact.usdz.fileName, base: base, facts: nil, hashes: hashes)
        }
        return result
    }

    /// The project's own file, project.json, under `devices/<device>/projects/<project>/project/`.
    public static func files(forProjectDirectory project: URL, deviceID: String, projectID: UUID, hashes: PictureHashCache? = nil) -> [SyncFile] {
        let url = project.appendingPathComponent("project.json")
        guard isRegularFile(url) else { return [] }
        return file(.projectFile, at: url, relativePath: "project.json", base: projectFolder(deviceID: deviceID, projectID: projectID), facts: nil, hashes: hashes)
    }

    /// How many characters of the hash go into a name in the lab.
    public static let hashInName = 12

    /// Task 88: `<stem>.<first 12 of the sha256>.<ext>`, the extension in lower case. Only the last dot
    /// starts the extension; a name without one gets none.
    public static func labFileName(for name: String, sha256: String) -> String {
        let short = String(sha256.prefix(hashInName))
        guard let dot = name.lastIndex(of: ".") else { return name + "." + short }
        let stem = String(name[..<dot])
        let fileExtension = name[name.index(after: dot)...].lowercased()
        let head = stem.isEmpty ? short : stem + "." + short
        return fileExtension.isEmpty ? head : head + "." + fileExtension
    }

    /// SHA-256 of the file's bytes, read in pieces so a world map of 30 MB is not loaded whole.
    /// Task 94 (SYNC-16): from the cache when the file's size and change date are the same, else read.
    static func fileHash(of url: URL, _ hashes: PictureHashCache?) -> String? {
        if let hashes { return hashes.hash(of: url) }
        return try? sha256(ofFileAt: url)
    }

    public static func sha256(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Helpers

    static func sha256(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The picture, then its sidecar, for every pair in the folder, by name.
    private static func pictures(in room: URL, kind: SyncFileKind, sidecarKind: SyncFileKind, base: String, hashes: PictureHashCache?, facts: (URL) -> SyncPictureFacts?) -> [SyncFile] {
        let folder = room.appendingPathComponent(kind.folder, isDirectory: true)
        let names = regularFileNames(in: folder)
        let pictures = Set(names.filter { $0.hasSuffix(".jpg") }.map { String($0.dropLast(4)) })
        let sidecars = Set(names.filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
        var result: [SyncFile] = []
        for stem in pictures.intersection(sidecars).sorted() {
            let pictureURL = folder.appendingPathComponent(stem + ".jpg")
            let sidecarURL = folder.appendingPathComponent(stem + ".json")
            let sent = file(kind, at: pictureURL, relativePath: kind.folder + "/" + stem + ".jpg", base: base, facts: facts(sidecarURL), hashes: hashes)
            guard let picture = sent.first else { continue }
            // The sidecar takes its picture's name and hash, so the two sit together on the server.
            guard let hash = fileHash(of: sidecarURL, hashes), let bytes = byteCount(of: sidecarURL) else { continue }
            var sidecar = SyncFile(
                kind: sidecarKind, localURL: sidecarURL, relativePath: kind.folder + "/" + stem + ".json", sha256: hash, bytes: bytes,
                labKeyPath: base + "/" + kind.folder + "/" + labFileName(for: stem + ".json", sha256: picture.sha256), picture: nil
            )
            // The sidecar keeps its picture's name, so only its bytes change (`leavingBytes`).
            switch leavingBytes(ofFileAt: sidecarURL, relativePath: sidecar.relativePath) {
            case .asItIs: break
            case .unreadable: continue
            case .bytes(let data): sidecar.setUploadData(data)
            }
            result.append(contentsOf: [picture, sidecar])
        }
        return result
    }

    /// Empty when the file cannot be read.
    private static func file(_ kind: SyncFileKind, at url: URL, relativePath: String, base: String, facts: SyncPictureFacts?, hashes: PictureHashCache? = nil) -> [SyncFile] {
        guard let hash = fileHash(of: url, hashes), let bytes = byteCount(of: url) else { return [] }
        let name = labFileName(for: url.lastPathComponent, sha256: hash)
        return [SyncFile(kind: kind, localURL: url, relativePath: relativePath, sha256: hash, bytes: bytes, labKeyPath: base + "/" + kind.folder + "/" + name, picture: facts)]
    }

    private static func flatten(_ matrix: simd_float4x4) -> [Float] {
        [matrix.columns.0, matrix.columns.1, matrix.columns.2, matrix.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] }
    }

    /// Sorted names of the regular files of a folder, without hidden files and half written ones.
    static func regularFileNames(in folder: URL) -> [String] {
        guard isDirectory(folder) else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { !$0.hasPrefix(".") && !$0.contains(FileStore.temporaryMarker) && isRegularFile(folder.appendingPathComponent($0)) }
            .sorted()
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    static func isDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    private static func byteCount(of url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init)
    }

    private static func modificationDate(of url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date(timeIntervalSince1970: 0)
    }
}
