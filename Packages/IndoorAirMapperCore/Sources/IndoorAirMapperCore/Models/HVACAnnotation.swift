import Foundation

/// `returnAir` because `return` is a Swift keyword. The raw value is what appears in JSON and CSV.
public enum HVACType: String, Codable, Sendable, CaseIterable {
    case supply, returnAir, exhaust, unknown
}

public enum DetectionMethod: String, Codable, Sendable, CaseIterable {
    case visionAutomatic, manual
}

public enum DischargePattern: String, Codable, Sendable, CaseIterable {
    case downward, fourWay, linear, custom, unknown
}

/// Where a vent's width and height came from. Nil when there is no size and in files written
/// before this was recorded (the forms then infer it, see `VentSizeForm`).
public enum VentSizeSource: String, Codable, Sendable, CaseIterable {
    case measuredByApp, userEntered
}

public struct HVACAnnotation: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var type: HVACType
    public var transform: SpatialTransform
    public var widthMeters: Double?
    public var heightMeters: Double?
    /// Plane normal pointing into the room. This is NOT the airflow direction (spec §40).
    public var surfaceNormal: CodableVector3?
    /// User-chosen discharge direction (spec §41).
    public var direction: CodableVector3?
    public var dischargePattern: DischargePattern
    public var detectionMethod: DetectionMethod
    /// Heuristic 0...100, nil for manual. Shown to people only as low, medium, or high (spec §31).
    public var detectionScore: Double?
    public var userConfirmed: Bool
    public var notes: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var provenance: AnnotationProvenance
    // Reserved for future instruments. Always nil in this version (spec §68).
    // Nil optionals are omitted from JSON, so no invented airflow numbers ever appear in a file (spec §67).
    public var measuredVelocityMetersPerSecond: Double?
    public var measuredFlowCFM: Double?
    public var temperatureCelsius: Double?
    public var pressurePascals: Double?
    /// The picture the detector took of a confirmed candidate, kept as one of the room's photos
    /// (category hvac). Nil for manual vents and for everything saved before Task 18.
    public var referencePhotoID: UUID?
    /// The type suggestion shown when an automatic candidate was confirmed, nil for vents confirmed
    /// without one and for every file written before suggestions existed (optional, so old files
    /// still decode).
    public var typeSuggestion: VentTypeSuggestionRecord?
    /// Whether the size was measured by the app or set by a person. Optional, so old files still decode.
    public var sizeSource: VentSizeSource?
    /// True for a supply that blows to two opposite sides ("To two sides"): `direction` holds the
    /// picked side and the air also leaves the opposite way (`VentDischargeDirections`). Nil, and
    /// left out of files, otherwise; older files read as before.
    public var blowsBothWays: Bool?
    /// Task 66: the answer to "Does air come out of it, or go in?" (`VentAirAnswer`). "I can't tell"
    /// and "The system is off" store type unknown and say why here. Nil, and left out of files, for
    /// a vent whose type was not asked this way; older files read as before.
    public var airAnswer: VentAirAnswer?
    /// Task b111: how far the plate leans from the wall, floor or ceiling it lies on, in whole degrees, as the
    /// scan measured it (`VentSurfaceSnap.measuredTiltDegrees`). Set only for a vent the scan found whose measured
    /// facing leans more than 15 degrees from that surface; the way it leans is the way `surfaceNormal` leans.
    /// Nil, and left out of files, for a flat vent and every vent placed by hand; older builds read it as flat.
    public var plateTiltDegrees: Int?

    public init(
        id: UUID = UUID(),
        type: HVACType,
        transform: SpatialTransform,
        widthMeters: Double? = nil,
        heightMeters: Double? = nil,
        surfaceNormal: CodableVector3? = nil,
        direction: CodableVector3? = nil,
        dischargePattern: DischargePattern = .unknown,
        detectionMethod: DetectionMethod,
        detectionScore: Double? = nil,
        userConfirmed: Bool,
        notes: String? = nil,
        createdAt: Date,
        updatedAt: Date,
        provenance: AnnotationProvenance,
        measuredVelocityMetersPerSecond: Double? = nil,
        measuredFlowCFM: Double? = nil,
        temperatureCelsius: Double? = nil,
        pressurePascals: Double? = nil,
        referencePhotoID: UUID? = nil,
        typeSuggestion: VentTypeSuggestionRecord? = nil,
        sizeSource: VentSizeSource? = nil,
        blowsBothWays: Bool? = nil,
        airAnswer: VentAirAnswer? = nil,
        plateTiltDegrees: Int? = nil
    ) {
        self.id = id
        self.type = type
        self.transform = transform
        self.widthMeters = widthMeters
        self.heightMeters = heightMeters
        self.surfaceNormal = surfaceNormal
        self.direction = direction
        self.dischargePattern = dischargePattern
        self.detectionMethod = detectionMethod
        self.detectionScore = detectionScore
        self.userConfirmed = userConfirmed
        self.notes = notes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.provenance = provenance
        self.measuredVelocityMetersPerSecond = measuredVelocityMetersPerSecond
        self.measuredFlowCFM = measuredFlowCFM
        self.temperatureCelsius = temperatureCelsius
        self.pressurePascals = pressurePascals
        self.referencePhotoID = referencePhotoID
        self.typeSuggestion = typeSuggestion
        self.sizeSource = sizeSource
        self.blowsBothWays = blowsBothWays
        self.airAnswer = airAnswer
        self.plateTiltDegrees = plateTiltDegrees
    }

    /// Width times height when both exist.
    public var areaSquareMeters: Double? {
        guard let widthMeters, let heightMeters else { return nil }
        return widthMeters * heightMeters
    }
}
