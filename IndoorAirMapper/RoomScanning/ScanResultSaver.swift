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

    /// Task 91: the room model a result would be saved as, without saving it.
    static func geometry(of result: RoomCaptureResult, capturedAt: Date) -> RoomGeometry {
        switch result {
        case .roomPlan(let room, _): return RoomGeometryConverter.convert(room, capturedAt: capturedAt)
        case .fixture(let geometry): return geometry
        }
    }

    /// Runs off the main actor: encoding a scan and exporting USDZ can take seconds (spec §88).
    @concurrent
    func save(
        _ result: RoomCaptureResult,
        projectID: UUID,
        roomID: UUID,
        capturedAt: Date,
        location: RoomLocation?
    ) async throws -> ScanSaveSummary {
        switch result {
        case .roomPlan(let room, let rawData):
            return try await save(room: room, rawData: rawData, projectID: projectID, roomID: roomID, capturedAt: capturedAt, location: location)
        case .fixture(let geometry):
            try await store.saveGeometry(geometry, projectID: projectID, roomID: roomID)
            await AirflowEstimateExpiry.clear(store: store, projectID: projectID, roomID: roomID)
            let record = try await markComplete(geometry: geometry, projectID: projectID, roomID: roomID, completedAt: capturedAt, location: location)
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
        capturedAt: Date,
        location: RoomLocation?
    ) async throws -> ScanSaveSummary {
        // Order: the processed room and the app's own geometry come first because the rest of the
        // app needs them. The raw scan and the USDZ model are the two steps that may fail without
        // failing the scan, so they come after the room is already safely recorded.
        let capturedRoomBytes = try await saveCapturedRoom(room, projectID: projectID, roomID: roomID)

        let geometry = RoomGeometryConverter.convert(room, capturedAt: capturedAt)
        try await store.saveGeometry(geometry, projectID: projectID, roomID: roomID)
        // Audit PLACE-6: an estimate of the air movement made with the walls of an earlier scan goes.
        await AirflowEstimateExpiry.clear(store: store, projectID: projectID, roomID: roomID)
        let record = try await markComplete(geometry: geometry, projectID: projectID, roomID: roomID, completedAt: capturedAt, location: location)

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

    /// Call when a new capture has really started. A new scan has a new coordinate frame, so
    /// the files of the previous scan of this room are removed and the room record says
    /// "not scanned" until the new scan is saved. If the new scan fails or is cancelled later,
    /// the room is never a mix of two scans: the scan flow puts the copy of the earlier scan back
    /// (task b119, `PreviousScanHold`), or the room is left without a scan when there was none.
    ///
    /// This happens at the start and not when the scan is saved, because the HVAC pipeline
    /// writes hvac-candidates.json DURING the capture. Deleting at the end would delete the
    /// candidates of the new scan.
    @concurrent
    func beginNewScan(projectID: UUID, roomID: UUID, at date: Date) async throws {
        let update = try await ScanRules.removePreviousScan(store: store, projectID: projectID, roomID: roomID, at: date)
        if update.changed {
            AppLog.scan.info("Previous scan of the room removed, the room is marked as not scanned")
        }
    }

    /// RoomPlan's own types are written with a plain JSONEncoder, exactly as Apple's format defines
    /// them, so RoomPlan can decode the files again later with a plain JSONDecoder. A room with a number that isn't
    /// finite is the one exception: read it with `capturedRoomDecoder()` (audit SCAN-9).
    private func saveCapturedRoom(_ room: CapturedRoom, projectID: UUID, roomID: UUID) async throws -> Int {
        let data: Data
        do {
            data = try Self.capturedRoomData(room)
        } catch {
            AppLog.scan.error("CapturedRoom could not be encoded: \(String(describing: error), privacy: .public)")
            throw ScanError.roomProcessingFailed(reason: "the scanned room could not be written")
        }
        try await store.saveArtifact(data, kind: .capturedRoom, projectID: projectID, roomID: roomID)
        AppLog.scan.info("Saved captured-room.json, \(data.count, privacy: .public) bytes")
        return data.count
    }

    /// Audit SCAN-9: one number that isn't finite in RoomPlan's result made the plain encoder throw, and the whole scan
    /// failed before the converter could leave that element out. Such a room is written with the numbers as text
    /// ("NaN", "Infinity", "-Infinity"), which a JSONDecoder reads back with the same strategy; every other room as before.
    static func capturedRoomData(_ room: CapturedRoom) throws -> Data {
        do {
            return try JSONEncoder().encode(room)
        } catch {
            let encoder = JSONEncoder()
            encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
            AppLog.record("scan", "captured-room.json has a number that isn't finite; written with it as text")
            return try encoder.encode(room)
        }
    }

    /// Reads every captured-room.json this app writes: a plain JSONDecoder that also takes "NaN", "Infinity" and
    /// "-Infinity" as numbers, as `capturedRoomData` writes them for a room the plain encoder refuses.
    static func capturedRoomDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        return decoder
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
        completedAt: Date,
        location: RoomLocation?
    ) async throws -> RoomRecord {
        let update = try await ScanRules.completeScan(store: store, projectID: projectID, roomID: roomID, geometry: geometry, location: location, at: completedAt)
        if let location {
            AppLog.record("location", "saved with the room, approximate=\(location.isApproximate)")
            // Task 90: the street and town for the room screen, from Apple Maps, without waiting for it.
            let store = store
            Task { @MainActor in
                _ = await RoomPlaceNamer.shared.nameIfNeeded(store: store, projectID: projectID, roomID: roomID, location: update.after.location)
            }
        }
        await OpeningScanRecorder.record(store: store, projectID: projectID, geometry: geometry, previous: update.before, updated: update.after, at: completedAt)
        return update.after
    }

    // MARK: - Pure helpers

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
