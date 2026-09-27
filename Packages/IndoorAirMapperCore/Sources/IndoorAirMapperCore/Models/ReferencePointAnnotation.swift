import Foundation

/// A named landmark (door hinge, room corner) that helps someone line the saved model up with the real room later.
public struct ReferencePointAnnotation: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var label: String
    public var transform: SpatialTransform
    public var notes: String?
    public var createdAt: Date
    public var provenance: AnnotationProvenance

    public init(
        id: UUID = UUID(),
        label: String,
        transform: SpatialTransform,
        notes: String? = nil,
        createdAt: Date,
        provenance: AnnotationProvenance
    ) {
        self.id = id
        self.label = label
        self.transform = transform
        self.notes = notes
        self.createdAt = createdAt
        self.provenance = provenance
    }
}
