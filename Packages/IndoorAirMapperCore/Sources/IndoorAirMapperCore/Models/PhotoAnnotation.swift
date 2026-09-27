import Foundation

public enum PhotoCategory: String, Codable, Sendable, CaseIterable {
    case roomOverview, sampler, hvac, doorway, window, other
}

public struct PhotoAnnotation: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var roomID: UUID
    /// Relative to the room folder, for example "photos/001.heic".
    public var relativePath: String
    public var category: PhotoCategory
    public var note: String?
    public var capturedAt: Date
    public var cameraTransform: SpatialTransform?

    public init(
        id: UUID = UUID(),
        roomID: UUID,
        relativePath: String,
        category: PhotoCategory,
        note: String? = nil,
        capturedAt: Date,
        cameraTransform: SpatialTransform? = nil
    ) {
        self.id = id
        self.roomID = roomID
        self.relativePath = relativePath
        self.category = category
        self.note = note
        self.capturedAt = capturedAt
        self.cameraTransform = cameraTransform
    }
}
