import Foundation

/// Task 62: the picture of every answered candidate is kept, so each answer is a labeled real crop
/// for the owner's dataset. When a candidate is confirmed, rejected (in the list, from the sheet,
/// or with the X during the scan), or used for a vent added by hand, its stored picture (the JPEG
/// the look judged, tasks 41 and 52) is copied before the candidate's own picture goes away:
///
///     rooms/<room-id>/answered-pictures/<answerID>.jpg, <answerID>.json
///
/// The sidecar holds the answer (`HVACAnsweredPictureSidecar`). Like the scan pictures of task 59,
/// these are the owner's raw pictures of the rooms: the export leaves them out. They are pulled
/// from the iPad with the room's files. Deleting the room deletes them. Rooms without the folder
/// read as before.
public enum HVACAnsweredPictures {
    public static let folderName = "answered-pictures"
    static let imageExtension = "jpg"
    static let sidecarExtension = "json"

    public enum KeepResult: String, Equatable, Sendable {
        case kept
        /// The candidate had no stored picture (older data, or none was saved yet).
        case noPicture
        /// A vent added by hand where the app saw nothing.
        case noCandidate
        /// Taking back a rejection is not an answer about a picture.
        case notKeptForThisOutcome
        /// The store keeps no files (the in-memory store of UI tests).
        case noFolder
        /// The picture or its sidecar could not be written.
        case failed
    }

    /// The answers that keep a picture: confirmed, rejected and added by hand, when they name a candidate.
    public static func keepsPicture(for entry: HVACAnswerEntry) -> Bool {
        entry.candidateID != nil && entry.outcome != .rejectionTakenBack
    }

    public static func folder(inRoomDirectory roomDirectory: URL) -> URL {
        roomDirectory.appendingPathComponent(folderName, isDirectory: true)
    }

    /// Copies the picture and writes its sidecar: the picture first, so a picture without its
    /// sidecar is what a stopped save left behind, and it is not counted.
    public static func keep(_ entry: HVACAnswerEntry, jpeg: Data?, roomDirectory: URL?, orientation: HVACThumbnailOrientation? = nil) -> KeepResult {
        guard entry.outcome != .rejectionTakenBack else { return .notKeptForThisOutcome }
        guard entry.candidateID != nil else { return .noCandidate }
        guard let jpeg, !jpeg.isEmpty else { return .noPicture }
        guard let roomDirectory else { return .noFolder }
        let folder = folder(inRoomDirectory: roomDirectory)
        let name = entry.id.uuidString
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try jpeg.write(to: folder.appendingPathComponent(name + "." + imageExtension), options: [.atomic])
            let sidecar = try JSONCoding.encoder().encode(HVACAnsweredPictureSidecar(entry: entry, orientation: orientation))
            try sidecar.write(to: folder.appendingPathComponent(name + "." + sidecarExtension), options: [.atomic])
            return .kept
        } catch {
            AppLog.hvac.error("An answered picture could not be kept: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }

    /// Retrieves the saved crop for a room rejection after the original candidate thumbnail is removed.
    public static func rejectedPictures(matching rejections: [RejectedHVACCandidate], inRoomDirectory roomDirectory: URL) -> [UUID: (data: Data, orientation: HVACThumbnailOrientation)] {
        guard !rejections.isEmpty else { return [:] }
        let folder = folder(inRoomDirectory: roomDirectory)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var pictures: [UUID: (data: Data, orientation: HVACThumbnailOrientation)] = [:]
        for file in files where file.pathExtension == sidecarExtension {
            guard let sidecar = try? FileStore().read(HVACAnsweredPictureSidecar.self, from: file),
                  sidecar.outcome == .rejected, let candidateID = sidecar.candidateID,
                  let rejection = rejections.first(where: { $0.candidate?.id == candidateID && $0.rejectedAt == sidecar.date }),
                  let jpeg = try? Data(contentsOf: file.deletingPathExtension().appendingPathExtension(imageExtension)),
                  !jpeg.isEmpty else { continue }
            pictures[rejection.id] = (jpeg, sidecar.orientation ?? .up)
        }
        return pictures
    }

    /// Fix round 1: a pair is kept only while its answer exists. When an answer is taken out of
    /// hvac-answers.json (task 58's Bring Back), its picture and sidecar go too. False when there
    /// was nothing to remove.
    @discardableResult
    public static func remove(answerID: UUID, roomDirectory: URL?) -> Bool {
        guard let roomDirectory else { return false }
        let folder = folder(inRoomDirectory: roomDirectory)
        var removed = false
        for fileExtension in [imageExtension, sidecarExtension] {
            let url = folder.appendingPathComponent(answerID.uuidString + "." + fileExtension)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            do {
                try FileManager.default.removeItem(at: url)
                removed = true
            } catch {
                AppLog.hvac.error("An answered picture could not be removed: \(String(describing: error), privacy: .public)")
            }
        }
        return removed
    }

    /// Pictures with their sidecar. Nil when the folder does not exist.
    public static func keptCount(inRoomDirectory roomDirectory: URL) -> Int? {
        let folder = folder(inRoomDirectory: roomDirectory)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { return nil }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let stems = Set(names.filter { $0.hasSuffix("." + sidecarExtension) }.map { String($0.dropLast(sidecarExtension.count + 1)) })
        return names.filter { $0.hasSuffix("." + imageExtension) && stems.contains(String($0.dropLast(imageExtension.count + 1))) }.count
    }

    /// The room screen's line, when the folder exists.
    public static func keptLine(count: Int) -> String {
        "\(count) answered vent \(count == 1 ? "picture" : "pictures") kept."
    }

    /// The flight recorder's line when the pair of a taken back answer is removed.
    public static func removedLine(entry: HVACAnswerEntry) -> String {
        "answered picture removed answer=\(entry.id.uuidString) candidate=\(entry.candidateID?.uuidString ?? "none") outcome=\(entry.outcome.rawValue)"
    }

    /// The flight recorder's line: ids and the outcome only, never the picture.
    public static func recordLine(_ result: KeepResult, entry: HVACAnswerEntry) -> String {
        let what = result == .kept ? "kept" : "none to keep (\(result.rawValue))"
        return "answered picture \(what) answer=\(entry.id.uuidString) candidate=\(entry.candidateID?.uuidString ?? "none") outcome=\(entry.outcome.rawValue)"
    }
}

/// The sidecar of one answered picture: the answer as it was given.
public struct HVACAnsweredPictureSidecar: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion = HVACAnsweredPictureSidecar.currentSchemaVersion
    public var answerID: UUID
    public var candidateID: UUID?
    public var outcome: HVACAnswerOutcome
    /// The type the user gave, for confirmed and added by hand. Left out for a rejection.
    public var assignedType: HVACType?
    /// The facts the answer carries: size, surface, grille, look, the detector's confidence and
    /// shape, source, and the rest of `HVACAnswerFacts`.
    public var facts: HVACAnswerFacts
    public var roomID: UUID
    public var date: Date
    public var orientation: HVACThumbnailOrientation?

    public init(entry: HVACAnswerEntry, orientation: HVACThumbnailOrientation? = nil) {
        answerID = entry.id
        candidateID = entry.candidateID
        outcome = entry.outcome
        assignedType = entry.assignedType
        facts = entry.facts
        roomID = entry.roomID
        date = entry.date
        self.orientation = orientation
    }
}
