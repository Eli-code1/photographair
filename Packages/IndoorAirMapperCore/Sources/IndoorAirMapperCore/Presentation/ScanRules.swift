import Foundation

/// Rules of the scan flow that need no camera (spec §84: views contain no domain logic).
public enum ScanRules {
    /// "Finish Room" stays disabled this long. Every scan whose room model did not line up with
    /// the camera view on the test device was a capture of about 8 seconds.
    public static let minimumCaptureSeconds: TimeInterval = 12

    static let rescanSuffix = " (rescan)"

    /// A new scan gives the room a new coordinate frame. Everything the user placed in the old
    /// frame would no longer line up, so a room with annotations is never scanned again in place.
    /// Rejected HVAC candidates do not count: they are notes to the detector, not placed by the user.
    public static func canRescanInPlace(annotations: RoomAnnotations) -> Bool {
        annotations.samplers.isEmpty
            && annotations.hvac.isEmpty
            && annotations.measurements.isEmpty
            && annotations.referencePoints.isEmpty
            && annotations.photos.isEmpty
    }

    /// Name of the room that is created instead of scanning an annotated room again:
    /// "Room 214 (rescan)", then "Room 214 (rescan 2)", and so on. A name that already ends in a
    /// rescan suffix continues its own series instead of getting a second suffix, and a name
    /// that another room of the project already has is skipped.
    public static func rescanRoomName(for name: String, existingNames: [String] = []) -> String {
        let base = baseName(of: name.trimmingCharacters(in: .whitespacesAndNewlines))
        let taken = Set(existingNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var number = max(rescanNumber(of: name) ?? 0, 0) + 1
        while true {
            let candidate = number == 1 ? base + rescanSuffix : "\(base) (rescan \(number))"
            if !taken.contains(candidate.lowercased()) {
                return candidate
            }
            number += 1
        }
    }

    /// 1 for "X (rescan)", 2 for "X (rescan 2)", nil for a name without a rescan suffix.
    private static func rescanNumber(of name: String) -> Int? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix(")"), let open = trimmed.range(of: " (rescan", options: .backwards) else { return nil }
        let inside = trimmed[open.upperBound...].dropLast().trimmingCharacters(in: .whitespaces)
        if inside.isEmpty {
            return 1
        }
        guard let number = Int(inside), number >= 2 else { return nil }
        return number
    }

    private static func baseName(of name: String) -> String {
        guard rescanNumber(of: name) != nil, let open = name.range(of: " (rescan", options: .backwards) else { return name }
        return String(name[..<open.lowerBound])
    }

    // MARK: - A new scan of a room

    /// The room record at the moment a new capture has really started. From then on the files of
    /// the previous scan are gone, so the record must say "not scanned" until the new scan is
    /// saved. What the user entered stays. Nil when the record already says so.
    public static func roomRecordForNewScan(_ room: RoomRecord, at date: Date) -> RoomRecord? {
        guard room.scanStatus != .notScanned || room.geometrySource != nil || room.scanCompletedAt != nil else {
            return nil
        }
        var reset = room
        reset.scanStatus = .notScanned
        reset.geometrySource = nil
        reset.scanCompletedAt = nil
        reset.updatedAt = date
        return reset
    }

    // MARK: - Placing after a scan

    public static let alignmentSuspectMessage = "The room model may not line up with the camera view. Annotations placed "
        + "now could be in the wrong place. Scan the room again, moving slowly for at least 15 seconds."

    public static let alignmentUncheckedMessage = "The app could not check whether the room model lines up with the "
        + "camera view, because too few walls were seen. Scan again and point the iPad at the walls, "
        + "or continue and check positions in Review in 3D."

    public static let alignmentMissingMessage = "This room has no result of the check that its model lines up with "
        + "the camera view, so placing is locked. Scan the room again."

    public static let choiceNotSavedMessage = "The choice could not be saved, so placing stays locked. "
        + "Free up storage space and try again."

    /// Why nothing may be placed in a scanned room, nil when placing is allowed.
    /// Placing needs verdict aligned, or insufficientData that the user acknowledged, or suspect
    /// that the user overrode. A room without the document never allows placing.
    public static func placementBlockMessage(for document: ScanAlignmentDocument?) -> String? {
        guard let document else { return alignmentMissingMessage }
        guard !document.allowsPlacement else { return nil }
        switch document.result.verdict {
        case .suspect:
            return alignmentSuspectMessage
        case .insufficientData, .aligned:
            return alignmentUncheckedMessage
        }
    }

    /// The same after the user chose "Continue Anyway" or "Continue". The choice only counts
    /// once it is in the file: a choice that could not be saved would be gone after a restart,
    /// and an export would not show it.
    public static func placementBlockMessage(afterChoosing document: ScanAlignmentDocument, wasSaved: Bool) -> String? {
        if let message = placementBlockMessage(for: document) {
            return message
        }
        return wasSaved ? nil : choiceNotSavedMessage
    }

    public static let modelFileMissingNote = "The 3D model file for this room is missing. Export needs it. "
        + "Scan the room again as a new room to create it."

    /// True for a room that was scanned with RoomPlan but has no room.usdz, for example because
    /// the app was closed while the file was being written.
    public static func isModelFileMissing(geometrySource: GeometrySource?, hasModelFile: Bool, storeKeepsFiles: Bool) -> Bool {
        storeKeepsFiles && geometrySource == .roomPlan && !hasModelFile
    }

    /// Whole seconds left until "Finish Room" is enabled, rounded up. A time that is not a real
    /// duration counts as no time elapsed.
    public static func secondsUntilFinishIsAllowed(elapsedSeconds: TimeInterval) -> Int {
        let elapsed = elapsedSeconds.isFinite ? max(elapsedSeconds, 0) : 0
        return Int(max(minimumCaptureSeconds - elapsed, 0).rounded(.up))
    }

    public static func isFinishAllowed(elapsedSeconds: TimeInterval) -> Bool {
        secondsUntilFinishIsAllowed(elapsedSeconds: elapsedSeconds) == 0
    }

    /// "Keep scanning: 8 s" while finishing is not allowed yet, nil afterwards.
    public static func finishHint(elapsedSeconds: TimeInterval) -> String? {
        let remaining = secondsUntilFinishIsAllowed(elapsedSeconds: elapsedSeconds)
        return remaining > 0 ? "Keep scanning: \(remaining) s" : nil
    }
}
