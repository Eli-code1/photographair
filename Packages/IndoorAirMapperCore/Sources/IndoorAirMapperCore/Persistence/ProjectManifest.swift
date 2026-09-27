import Foundation

/// One room's entry in manifest.json.
public struct ManifestRoom: Codable, Equatable, Sendable {
    public var roomID: UUID
    public var name: String
    /// Every file in the room folder, relative to it, sorted. For example "photos/001.heic".
    public var files: [String]
    /// The highest photo number ever handed out in this room, including deleted photos. It lives
    /// here because room.json has no field for it and a photo path must never point at a
    /// different image later, for example in an export made before the deletion.
    public var lastPhotoNumber: Int

    public init(roomID: UUID, name: String, files: [String], lastPhotoNumber: Int) {
        self.roomID = roomID
        self.name = name
        self.files = files
        self.lastPhotoNumber = lastPhotoNumber
    }
}

/// Root of manifest.json. An inventory of the project folder, rewritten after every change, so an
/// export or a person looking at the folder can tell what the project should contain.
/// project.json and room.json stay the source of truth for everything except `lastPhotoNumber`.
public struct ProjectManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var projectID: UUID
    public var appVersion: String
    public var updatedAt: Date
    /// In the project's room display order.
    public var rooms: [ManifestRoom]

    public init(schemaVersion: Int = SchemaVersion.current, projectID: UUID, appVersion: String, updatedAt: Date, rooms: [ManifestRoom]) {
        self.schemaVersion = schemaVersion
        self.projectID = projectID
        self.appVersion = appVersion
        self.updatedAt = updatedAt
        self.rooms = rooms
    }
}
