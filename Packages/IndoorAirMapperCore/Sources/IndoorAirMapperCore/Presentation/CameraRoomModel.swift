import Foundation

/// Task 133: the room model every camera screen uses. The session's live world is held on the scan's own frame, and
/// every position taken with the camera (samplers, vents, the CO2 sensor's Place Here, the vent search's candidates)
/// lies in it. When the end of the scan measured that RoomPlan's model lies off that frame (`ScanFrameOffset` in
/// `scan-alignment.json`, up to 30 cm and 5 degrees), what is drawn or decided from the model in the camera (the green
/// and its patches, the guide's walls, door gaps and furniture, the live tops, the vent plates, an offered outline,
/// Line Up by Corners, the vent search's room rules) has to use the model moved into the scan's frame, or it lands off
/// the real room by the offset. The position check already does (`ScanAlignmentGate.verifyFrame`), through this same
/// rule, so the offset is applied once and in one place.
///
/// Nothing stored changes: room-geometry.json and the export keep the model as RoomPlan made it.
public enum CameraRoomModel {
    /// The saved model in the scan's frame: moved by the room's `scanFrameOffset` when it has one, else the saved
    /// model itself, to the bit (a room scanned before task 118, or whose offset came out weak, within 2 cm or not
    /// measured).
    public static func inTheScanFrame(_ saved: RoomGeometry?, alignment: ScanAlignmentDocument?) -> RoomGeometry? {
        saved?.inTheFrameOfTheScan(alignment?.scanFrameOffset)
    }

    /// The room's `scan-alignment.json`, read as the position check reads it: nil when it is missing, can't be read, or
    /// belongs to another room. Then nothing is moved, as the position check moves nothing.
    public static func alignment(from data: Data?, roomID: UUID) -> ScanAlignmentDocument? {
        guard let data, let document = try? JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data),
              document.roomID == roomID else { return nil }
        return document
    }
}

public extension ProjectStoring {
    /// The room's `scan-alignment.json`. The one reader of the file: the position check, the camera screens, Review in
    /// 3D, the editor, the level points, the export and the lab sync's rows all read it here (the sync from the bytes
    /// it sends, `CameraRoomModel.alignment(from:roomID:)`).
    func readScanAlignment(projectID: UUID, roomID: UUID) async -> ScanAlignmentReading {
        if let data = await loadArtifact(.scanAlignment, projectID: projectID, roomID: roomID) {
            guard let document = try? JSONCoding.decoder().decode(ScanAlignmentDocument.self, from: data) else { return .unreadable }
            // Another room's file is no file of this room, as the position check has always taken it.
            return document.roomID == roomID ? .read(document) : .missing
        }
        // The bytes didn't come although the file is there: it can't be read now.
        return await artifactURL(.scanAlignment, projectID: projectID, roomID: roomID) == nil ? .missing : .unreadable
    }

    /// The document, nil when the file is missing or can't be read.
    func loadScanAlignment(projectID: UUID, roomID: UUID) async -> ScanAlignmentDocument? {
        await readScanAlignment(projectID: projectID, roomID: roomID).document
    }

    /// Task 133, review 1: annotations.json as every reader that puts it with the moved model takes it, in the scan's
    /// frame (`HandPlacedFrame`, in memory; the editor saves it so at the room's first opening). The same as
    /// `loadAnnotations` in a room without an offset, and when scan-alignment.json can't be read, where the model isn't
    /// moved either.
    func loadAnnotationsInTheScanFrame(projectID: UUID, roomID: UUID) async throws -> RoomAnnotations {
        let annotations = try await loadAnnotations(projectID: projectID, roomID: roomID)
        return HandPlacedFrame.inTheScansFrame(annotations, offset: await loadScanAlignment(projectID: projectID, roomID: roomID)?.scanFrameOffset)
    }

    /// Task 133: the room model for a camera screen, read once when the screen opens (`CameraRoomModel`). Throws as
    /// `loadGeometry` does; nil for a room without a model.
    func loadGeometryInTheScanFrame(projectID: UUID, roomID: UUID) async throws -> RoomGeometry? {
        try await readCameraRoomModel(projectID: projectID, roomID: roomID).geometry
    }

    /// The same, saying whether the room's scan-alignment.json was there to be read. A cache built from a model read
    /// before the end of a scan wrote that file asks again (`CameraRoomModel.readsAgain`).
    func readCameraRoomModel(projectID: UUID, roomID: UUID) async throws -> CameraRoomModelReading {
        guard let saved = try await loadGeometry(projectID: projectID, roomID: roomID) else {
            return CameraRoomModelReading(geometry: nil, alignment: .missing)
        }
        let alignment = await readScanAlignment(projectID: projectID, roomID: roomID)
        return CameraRoomModelReading(geometry: CameraRoomModel.inTheScanFrame(saved, alignment: alignment.document), alignment: alignment)
    }
}

/// How the room's scan-alignment.json was read. A file that is there but can't be read is told from a missing one, so
/// nothing is moved on a failed read and nothing placed on the model is saved unmarked (`AnnotationEditor`).
public enum ScanAlignmentReading: Equatable, Sendable {
    case missing
    case read(ScanAlignmentDocument)
    case unreadable

    public var document: ScanAlignmentDocument? {
        if case .read(let document) = self { return document }
        return nil
    }
}

/// What `readCameraRoomModel` read: the model in the scan's frame, and how the room's scan-alignment.json was read.
/// Without the file the model is the saved one; the end of a scan writes the file a moment after the model. Review in
/// 3D keeps this one reading (review 2, Minor 3): when the file couldn't be read, it places nothing on the model.
public struct CameraRoomModelReading: Sendable {
    public var geometry: RoomGeometry?
    public var alignment: ScanAlignmentReading

    public var alignmentWasRead: Bool { alignment.document != nil }

    public init(geometry: RoomGeometry?, alignment: ScanAlignmentReading) {
        self.geometry = geometry
        self.alignment = alignment
    }
}

/// Task 133, review 2: why something placed on the room model isn't saved: the room's scan-alignment.json is there but
/// can't be read, so the frame of what is placed isn't known. Its text is the camera screen's for the same room
/// (`AppMessage.scanResultMissing`, must act): "Scan the room again: ...".
public enum HandPlacedFrameError: Error, Equatable, LocalizedError {
    case alignmentUnreadable

    public var message: AppMessage { .scanResultMissing }
    public var text: String { ScanRules.alignmentMissingMessage }
    public var errorDescription: String? { text }
}

public extension CameraRoomModel {
    /// Task 133 (the coordinator's follow-up): whether something kept from the model (the vent search's room rules) is
    /// read again. It is when there is none yet, and when it was built before the room's scan-alignment.json could be
    /// read: the end of a scan saves the model first and the file after, so rules read between the two would keep the
    /// saved model's numbers for the rest of the session.
    static func readsAgain(hasKept: Bool, keptWithTheAlignment: Bool) -> Bool {
        !hasKept || !keptWithTheAlignment
    }
}
