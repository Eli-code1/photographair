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
    /// Task 30: names and hinge flips of doors and windows. Nil in rooms saved before, and when none is set.
    public var openings: [OpeningAnnotation]?
    /// Task 133: true once the positions placed by hand (Review in 3D, a typed position: `HandPlacedFrame`) are known
    /// to be in the scan's frame, as the camera's are. Written only in a room whose scan measured an offset
    /// (`scanFrameOffset`); nil everywhere else, where the two frames are one, so those files are as before.
    public var handPlacedInTheScansFrame: Bool? = nil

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
        rejectedHVACCandidates: [RejectedHVACCandidate] = [],
        openings: [OpeningAnnotation]? = nil
    ) {
        self.openings = openings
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

extension RoomAnnotations {
    /// Bug hunt 9: the vent saved from `candidateID` (`AnnotationProvenance.detectedBy`), nil when none was. A vent
    /// saved before the candidate was recorded with it is not found.
    public func ventSaved(fromCandidate candidateID: UUID) -> HVACAnnotation? {
        hvac.first { $0.provenance.detectedBy?.candidateID == candidateID }
    }
}
