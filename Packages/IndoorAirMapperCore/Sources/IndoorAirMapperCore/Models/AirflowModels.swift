import Foundation

/// How much of the Estimated Air Movement the review draws. Less is one pathway per supply throw,
/// Normal a bundle per supply, More adds local direction arrows beside the drawn jets.
/// It changes only how much is drawn, never what the estimate claims.
public enum AirflowDetail: String, Codable, Sendable, CaseIterable {
    case less, normal, more
}

public struct AirflowSettings: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var disclaimerAcknowledged: Bool
    public var showStreamlines: Bool
    /// Spec §60 allows 0.25...0.50 meters.
    public var gridResolutionMeters: Double
    /// Optional in airflow.json: files written before it existed load as Normal.
    public var detail: AirflowDetail

    public init(
        isEnabled: Bool = false,
        disclaimerAcknowledged: Bool = false,
        showStreamlines: Bool = true,
        gridResolutionMeters: Double = 0.35,
        detail: AirflowDetail = .normal
    ) {
        self.isEnabled = isEnabled
        self.disclaimerAcknowledged = disclaimerAcknowledged
        self.showStreamlines = showStreamlines
        self.gridResolutionMeters = gridResolutionMeters
        self.detail = detail
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        disclaimerAcknowledged = try container.decode(Bool.self, forKey: .disclaimerAcknowledged)
        showStreamlines = try container.decode(Bool.self, forKey: .showStreamlines)
        gridResolutionMeters = try container.decode(Double.self, forKey: .gridResolutionMeters)
        detail = try container.decodeIfPresent(AirflowDetail.self, forKey: .detail) ?? .normal
    }
}

/// Written next to every estimate so no reader can mistake it for a measurement (spec §57, §67).
public struct AirflowProvenance: Codable, Equatable, Sendable {
    public var method: String
    public var estimated: Bool
    public var measured: Bool

    /// The layout and schema are unchanged. The method distinguishes local tangents from
    /// old grid directions, including in a project containing both kinds of saved rooms.
    public static let localJetAndDrawMethod = "qualitativeLocalJetAndDraw"
    /// Task 74 used plan distance to filter a room-wide influence field.
    public static let jetAndDrawMethod = "qualitativeJetAndDraw"
    /// Estimates of task 50 to 73: a fan of short lines per supply, 1 to 4 m. Still read.
    public static let fanAndDrawMethod = "qualitativeFanAndDraw"
    /// Estimates before task 50: a source and sink field with pathways led on to a return. Still read.
    public static let potentialFieldMethod = "qualitativePotentialField"

    public init(method: String = AirflowProvenance.localJetAndDrawMethod, estimated: Bool = true, measured: Bool = false) {
        self.method = method
        self.estimated = estimated
        self.measured = measured
    }
}

public enum AirflowArrowKind: String, Codable, Sendable {
    case supplyDischarge, returnIntake, exhaustIntake
}

public struct AirflowArrow: Codable, Hashable, Sendable {
    public var hvacID: UUID
    public var kind: AirflowArrowKind
    public var origin: CodableVector3
    /// Unit length and dimensionless. It shows a direction only, never a speed.
    public var direction: CodableVector3
    /// How long the arrow is drawn, when it must stay short (an intake arrow ends just short of its grille).
    /// A drawing length only, never a speed. Nil draws the usual length, and in files written before it existed.
    public var lengthMeters: Float?

    public init(hvacID: UUID, kind: AirflowArrowKind, origin: CodableVector3, direction: CodableVector3, lengthMeters: Float? = nil) {
        self.hvacID = hvacID
        self.kind = kind
        self.origin = origin
        self.direction = direction
        self.lengthMeters = lengthMeters
    }
}

/// One arrow of the local direction layer: where it starts and the unit direction of the estimated
/// movement there. Every arrow has the same length, so none of them says anything about speed.
public struct AirflowGridArrow: Codable, Hashable, Sendable {
    public var origin: CodableVector3
    /// Unit length and dimensionless.
    public var direction: CodableVector3

    public init(origin: CodableVector3, direction: CodableVector3) {
        self.origin = origin
        self.direction = direction
    }
}

/// Why the picture treats a vent specially. Stored as a code, never as a number (spec §67).
/// Task b85: `noPathwayOutsideRoom` and `movedOntoRoomSurface` are gone, since a vent outside the room model is
/// moved into it when it is saved. Older airflow.json files that have them still read: those notes are left out.
public enum AirflowVentNoteKind: String, Codable, Sendable, CaseIterable {
    /// A supply that got no pathway: it faces into a surface, or is inside or behind furniture.
    case noPathwayBlocked
    /// A supply that got no pathway because the room has no scan to trace paths in.
    case noRoomModel
    /// A vent inside the closed body of a piece of furniture in the room model. Its pathways start at the
    /// furniture's edge, and the furniture still blocks them once they have left it.
    case insideFurniture
    /// A supply under furniture whose every pathway ends still under it: its air is drawn only a short way.
    case coveredByFurniture
    /// A return or exhaust within 1.5 m of the supply, the straight distance with the height in it (task 68):
    /// part of its air may go there directly.
    case shortWayToOutlet
}

public struct AirflowVentNote: Codable, Hashable, Sendable {
    public var hvacID: UUID
    public var kind: AirflowVentNoteKind

    public init(hvacID: UUID, kind: AirflowVentNoteKind) {
        self.hvacID = hvacID
        self.kind = kind
    }
}

public enum StreamlineTermination: String, Codable, Sendable {
    case reachedSink, hitWall, leftRoom, maximumLength, stagnated
    /// Task 50: the supply's throw is spent. Estimates since then never end a line at a return or exhaust, so
    /// `reachedSink` appears only in files written before.
    case throwSpent
    /// Task 74: the line came to where another supply's jet is the stronger one, and ends there.
    case metAnotherJet
}

public struct AirflowStreamline: Codable, Hashable, Sendable {
    /// The vent the pathway belongs to: the supply it leaves, or the return or exhaust it is traced into.
    public var sourceHVACID: UUID
    public var points: [CodableVector3]
    public var termination: StreamlineTermination
    /// Whether the pathway leaves a supply or runs into a return or exhaust. Optional in airflow.json:
    /// files written before it existed have only supply pathways.
    public var kind: AirflowArrowKind?
    /// Only in files written before task 50: the index into `points` where the air stream ended and the general
    /// drift toward a return began. Estimates since then draw no drift, and have none.
    public var driftStartIndex: Int?
    /// Task 74: the length the line fades over, the plausible upper throw of its vent (or the way a ceiling jet
    /// went to the wall when that is longer). A line stopped earlier by a wall or furniture is drawn as far along
    /// its fade as it got. A picture choice, never a measured throw. Nil in files written before it existed.
    public var throwLengthMeters: Float?

    public init(sourceHVACID: UUID, points: [CodableVector3], termination: StreamlineTermination, kind: AirflowArrowKind? = nil, driftStartIndex: Int? = nil, throwLengthMeters: Float? = nil) {
        self.sourceHVACID = sourceHVACID
        self.points = points
        self.termination = termination
        self.kind = kind
        self.driftStartIndex = driftStartIndex
        self.throwLengthMeters = throwLengthMeters
    }
}

/// The ring around a return or exhaust is a drawing guide scaled to its grille.
/// It gives neither the flow nor the physical extent of the draw.
public struct AirflowDrawRing: Codable, Hashable, Sendable {
    public var hvacID: UUID
    /// The grille's center.
    public var center: CodableVector3
    /// Unit normal of the ring's plane: the grille's own direction into the room.
    public var normal: CodableVector3
    /// One grille width: the grille's longer side, at least `AirflowConstants.minimumSinkReachMeters`.
    public var radiusMeters: Float

    public init(hvacID: UUID, center: CodableVector3, normal: CodableVector3, radiusMeters: Float) {
        self.hvacID = hvacID
        self.center = center
        self.normal = normal
        self.radiusMeters = radiusMeters
    }
}

public struct AirflowEstimate: Codable, Equatable, Sendable {
    public var label: String
    public var provenance: AirflowProvenance
    public var arrows: [AirflowArrow]
    public var streamlines: [AirflowStreamline]
    /// Local supply arrows, present only at More detail. Optional in airflow.json.
    public var gridArrows: [AirflowGridArrow]?
    /// Plain reasons for vents the picture treats specially, so a room with vents and no pathways always says
    /// why. Optional in airflow.json.
    public var ventNotes: [AirflowVentNote]?
    /// Points on the floor where the estimate has nothing to say: its influences cancel there, or walls hide the
    /// place from every supply's air (task 68: furniture no longer does). Air may be still or mixed. Optional in airflow.json.
    public var notEstimatedMarks: [CodableVector3]?
    /// Task 68: points on the floor, on the same grid, where furniture lies on every straight line from a
    /// supply's air. Air goes around furniture, so these are estimated, one step less sure, and get no mark.
    /// Not drawn. Optional in airflow.json: older files have none.
    public var lessSurePoints: [CodableVector3]?
    /// Task 68: true when fewer than a third of the grid's places could be estimated. The picture then says one
    /// line, "This room's air couldn't be estimated from the vents placed.", and `notEstimatedMarks` is empty.
    /// Absent otherwise, and in older files.
    public var roomNotEstimated: Bool?
    /// Task 50: one ring per return or exhaust. Optional in airflow.json: older files have none.
    public var drawRings: [AirflowDrawRing]?
    /// Layout anchor for "Mixing unknown". The legacy key describes no physical state. Optional in
    /// airflow.json: older files have none.
    public var roomAirMixedLabelPosition: CodableVector3?
    public var generatedAt: Date

    public init(
        label: String = "Estimated Air Movement",
        provenance: AirflowProvenance = AirflowProvenance(),
        arrows: [AirflowArrow],
        streamlines: [AirflowStreamline],
        gridArrows: [AirflowGridArrow]? = nil,
        ventNotes: [AirflowVentNote]? = nil,
        notEstimatedMarks: [CodableVector3]? = nil,
        lessSurePoints: [CodableVector3]? = nil,
        roomNotEstimated: Bool? = nil,
        drawRings: [AirflowDrawRing]? = nil,
        roomAirMixedLabelPosition: CodableVector3? = nil,
        generatedAt: Date
    ) {
        self.roomAirMixedLabelPosition = roomAirMixedLabelPosition
        self.drawRings = drawRings
        self.ventNotes = ventNotes
        self.notEstimatedMarks = notEstimatedMarks
        self.lessSurePoints = lessSurePoints
        self.roomNotEstimated = roomNotEstimated
        self.label = label
        self.provenance = provenance
        self.arrows = arrows
        self.streamlines = streamlines
        self.gridArrows = gridArrows
        self.generatedAt = generatedAt
    }

    /// Task b85: as the synthesized decoding, except that a vent note of a kind this build no longer has (one
    /// written before task b85) is left out instead of making the whole file unreadable.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        label = try container.decode(String.self, forKey: .label)
        provenance = try container.decode(AirflowProvenance.self, forKey: .provenance)
        arrows = try container.decode([AirflowArrow].self, forKey: .arrows)
        streamlines = try container.decode([AirflowStreamline].self, forKey: .streamlines)
        gridArrows = try container.decodeIfPresent([AirflowGridArrow].self, forKey: .gridArrows)
        let notes = try container.decodeIfPresent([StoredVentNote].self, forKey: .ventNotes)?.compactMap(\.note)
        ventNotes = notes?.isEmpty == false ? notes : nil
        notEstimatedMarks = try container.decodeIfPresent([CodableVector3].self, forKey: .notEstimatedMarks)
        lessSurePoints = try container.decodeIfPresent([CodableVector3].self, forKey: .lessSurePoints)
        roomNotEstimated = try container.decodeIfPresent(Bool.self, forKey: .roomNotEstimated)
        drawRings = try container.decodeIfPresent([AirflowDrawRing].self, forKey: .drawRings)
        roomAirMixedLabelPosition = try container.decodeIfPresent(CodableVector3.self, forKey: .roomAirMixedLabelPosition)
        generatedAt = try container.decode(Date.self, forKey: .generatedAt)
    }

    /// A vent note as stored, with its kind as plain text, so a kind of an older build can be left out.
    private struct StoredVentNote: Decodable {
        var hvacID: UUID
        var kind: String

        var note: AirflowVentNote? {
            AirflowVentNoteKind(rawValue: kind).map { AirflowVentNote(hvacID: hvacID, kind: $0) }
        }
    }
}

extension AirflowEstimate {
    /// True for an estimate of task 74 and later: long jets that fade with distance.
    public var isJetAndDraw: Bool {
        provenance.method == AirflowProvenance.localJetAndDrawMethod || provenance.method == AirflowProvenance.jetAndDrawMethod
    }
    /// True for an estimate of task 50 to 73: short fans that fade out.
    public var isFanAndDraw: Bool { provenance.method == AirflowProvenance.fanAndDrawMethod }
    /// True when the lines are drawn fading (the fan and the jet pictures). An estimate before task 50 keeps its
    /// own picture of a solid stream and a dashed drift.
    public var fadesWithDistance: Bool { isJetAndDraw || isFanAndDraw }
}

/// Root of airflow.json
public struct AirflowDocument: Codable, Equatable, Sendable, SchemaVersionedDocument {
    /// Task 50: airflow.json version 2, the fan picture. Task 68: version 3, where only walls hide a place
    /// (`lessSurePoints`, `roomNotEstimated`), a floor register at the foot of a wall bends into the room, and
    /// the short-way note counts the height. Task 74: version 4, the long jets that follow surfaces and fade
    /// (`throwLengthMeters`, `metAnotherJet`). Older files are read as they are and worked out again on open.
    public static let currentSchemaVersion = 4

    public var schemaVersion: Int
    public var roomID: UUID
    public var settings: AirflowSettings
    /// A new estimate in an older file raises the file to the current version, since it now holds the new picture.
    public var estimate: AirflowEstimate? {
        didSet {
            if estimate?.isJetAndDraw == true { schemaVersion = max(schemaVersion, Self.currentSchemaVersion) }
        }
    }

    /// `AirflowDocument(roomID:)` gives default settings and no estimate.
    public init(
        schemaVersion: Int = AirflowDocument.currentSchemaVersion,
        roomID: UUID,
        settings: AirflowSettings = AirflowSettings(),
        estimate: AirflowEstimate? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.roomID = roomID
        self.settings = settings
        self.estimate = estimate
    }
}
