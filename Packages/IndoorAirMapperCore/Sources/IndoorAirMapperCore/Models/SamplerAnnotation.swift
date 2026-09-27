import Foundation

/// An air sampler placed in the room. The full pose is stored, not only its position (spec §23).
public struct SamplerAnnotation: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var samplerID: String
    public var samplerType: String?
    public var transform: SpatialTransform
    public var surfaceNormal: CodableVector3?
    public var intakeHeightMeters: Double?
    public var cartridgeID: String?
    public var notes: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var provenance: AnnotationProvenance

    public init(
        id: UUID = UUID(),
        samplerID: String,
        samplerType: String? = nil,
        transform: SpatialTransform,
        surfaceNormal: CodableVector3? = nil,
        intakeHeightMeters: Double? = nil,
        cartridgeID: String? = nil,
        notes: String? = nil,
        createdAt: Date,
        updatedAt: Date,
        provenance: AnnotationProvenance
    ) {
        self.id = id
        self.samplerID = samplerID
        self.samplerType = samplerType
        self.transform = transform
        self.surfaceNormal = surfaceNormal
        self.intakeHeightMeters = intakeHeightMeters
        self.cartridgeID = cartridgeID
        self.notes = notes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.provenance = provenance
    }
}
