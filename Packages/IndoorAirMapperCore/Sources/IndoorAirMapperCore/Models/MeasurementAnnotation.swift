import Foundation
import simd

public struct MeasurementAnnotation: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var label: String?
    public var pointA: CodableVector3
    public var pointB: CodableVector3
    public var createdAt: Date
    public var provenance: AnnotationProvenance

    public init(
        id: UUID = UUID(),
        label: String? = nil,
        pointA: CodableVector3,
        pointB: CodableVector3,
        createdAt: Date,
        provenance: AnnotationProvenance
    ) {
        self.id = id
        self.label = label
        self.pointA = pointA
        self.pointB = pointB
        self.createdAt = createdAt
        self.provenance = provenance
    }

    /// Always computed from the points so it can never disagree with them.
    public var distanceMeters: Double {
        Double(SpatialMath.distance(pointA.simd, pointB.simd))
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, pointA, pointB, createdAt, provenance, distanceMeters
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // distanceMeters in the file is ignored on read and recomputed, so a hand-edited value cannot win.
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            label: try container.decodeIfPresent(String.self, forKey: .label),
            pointA: try container.decode(CodableVector3.self, forKey: .pointA),
            pointB: try container.decode(CodableVector3.self, forKey: .pointB),
            createdAt: try container.decode(Date.self, forKey: .createdAt),
            provenance: try container.decode(AnnotationProvenance.self, forKey: .provenance)
        )
    }

    /// distanceMeters is written for readers of the export who do not recompute it.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(label, forKey: .label)
        try container.encode(pointA, forKey: .pointA)
        try container.encode(pointB, forKey: .pointB)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(provenance, forKey: .provenance)
        try container.encode(distanceMeters, forKey: .distanceMeters)
    }
}
