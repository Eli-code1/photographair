import Foundation

/// Task 88: what the check against the lab (`-syncTestAgainstLab`, a DEBUG launch in the simulator)
/// sends, so it proves pictures and many rooms: the demo project, and a project of two small rooms,
/// the first with a photo and a scan picture with its sidecar, the second with its own files only.
/// It goes into a store of its own (a temporary folder), never the person's.
public enum SyncCheckSeed {
    public static let projectName = "Sync check"
    public static let roomNames = ["Check room with pictures", "Check room, small"]

    /// `jpeg` is the picture used for the photo and the scan picture (the app draws a small one).
    /// Safe to call twice: a store that has the check project already is left alone.
    public static func seed(into store: any ProjectStoring, jpeg: Data, now: Date = Date()) async throws {
        let existing = try await store.listProjects()
        if !existing.contains(where: { $0.project.name == DemoClassroom.projectName }) {
            try await DemoClassroom.install(into: store)
        }
        guard !existing.contains(where: { $0.project.name == projectName }) else { return }
        let project = try await store.createProject(ProjectDraft(name: projectName, site: "Simulator", investigator: "Sync check", date: now, notes: "made by the check against the lab"))
        var withPictures = try await store.createRoom(projectID: project.id, name: roomNames[0])
        withPictures.scanStatus = .complete
        withPictures.scanCompletedAt = now
        try await store.saveRoom(withPictures)
        let photoPath = try await store.savePhoto(jpeg, fileExtension: "jpg", projectID: project.id, roomID: withPictures.id)
        var annotations = try await store.loadAnnotations(projectID: project.id, roomID: withPictures.id)
        annotations.photos.append(PhotoAnnotation(roomID: withPictures.id, relativePath: photoPath, category: .roomOverview, capturedAt: now))
        try await store.saveAnnotations(annotations, projectID: project.id)
        if let directory = await store.roomDirectoryURL(projectID: project.id, roomID: withPictures.id) {
            let sidecar = DatasetFrameSidecar(secondsSinceScanStart: 1, savedAt: now, scanStartedAt: now, cameraTransform: nil, intrinsics: nil, imageWidth: 64, imageHeight: 48)
            try DatasetFrames.write(jpeg: jpeg, sidecar: sidecar, number: 1, roomDirectory: directory)
            // 2026-10-27: a picture goes only once a person let it go; the check's own made-up
            // pictures count as looked at, so the check still proves pictures reach the lab.
            let marks = Dictionary(PictureReview.pictures(inRoomDirectory: directory).map { ($0.sha256, PictureDecision.send) }, uniquingKeysWith: { first, _ in first })
            try PictureReview.recordAsTapped(marks, directory: directory)
        }
        _ = try await store.createRoom(projectID: project.id, name: roomNames[1])
    }
}
