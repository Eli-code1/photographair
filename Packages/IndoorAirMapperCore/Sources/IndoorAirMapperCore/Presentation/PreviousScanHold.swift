import Foundation

/// Task b119: the scan of a room that a new capture replaces is kept until the new scan is saved.
///
/// Found in the owner's basement on build 91 (2026-11-22): a 113 second scan was saved, Scan Again
/// removed it two seconds into the next capture, that capture failed five seconds later, and the
/// room was left with no scan. Nothing of a new scan is saved next to files of the previous one, so
/// the scan before goes when the capture has room data, and a capture that saves nothing puts it back.
///
/// Task 91 (audit H1): until then the copy lived in memory. The app ending during the capture lost it, a put back on a
/// full iPad could stop half way after the copy was already dropped, and a room that could not be read looked like a
/// room without a scan, whose scan then went with no copy. Now the scan is set aside on disk by renaming its files into
/// a hidden folder of the room (`ProjectStoring.setAsideScan`), which needs no memory and no extra space, dropped only
/// once the new scan is saved, and put back on cancel, on failure, and at the next launch (`settleAtLaunch`).
///
/// Task 91 (audit C2): since build 96 a vent tapped during the scan is saved at once, in the coordinates of that scan.
/// The owner: "redo vents but make sure the user knows that they've been renewed". The vents tapped during the scan being
/// replaced (`ScanRules.rescanRenewal`) and their pictures are set aside with it, and come back with it.
public struct SetAsideScan: Codable, Equatable, Sendable {
    public var setAsideAt: Date
    public var scanStatus: ScanStatus
    public var geometrySource: GeometrySource?
    public var scanCompletedAt: Date?
    /// The vents tapped during the scan being replaced, taken out of annotations.json.
    public var vents: [HVACAnnotation]
    /// Their pictures.
    public var photos: [PhotoAnnotation]
    /// Review finding 5: the airflow estimate of airflow.json when vents were renewed. Its arrows belong to those vents,
    /// in the old scan's frame, so the room keeps its airflow settings without an estimate until Review in 3D works it
    /// out again, and the estimate comes back with the vents.
    public var airflowEstimate: AirflowEstimate?

    public init(
        setAsideAt: Date, scanStatus: ScanStatus, geometrySource: GeometrySource?, scanCompletedAt: Date?,
        vents: [HVACAnnotation], photos: [PhotoAnnotation], airflowEstimate: AirflowEstimate? = nil
    ) {
        self.setAsideAt = setAsideAt
        self.scanStatus = scanStatus
        self.geometrySource = geometrySource
        self.scanCompletedAt = scanCompletedAt
        self.vents = vents
        self.photos = photos
        self.airflowEstimate = airflowEstimate
    }
}

public enum PreviousScanHold {
    /// Every file a scan writes in its own coordinate frame, the scan marks with them.
    public static let artifacts = SetAsideScanFiles.artifacts

    /// Sets the room's scan aside, with the vents tapped during it. Nil when the room has no scan. Throws when the room
    /// or its annotations can't be read, or the files can't be moved: then the capture must not remove anything.
    /// A scan that is still set aside (a put back that failed earlier) is put back first.
    public static func setAside(store: any ProjectStoring, projectID: UUID, roomID: UUID, at date: Date) async throws -> SetAsideScan? {
        if await store.setAsideScanRecord(projectID: projectID, roomID: roomID) != nil {
            // Review finding 3: decided as at a launch. A scan saved after the setting aside means only its drop failed.
            let room = try await store.loadRoom(projectID: projectID, roomID: roomID)
            if let held = await record(store: store, projectID: projectID, roomID: roomID), atLaunch(room: room, record: held) == .drop {
                try await drop(store: store, projectID: projectID, roomID: roomID)
            } else {
                _ = try await putBack(store: store, projectID: projectID, roomID: roomID, at: date)
            }
        }
        let room = try await store.loadRoom(projectID: projectID, roomID: roomID)
        let geometry = try await store.loadGeometry(projectID: projectID, roomID: roomID)
        guard room.scanStatus != .notScanned || geometry != nil else { return nil }
        let annotations = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
        let renewal = ScanRules.rescanRenewal(of: annotations, scanCompletedAt: room.scanCompletedAt)
        var airflow = renewal.vents.isEmpty ? nil : try await store.loadAirflow(projectID: projectID, roomID: roomID)
        let setAside = SetAsideScan(
            setAsideAt: date, scanStatus: room.scanStatus, geometrySource: room.geometrySource, scanCompletedAt: room.scanCompletedAt,
            vents: renewal.vents, photos: renewal.photos, airflowEstimate: airflow?.estimate
        )
        try await store.setAsideScan(
            photos: renewal.photos.map(\.relativePath), record: JSONCoding.encoder().encode(setAside), projectID: projectID, roomID: roomID
        )
        if !renewal.vents.isEmpty {
            try await store.saveAnnotations(renewal.remaining, projectID: projectID)
        }
        if airflow?.estimate != nil {
            airflow?.estimate = nil
            if let airflow { try await store.saveAirflow(airflow, projectID: projectID) }
        }
        return setAside
    }

    /// The scan set aside for the room, nil when none is.
    public static func record(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> SetAsideScan? {
        guard let data = await store.setAsideScanRecord(projectID: projectID, roomID: roomID) else { return nil }
        return try? JSONCoding.decoder().decode(SetAsideScan.self, from: data)
    }

    /// Puts the set-aside scan back, with its vents. Whatever the capture that saved nothing wrote goes first; what the
    /// user entered on the room in the meantime (its name, its notes) stays. Nil when nothing was set aside. Can be
    /// called again after it stopped half way: every step is done only once.
    @discardableResult
    public static func putBack(store: any ProjectStoring, projectID: UUID, roomID: UUID, at date: Date) async throws -> SetAsideScan? {
        guard let data = await store.setAsideScanRecord(projectID: projectID, roomID: roomID) else { return nil }
        // Review finding 1: the store clears what the failed capture wrote only while the scan is still set aside, so a
        // put back done again keeps the scan it restored.
        try await store.putBackSetAsideScan(projectID: projectID, roomID: roomID)
        guard let held = try? JSONCoding.decoder().decode(SetAsideScan.self, from: data) else {
            // Review finding 13: a record that can't be read still gives the files back. A room model is a scan.
            AppLog.record("scan", "a set-aside record could not be read; its files are back")
            if try await store.loadGeometry(projectID: projectID, roomID: roomID) != nil {
                _ = try await store.updateRoom(projectID: projectID, roomID: roomID) { room in
                    room.scanStatus = .complete
                    room.updatedAt = date
                }
            }
            try await store.dropSetAsideScan(projectID: projectID, roomID: roomID)
            return SetAsideScan(setAsideAt: date, scanStatus: .complete, geometrySource: nil, scanCompletedAt: nil, vents: [], photos: [])
        }
        if let estimate = held.airflowEstimate {
            var airflow = try await store.loadAirflow(projectID: projectID, roomID: roomID)
            if airflow.estimate == nil {
                airflow.estimate = estimate
                try await store.saveAirflow(airflow, projectID: projectID)
            }
        }
        if !held.vents.isEmpty || !held.photos.isEmpty {
            var annotations = try await store.loadAnnotations(projectID: projectID, roomID: roomID)
            let vents = Set(annotations.hvac.map(\.id)), photos = Set(annotations.photos.map(\.id))
            annotations.hvac += held.vents.filter { !vents.contains($0.id) }
            annotations.photos += held.photos.filter { !photos.contains($0.id) }
            try await store.saveAnnotations(annotations, projectID: projectID)
        }
        // The record of the room: until here it says "not scanned", as it did during the capture.
        _ = try await store.updateRoom(projectID: projectID, roomID: roomID) { room in
            room.scanStatus = held.scanStatus
            room.geometrySource = held.geometrySource
            room.scanCompletedAt = held.scanCompletedAt
            room.updatedAt = date
        }
        try await store.dropSetAsideScan(projectID: projectID, roomID: roomID)
        return held
    }

    /// The new scan is saved: the scan before and the vents tapped in it go for good.
    public static func drop(store: any ProjectStoring, projectID: UUID, roomID: UUID) async throws {
        try await store.dropSetAsideScan(projectID: projectID, roomID: roomID)
    }

    public enum LaunchStep: Equatable, Sendable {
        case putBack, drop
    }

    /// At a launch a scan still set aside belongs to a capture that ended with the app. When the room has a scan saved
    /// after the setting aside, the new scan was saved and only the drop was missing.
    public static func atLaunch(room: RoomRecord, record: SetAsideScan) -> LaunchStep {
        guard room.scanStatus == .complete, let saved = room.scanCompletedAt, saved > record.setAsideAt else { return .putBack }
        return .drop
    }

    /// Settles every scan still set aside, at launch, before any scan can start. Returns the rooms it settled. A room
    /// that can't be settled now keeps its set-aside scan for the next try.
    public static func settleAtLaunch(store: any ProjectStoring, at date: Date) async -> [UUID] {
        var settled: [UUID] = []
        guard let projects = try? await store.listProjects() else { return settled }
        for project in projects {
            guard let rooms = try? await store.roomSummaries(projectID: project.project.id) else { continue }
            for summary in rooms {
                let room = summary.room
                guard await store.setAsideScanRecord(projectID: room.projectID, roomID: room.id) != nil else { continue }
                // Review finding 13: a record that can't be read is put back too.
                let held = await record(store: store, projectID: room.projectID, roomID: room.id)
                do {
                    switch held.map({ atLaunch(room: room, record: $0) }) ?? .putBack {
                    case .putBack:
                        try await putBack(store: store, projectID: room.projectID, roomID: room.id, at: date)
                        AppLog.record("scan", "at launch the earlier scan of a room is back room=\(room.id.uuidString.prefix(8)) vents=\(held?.vents.count ?? 0)")
                    case .drop:
                        try await drop(store: store, projectID: room.projectID, roomID: room.id)
                        AppLog.record("scan", "at launch the scan before a saved scan is dropped room=\(room.id.uuidString.prefix(8))")
                    }
                    settled.append(room.id)
                } catch {
                    AppLog.record("scan", "at launch a scan set aside could not be settled: \(String(describing: error).prefix(200))")
                }
            }
        }
        return settled
    }
}
