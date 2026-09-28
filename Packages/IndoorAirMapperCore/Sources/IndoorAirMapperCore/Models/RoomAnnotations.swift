import Foundation

/// Root of annotations.json
public struct RoomAnnotations: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var coordinateUnits: String
    public var roomID: UUID
    public var samplers: [SamplerAnnotation]
    public var hvac: [HVACAnnotation]
    public var photos: [PhotoAnnotation]
    public var measurements: [MeasurementAnnotation]
    public var referencePoints: [ReferencePointAnnotation]
    public var rejectedHVACCandidates: [RejectedHVACCandidate]

    /// `RoomAnnotations(roomID:)` gives empty annotations at the current schema version.
    public init(
        schemaVersion: Int = SchemaVersion.current,
        coordinateUnits: String = CoordinateUnits.meters,
        roomID: UUID,
        samplers: [SamplerAnnotation] = [],
        hvac: [HVACAnnotation] = [],
        photos: [PhotoAnnotation] = [],
        measurements: [MeasurementAnnotation] = [],
        referencePoints: [ReferencePointAnnotation] = [],
        rejectedHVACCandidates: [RejectedHVACCandidate] = []
    ) {
        self.schemaVersion = schemaVersion
        self.coordinateUnits = coordinateUnits
        self.roomID = roomID
        self.samplers = samplers
        self.hvac = hvac
        self.photos = photos
        self.measurements = measurements
        self.referencePoints = referencePoints
        self.rejectedHVACCandidates = rejectedHVACCandidates
    }
}

public extension RoomAnnotations {
    /// The reference picture of a vent, nil when it has none or the photo is gone.
    func referencePhoto(for hvac: HVACAnnotation) -> PhotoAnnotation? {
        guard let id = hvac.referencePhotoID else { return nil }
        return photos.first { $0.id == id }
    }
}
