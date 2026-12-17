import Foundation

// The export's own JSON shapes (spec §72). They are separate from the internal models so the
// internal structs can change without breaking scripts colleagues wrote against an export.
// Optional fields are omitted when no value was recorded, except where a null carries meaning
// (a derived metric that could not be computed, a missing airflow estimate, a room without
// geometry): those are written as explicit nulls so readers never mistake them for zero.

public enum ExportVocabulary {
    /// Written next to every set of coordinates (spec §146, §147).
    public static let coordinateSystem = "ARKit world space of the room capture session: right-handed, +Y up, meters"
    /// Provenance of values the app computed from other stored values (spec §4, §56).
    public static let derivedProvenance = "derived"
}

public struct ExportPosition: Codable, Equatable, Sendable {
    public var x: Float
    public var y: Float
    public var z: Float

    init(_ vector: SIMD3<Float>) {
        x = vector.x
        y = vector.y
        z = vector.z
    }

    init(_ vector: CodableVector3) {
        self.init(vector.simd)
    }
}

/// Distances computed from stored geometry and annotations, never observed directly.
public struct ExportSamplerMetrics: Codable, Equatable, Sendable {
    public var provenance: String
    public var heightAboveFloorMeters: Double?
    public var nearestVentMeters: Double?
    public var nearestSupplyMeters: Double?
    public var nearestReturnMeters: Double?
    public var nearestWallMeters: Double?
    public var nearestDoorMeters: Double?

    init(_ metrics: SamplerMetrics) {
        provenance = ExportVocabulary.derivedProvenance
        heightAboveFloorMeters = metrics.heightAboveFloorMeters
        nearestVentMeters = metrics.nearestVentMeters
        nearestSupplyMeters = metrics.nearestSupplyMeters
        nearestReturnMeters = metrics.nearestReturnMeters
        nearestWallMeters = metrics.nearestWallMeters
        nearestDoorMeters = metrics.nearestDoorMeters
    }

    private enum CodingKeys: String, CodingKey {
        case provenance, heightAboveFloorMeters, nearestVentMeters, nearestSupplyMeters, nearestReturnMeters, nearestWallMeters, nearestDoorMeters
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(provenance, forKey: .provenance)
        try container.encode(heightAboveFloorMeters, forKey: .heightAboveFloorMeters)
        try container.encode(nearestVentMeters, forKey: .nearestVentMeters)
        try container.encode(nearestSupplyMeters, forKey: .nearestSupplyMeters)
        try container.encode(nearestReturnMeters, forKey: .nearestReturnMeters)
        try container.encode(nearestWallMeters, forKey: .nearestWallMeters)
        try container.encode(nearestDoorMeters, forKey: .nearestDoorMeters)
    }
}

/// A typed intake height and a cartridge ID are not exported, also when a room saved by an
/// older version of the app still holds them. The height of the sampler has one place,
/// `derivedMetrics.heightAboveFloorMeters`, where it is marked as derived.
public struct ExportSampler: Codable, Equatable, Sendable {
    public var id: UUID
    public var samplerID: String
    public var samplerType: String?
    public var position: ExportPosition
    /// 16 numbers, column-major, as in simd_float4x4.
    public var transform: [Float]
    public var surfaceNormal: ExportPosition?
    public var notes: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var provenance: AnnotationProvenance
    public var derivedMetrics: ExportSamplerMetrics

    init(_ sampler: SamplerAnnotation, metrics: SamplerMetrics) {
        id = sampler.id
        samplerID = sampler.samplerID
        samplerType = sampler.samplerType
        position = ExportPosition(sampler.transform.position)
        transform = sampler.transform.matrix
        surfaceNormal = sampler.surfaceNormal.map(ExportPosition.init)
        notes = sampler.notes
        createdAt = sampler.createdAt
        updatedAt = sampler.updatedAt
        provenance = sampler.provenance
        derivedMetrics = ExportSamplerMetrics(metrics)
    }
}

/// The reserved instrument fields of `HVACAnnotation` are left out because they are never measured
/// in this version (spec §67, §68). The raw heuristic score is also left out, since it must not be
/// read as a percent or probability (spec §31); its level is exported as `detectionConfidence`,
/// because for an automatic vent that judgment is part of its provenance (spec §4).
public struct ExportHVAC: Codable, Equatable, Sendable {
    public var id: UUID
    public var type: HVACType
    public var position: ExportPosition
    public var transform: [Float]
    public var widthMeters: Double?
    public var heightMeters: Double?
    public var areaSquareMeters: Double?
    /// Plane normal pointing into the room, not the airflow direction (spec §40).
    public var surfaceNormal: ExportPosition?
    /// Discharge direction chosen by the user (spec §41).
    public var direction: ExportPosition?
    public var dischargePattern: DischargePattern
    /// True for a supply that blows to two opposite sides; left out otherwise.
    public var blowsBothWays: Bool?
    public var detectionMethod: DetectionMethod
    /// Null for manual entries and whenever no score was recorded. Written as an explicit null.
    public var detectionConfidence: HVACConfidenceLevel?
    public var userConfirmed: Bool
    public var notes: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var provenance: AnnotationProvenance
    /// The vent's reference picture in this room's photos folder, from automatic detection.
    /// Written as an explicit null when there is none.
    public var referencePhotoPath: String?
    /// The software suggestion shown when the vent was confirmed. Written as an explicit null when
    /// there was none. It is not a measurement: the saved `type` is what the person chose.
    public var typeSuggestion: VentTypeSuggestionRecord?
    /// Task 66: the answer to "Does air come out of it, or go in?". Left out when there is none.
    public var airAnswer: VentAirAnswer?
    /// Task b111: how far the plate leans from its surface, in whole degrees, as the scan measured it. Left out
    /// for a flat vent and every vent placed by hand.
    public var plateTiltDegrees: Int?

    init(_ hvac: HVACAnnotation, photos: [PhotoAnnotation] = []) {
        referencePhotoPath = hvac.referencePhotoID.flatMap { id in photos.first { $0.id == id }?.relativePath }
        id = hvac.id
        type = hvac.type
        position = ExportPosition(hvac.transform.position)
        transform = hvac.transform.matrix
        widthMeters = hvac.widthMeters
        heightMeters = hvac.heightMeters
        areaSquareMeters = hvac.areaSquareMeters
        surfaceNormal = hvac.surfaceNormal.map(ExportPosition.init)
        direction = hvac.direction.map(ExportPosition.init)
        dischargePattern = hvac.dischargePattern
        blowsBothWays = hvac.blowsBothWays == true ? true : nil
        detectionMethod = hvac.detectionMethod
        detectionConfidence = Self.confidence(for: hvac)
        userConfirmed = hvac.userConfirmed
        notes = hvac.notes
        createdAt = hvac.createdAt
        updatedAt = hvac.updatedAt
        provenance = hvac.provenance
        typeSuggestion = hvac.typeSuggestion
        airAnswer = hvac.airAnswer
        plateTiltDegrees = hvac.plateTiltDegrees
    }

    /// A manual vent was not scored, so a stray score on it is ignored rather than exported. The line review of
    /// 2026-12-16: a score past the 0 to 100 scale (a damaged file) counts as the scale's end, so the whole number made
    /// of it can't overflow.
    private static func confidence(for hvac: HVACAnnotation) -> HVACConfidenceLevel? {
        guard hvac.detectionMethod == .visionAutomatic, let score = hvac.detectionScore, score.isFinite else { return nil }
        return HVACConfidenceLevel(score: Int(min(max(score, 0), 100).rounded(.down)))
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, position, transform, widthMeters, heightMeters, areaSquareMeters, surfaceNormal, direction
        case dischargePattern, blowsBothWays, detectionMethod, detectionConfidence, userConfirmed, notes, createdAt, updatedAt, provenance
        case referencePhotoPath, typeSuggestion, airAnswer, plateTiltDegrees
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(type, forKey: .type)
        try container.encode(position, forKey: .position)
        try container.encode(transform, forKey: .transform)
        try container.encodeIfPresent(widthMeters, forKey: .widthMeters)
        try container.encodeIfPresent(heightMeters, forKey: .heightMeters)
        try container.encodeIfPresent(areaSquareMeters, forKey: .areaSquareMeters)
        try container.encodeIfPresent(surfaceNormal, forKey: .surfaceNormal)
        try container.encodeIfPresent(direction, forKey: .direction)
        try container.encode(dischargePattern, forKey: .dischargePattern)
        try container.encodeIfPresent(blowsBothWays, forKey: .blowsBothWays)
        try container.encode(detectionMethod, forKey: .detectionMethod)
        try container.encode(detectionConfidence, forKey: .detectionConfidence)
        try container.encode(userConfirmed, forKey: .userConfirmed)
        try container.encodeIfPresent(notes, forKey: .notes)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(provenance, forKey: .provenance)
        try container.encode(referencePhotoPath, forKey: .referencePhotoPath)
        try container.encode(typeSuggestion, forKey: .typeSuggestion)
        try container.encodeIfPresent(airAnswer, forKey: .airAnswer)
        try container.encodeIfPresent(plateTiltDegrees, forKey: .plateTiltDegrees)
    }
}

public struct ExportPhoto: Codable, Equatable, Sendable {
    public var id: UUID
    /// Relative to the room folder, for example "photos/001.heic" (spec §151).
    public var path: String
    public var category: PhotoCategory
    public var note: String?
    public var capturedAt: Date
    public var cameraTransform: [Float]?

    init(_ photo: PhotoAnnotation) {
        id = photo.id
        path = photo.relativePath
        category = photo.category
        note = photo.note
        capturedAt = photo.capturedAt
        cameraTransform = photo.cameraTransform?.matrix
    }
}

public struct ExportMeasurement: Codable, Equatable, Sendable {
    public var id: UUID
    public var label: String?
    public var pointA: ExportPosition
    public var pointB: ExportPosition
    public var distanceMeters: Double
    public var createdAt: Date
    public var provenance: AnnotationProvenance

    init(_ measurement: MeasurementAnnotation) {
        id = measurement.id
        label = measurement.label
        pointA = ExportPosition(measurement.pointA)
        pointB = ExportPosition(measurement.pointB)
        distanceMeters = measurement.distanceMeters
        createdAt = measurement.createdAt
        provenance = measurement.provenance
    }
}

public struct ExportReferencePoint: Codable, Equatable, Sendable {
    public var id: UUID
    public var label: String
    public var position: ExportPosition
    public var transform: [Float]
    public var notes: String?
    public var createdAt: Date
    public var provenance: AnnotationProvenance

    init(_ point: ReferencePointAnnotation) {
        id = point.id
        label = point.label
        position = ExportPosition(point.transform.position)
        transform = point.transform.matrix
        notes = point.notes
        createdAt = point.createdAt
        provenance = point.provenance
    }
}

/// What the user set for one door or window: a name, and how it is drawn. The two flips are the
/// user's choice for the drawing, not a measurement, because the scan records neither the hinge
/// nor the swing. Each value is left out when it was not set.
public struct ExportOpening: Codable, Equatable, Sendable {
    /// The `id` of the door or window in room-geometry.json.
    public var surfaceID: UUID
    public var name: String?
    /// Only ever `true`. A guess that was not flipped has no key.
    public var hingeFlipped: Bool?
    public var swingFlipped: Bool?

    init(_ details: OpeningAnnotation) {
        surfaceID = details.surfaceID
        name = details.name
        hingeFlipped = details.hingeFlipped ? true : nil
        swingFlipped = details.swingFlipped ? true : nil
    }

    /// The list for annotations.json, nil when no door or window has details, so the key is
    /// left out.
    ///
    /// Only doors and windows of `geometry` are listed, the room model that is exported as
    /// room-geometry.json. After a rescan the stored details can still name a door of the scan
    /// before. Such an entry is left out, because a reader could not find its door. The
    /// stored details are not changed.
    static func list(from annotations: RoomAnnotations, geometry: RoomGeometry?) -> [ExportOpening]? {
        let doorsAndWindows = Set((geometry?.surfaces ?? []).filter { $0.kind == .door || $0.kind == .window }.map(\.id))
        let details = (annotations.openings ?? []).filter { !$0.isDefault && doorsAndWindows.contains($0.surfaceID) }
        return details.isEmpty ? nil : details.map(ExportOpening.init)
    }
}

/// Root of an exported room's annotations.json.
public struct ExportAnnotationsDocument: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var coordinateUnits: String
    public var coordinateSystem: String
    public var roomID: UUID
    public var roomName: String
    public var samplers: [ExportSampler]
    public var hvac: [ExportHVAC]
    public var photos: [ExportPhoto]
    public var measurements: [ExportMeasurement]
    public var referencePoints: [ExportReferencePoint]
    /// Doors and windows the user named or drew another way. Left out when there are none, and
    /// not in exports made before the list existed.
    public var openings: [ExportOpening]?

    init(room: RoomRecord, annotations: RoomAnnotations, geometry: RoomGeometry?) {
        schemaVersion = SchemaVersion.current
        coordinateUnits = CoordinateUnits.meters
        coordinateSystem = ExportVocabulary.coordinateSystem
        roomID = room.id
        roomName = room.name
        samplers = annotations.samplers.map {
            ExportSampler($0, metrics: DerivedMetrics.samplerMetrics(for: $0, annotations: annotations, geometry: geometry))
        }
        hvac = annotations.hvac.map { ExportHVAC($0, photos: annotations.photos) }
        photos = annotations.photos.map(ExportPhoto.init)
        measurements = annotations.measurements.map(ExportMeasurement.init)
        referencePoints = annotations.referencePoints.map(ExportReferencePoint.init)
        openings = ExportOpening.list(from: annotations, geometry: geometry)
    }
}
