import Foundation
import IndoorAirMapperCore
import RoomPlan

/// What was saved for one finished scan.
struct ScanSaveSummary: Equatable, Sendable {
    var room: RoomRecord
    var geometry: RoomGeometry
    var elementCounts: ScanElementCounts
    /// Size of captured-room.json. Nil for fixture geometry, which has no CapturedRoom.
    var capturedRoomBytes: Int?
    /// Size of captured-room-data.json. Nil when the raw scan was not available or could not be saved.
    var capturedRoomDataBytes: Int?
    /// Size of room.usdz. Nil when the model file could not be created.
    var usdzBytes: Int?
    /// True when a real scan has no room.usdz. The user is told, and the room is still saved.
    var modelFileFailed: Bool
}

/// How many elements RoomPlan reported, before conversion. Comparing these with the converted
/// geometry shows whether the converter had to skip anything.
struct ScanElementCounts: Equatable, Sendable {
    var walls = 0
    var doors = 0
    var windows = 0
    var openings = 0
    var floors = 0
    var objects = 0
}

/// Saves everything a scan produced. Each file is saved as soon as it is ready, so a failure in a
/// later step never costs the user the earlier ones (spec §94, §134).
struct ScanResultSaver: Sendable {
    let store: any ProjectStoring

    /// Runs off the main actor: encoding a scan and exporting USDZ can take seconds (spec §88).
    @concurrent
    func save(
        _ result: RoomCaptureResult,
        projectID: UUID,
        roomID: UUID,
        capturedAt: Date
    ) async throws -> ScanSaveSummary {
        switch result {
        case .roomPlan(let room, let rawData):
            return try await save(room: room, rawData: rawData, projectID: projectID, roomID: roomID, capturedAt: capturedAt)
        case .fixture(let geometry):
            try await store.saveGeometry(geometry, projectID: projectID, roomID: roomID)
            let record = try await markComplete(geometry: geometry, projectID: projectID, roomID: roomID, completedAt: capturedAt)
            return ScanSaveSummary(
                room: record,
                geometry: geometry,
                elementCounts: Self.counts(in: geometry),
                capturedRoomBytes: nil,
                capturedRoomDataBytes: nil,
                usdzBytes: nil,
                modelFileFailed: false
            )
        }
    }

    private func save(
        room: CapturedRoom,
        rawData: CapturedRoomData?,
        projectID: UUID,
        roomID: UUID,
        capturedAt: Date
    ) async throws -> ScanSaveSummary {
        // Order: the processed room and the app's own geometry come first because the rest of the
        // app needs them. The raw scan and the USDZ model are the two steps that may fail without
        // failing the scan, so they come after the room is already safely recorded.
        let capturedRoomBytes = try await saveCapturedRoom(room, projectID: projectID, roomID: roomID)

        let geometry = RoomGeometryConverter.convert(room, capturedAt: capturedAt)
        try await store.saveGeometry(geometry, projectID: projectID, roomID: roomID)
        let record = try await markComplete(geometry: geometry, projectID: projectID, roomID: roomID, completedAt: capturedAt)

        let rawDataBytes = await saveRawData(rawData, projectID: projectID, roomID: roomID)
        let usdzBytes = await saveModelFile(room, projectID: projectID, roomID: roomID)

        return ScanSaveSummary(
            room: record,
            geometry: geometry,
            elementCounts: ScanElementCounts(
                walls: room.walls.count,
                doors: room.doors.count,
                windows: room.windows.count,
                openings: room.openings.count,
                floors: room.floors.count,
                objects: room.objects.count
            ),
            capturedRoomBytes: capturedRoomBytes,
            capturedRoomDataBytes: rawDataBytes,
            usdzBytes: usdzBytes,
            modelFileFailed: usdzBytes == nil
        )
    }

    // MARK: - Steps

    /// Everything a scan produces, in the coordinate frame of that scan.
    static let scanArtifacts: [RoomArtifact] = [.capturedRoom, .capturedRoomData, .usdz, .scanAlignment, .hvacCandidates]

    /// Call when a new capture has really started. A new scan has a new coordinate frame, so
    /// the files of the previous scan of this room are removed and the room record says
    /// "not scanned" until the new scan is saved. If the new scan fails or is cancelled later,
    /// the room is a consistent room without a scan, never a mix of two scans.
    ///
    /// This happens at the start and not when the scan is saved, because the HVAC pipeline
    /// writes hvac-candidates.json DURING the capture. Deleting at the end would delete the
    /// candidates of the new scan.
    @concurrent
    func beginNewScan(projectID: UUID, roomID: UUID, at date: Date) async throws {
        for kind in Self.scanArtifacts {
            try await store.deleteArtifact(kind, projectID: projectID, roomID: roomID)
        }
        // Task 18: the candidate thumbnails belong to hvac-candidates.json and go with it.
        try await store.deleteCandidateThumbnails(projectID: projectID, roomID: roomID, keeping: [])
        try await store.deleteGeometry(projectID: projectID, roomID: roomID)
        let room = try await store.loadRoom(projectID: projectID, roomID: roomID)
        if let reset = ScanRules.roomRecordForNewScan(room, at: date) {
            try await store.saveRoom(reset)
            AppLog.scan.info("Previous scan of the room removed, the room is marked as not scanned")
        }
    }

    /// RoomPlan's own types are written with a plain JSONEncoder, exactly as Apple's format defines
    /// them, so RoomPlan can decode the files again later with a plain JSONDecoder.
    private func saveCapturedRoom(_ room: CapturedRoom, projectID: UUID, roomID: UUID) async throws -> Int {
        let data: Data
        do {
            data = try JSONEncoder().encode(room)
        } catch {
            AppLog.scan.error("CapturedRoom could not be encoded: \(String(describing: error), privacy: .public)")
            throw ScanError.roomProcessingFailed(reason: "the scanned room could not be written")
        }
        try await store.saveArtifact(data, kind: .capturedRoom, projectID: projectID, roomID: roomID)
        AppLog.scan.info("Saved captured-room.json, \(data.count, privacy: .public) bytes")
        return data.count
    }

    /// The raw scan is a bonus for later reprocessing (spec §16). A failure is logged and the scan still succeeds.
    private func saveRawData(_ rawData: CapturedRoomData?, projectID: UUID, roomID: UUID) async -> Int? {
        guard let rawData else {
            AppLog.scan.notice("RoomPlan did not hand over the raw scan. captured-room-data.json was not written.")
            return nil
        }
        do {
            let data = try JSONEncoder().encode(rawData)
            try await store.saveArtifact(data, kind: .capturedRoomData, projectID: projectID, roomID: roomID)
            AppLog.scan.info("Saved captured-room-data.json, \(data.count, privacy: .public) bytes")
            return data.count
        } catch {
            AppLog.scan.error("captured-room-data.json could not be saved: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// RoomPlan writes USDZ only to a file URL, so the model is exported to a temporary file and
    /// then handed to the store, which copies it into the room folder.
    private func saveModelFile(_ room: CapturedRoom, projectID: UUID, roomID: UUID) async -> Int? {
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory.appendingPathComponent("scan-\(UUID().uuidString)", isDirectory: true)
        let fileURL = folder.appendingPathComponent(RoomArtifact.usdz.fileName)
        defer {
            // Only the folder created a few lines below is removed.
            try? fileManager.removeItem(at: folder)
        }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try room.export(to: fileURL, exportOptions: .mesh)
            let size = try fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard let size, size > 0 else {
                AppLog.scan.error("room.usdz was exported but is empty")
                return nil
            }
            try await store.importArtifact(from: fileURL, kind: .usdz, projectID: projectID, roomID: roomID)
            AppLog.scan.info("Saved room.usdz, \(size, privacy: .public) bytes")
            return size
        } catch {
            AppLog.scan.error("room.usdz could not be saved: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private func markComplete(
        geometry: RoomGeometry,
        projectID: UUID,
        roomID: UUID,
        completedAt: Date
    ) async throws -> RoomRecord {
        var record = try await store.loadRoom(projectID: projectID, roomID: roomID)
        let before = record
        record.scanStatus = .complete
        record.geometrySource = geometry.source
        record.scanCompletedAt = completedAt
        record.updatedAt = completedAt
        // A door state the user already entered is an observation by a person and is kept.
        if record.doorState == .unknown, let observed = Self.agreedDoorState(in: geometry) {
            record.doorState = observed
        }
        try await store.saveRoom(record)
        await OpeningScanRecorder.record(store: store, projectID: projectID, geometry: geometry, previous: before, updated: record, at: completedAt)
        return record
    }

    // MARK: - Pure helpers

    /// The door state RoomPlan observed, only when every door with a known state agrees.
    /// Mixed doors (one open, one closed) cannot be summed up in one value, so nothing is set.
    static func agreedDoorState(in geometry: RoomGeometry) -> OpeningState? {
        let states = geometry.surfaces.compactMap { $0.kind == .door ? $0.doorIsOpen : nil }
        guard let first = states.first, states.allSatisfy({ $0 == first }) else { return nil }
        return first ? .open : .closed
    }

    static func counts(in geometry: RoomGeometry) -> ScanElementCounts {
        var counts = ScanElementCounts(objects: geometry.objects.count)
        for surface in geometry.surfaces {
            switch surface.kind {
            case .wall: counts.walls += 1
            case .door: counts.doors += 1
            case .window: counts.windows += 1
            case .opening: counts.openings += 1
            case .floor: counts.floors += 1
            }
        }
        return counts
    }
}
