/// Tuning values for the qualitative airflow picture (spec §60 to §66, §145).
/// Every value is a length in meters or a dimensionless weight. No speeds, flow rates, or
/// air change rates exist anywhere in this module, because a scan cannot observe them (spec §57, §67).
public enum AirflowConstants {
    /// Distance at which a supply's relative influence has fallen to one half.
    public static let decayDistanceMeters: Float = 1.5
    /// A return or exhaust pulls air only from close by: its relative influence falls to one half at one grille
    /// width (the larger side of the vent) and then with the fourth power of distance. Air approaches a return
    /// from all directions, so its pull fades within about one grille size (CIBSE; Int-Hout). A vent whose size is
    /// not known, or is smaller, reaches this far.
    public static let minimumSinkReachMeters: Float = 0.3
    /// Short arrows into each return or exhaust, starting one grille width out: one along its into-room
    /// direction and the rest around it.
    public static let intakeArrowCount = 5
    /// How far the arrows around the center one lean off the vent's into-room direction.
    public static let intakeArrowSpreadDegrees: Float = 45
    /// An intake arrow covers this share of the way to the vent, so it ends just short of the grille.
    public static let intakeArrowLengthShare: Float = 0.8
    /// Sink influence is evaluated no closer than this, so it stays finite at the vent itself (spec §63).
    /// A streamline that comes this close to a sink is considered to have reached it.
    public static let sinkClampDistanceMeters: Float = 0.30
    public static let streamlineStepMeters: Float = 0.10
    public static let streamlineMaximumLengthMeters: Float = 15
    /// Streamlines start this far out along a supply arrow so they begin inside the room, not on the vent's own surface.
    public static let streamlineSeedOffsetMeters: Float = 0.25
    /// Below this summed relative influence the field has no meaningful direction.
    public static let stagnationThreshold: Float = 1e-4
    /// Objects at least this large on their longest side block air (spec §65). Chairs and small items are ignored.
    public static let obstacleMinimumSizeMeters: Float = 0.80
    /// Added to a supply's angular weight so air just beside or behind a supply still moves away from it
    /// instead of being pulled back through the vent by distant sinks.
    public static let supplyAngularWeightFloor: Float = 0.1

    // MARK: Pathway bundles
    //
    // Air leaves a vent across its whole face and spreads, so each supply is drawn as a bundle of pathways.
    // These values shape a readable picture. None of them is a measured property of any real vent.

    /// A bundle has one pathway for each this much vent face area, so a large diffuser shows more than a small grille.
    public static let ventFaceAreaPerPathwaySquareMeters: Double = 0.04
    /// Fewest pathways in a bundle. Also the count for a vent whose size is not known.
    public static let pathwaysPerVentMinimum = 3
    /// Most pathways in a bundle, so one large vent does not crowd the room.
    public static let pathwaysPerVentMaximum = 12
    /// Upper bound for the whole room. Above it pathways are thinned evenly so the room stays readable.
    public static let maximumPathwaysPerRoom = 60
    /// Seeds lie within this share of the face's half width and half height, inside its edges.
    public static let seedFaceFraction: Float = 0.7
    /// How far the outermost pathway of a one-direction fan opens from the vent's direction.
    public static let fanHalfAngleDegrees: Float = 15
    /// The smaller opening of the bundle for a vent whose discharge pattern is not known.
    public static let unknownPatternHalfAngleDegrees: Float = 5
    /// A four-way ceiling diffuser sends its air along the ceiling (the Coanda effect, CIBSE), so its throws, its
    /// arrows, and its pathways all leave this far below the ceiling plane. Real diffusers differ; this is one
    /// readable average, not a measured angle.
    public static let ceilingThrowTiltDegrees: Float = 10
    /// Over this distance a bundle pathway turns from its own seed direction to the field direction. Without it
    /// every pathway of a bundle would follow the same field and draw as parallel copies.
    public static let throwBlendLengthMeters: Float = 1.0
    /// A pathway is an "air stream" while the supply's own relative influence there is at least this share of its
    /// value at the vent, and "general drift" after that. How far a real throw reaches depends on the flow rate,
    /// which a scan cannot observe, so this is a picture choice: about 3.5 m straight ahead of a vent, enough for
    /// a ceiling supply's air to reach the floor of an ordinary room before it counts as drift.
    public static let airStreamEndShare: Float = 0.15
    /// Pathways of one vent closer together than this read as one line.
    public static let bundleMinimumSeparationMeters: Float = 0.15
    /// A pathway that stays within the separation of an earlier pathway of its vent for more than this share of
    /// its points is a copy, and is not drawn.
    public static let bundleOverlapShareLimit: Double = 0.8
    /// A drift line whose drift part lies along another's for more than this share is not drawn (task 34b).
    public static let driftOverlapShareLimit: Double = 0.2
    /// Lines branch off where an air stream ended and lines into one outlet meet at it, so this first and last
    /// piece of a drift part does not count as lying along.
    public static let driftOverlapIgnoredEndMeters: Float = 0.6
    /// Spacing of the room-wide direction arrows. Much coarser than the field grid, so the layer reads as a
    /// pattern of directions rather than thousands of arrows (spec §66).
    public static let directionGridSpacingMeters: Float = 0.75
    /// Every direction arrow has this one length. It shows a direction only, never a speed.
    public static let directionArrowLengthMeters: Float = 0.3
    /// "Not estimated here" marks lie this far above the floor, on the same grid as the direction arrows.
    public static let notEstimatedMarkHeightMeters: Float = 0.005

    // MARK: Furniture and vent placement

    /// Which parts of a RoomPlan object block air, per category. Air never passes through a solid part; it turns
    /// and goes around. RoomPlan gives one box per object, so a table is a top slab on legs (air passes between
    /// the legs), a chair a seat slab and a back panel on legs, and everything else a closed body: the whole box
    /// blocks. A bed is a closed body: its mattress fills the upper part of the box and the space under its low
    /// frame is too closed to draw air through. A category this version does not know is a closed body, so the
    /// picture never invents a path through something that may be solid.
    public static let obstacleShapeByCategory: [String: AirflowObstacleShape] = [
        "table": .topOnLegs,
        "chair": .seatAndBackOnLegs,
        "bed": .closedBody,
        "sofa": .closedBody,
        "storage": .closedBody,
        "refrigerator": .closedBody,
        "stove": .closedBody,
        "oven": .closedBody,
        "dishwasher": .closedBody,
        "washerDryer": .closedBody,
        "bathtub": .closedBody,
        "toilet": .closedBody,
        "sink": .closedBody,
        "fireplace": .closedBody,
        "television": .closedBody,
        "stairs": .closedBody,
    ]
    /// Air that meets the underside of furniture spreads under it and leaves through a side that is open. A side
    /// is closed when a wall or a closed body stands this close to it along most of its length.
    public static let coverSideClosingDistanceMeters: Float = 0.15
    /// Open sides this much farther away than the nearest one count as about as near, and share the pathways.
    public static let coverSideTieMeters: Float = 0.3
    /// A pathway counts as out from under the cover this far past its edge, and general drift takes over there.
    public static let coverExitMarginMeters: Float = 0.2
    /// A surface met from below counts as an underside when its normal points at least this far down.
    static let undersideNormalMinimum: Float = 0.7
    /// A pathway this close below a part's underside has met that part.
    static let coverUndersideToleranceMeters: Float = 0.02
    /// Cell size of the grid on which general drift finds its way around walls to a return or exhaust.
    public static let driftRouteCellMeters: Float = 0.3
    /// Drift keeps this far from walls and closed bodies where the room allows it: nearer cells cost more to pass,
    /// so the way runs over the free floor and meets a wall only at an outlet or in a narrow passage.
    public static let driftWallClearanceMeters: Float = 0.6
    /// How much more a cell right at a wall costs than a free one; the extra falls off with the square of the
    /// room it has, to nothing at `driftWallClearanceMeters`.
    public static let driftWallClearanceCost: Float = 4
    /// Past the air stream the drift of a supply fans out through the room: at least this many lines per supply
    /// at Normal and at More. At Less a supply keeps one line per throw.
    /// These are the numbers where the free floor allows; a room full of furniture may give fewer lines that do
    /// not lie along each other.
    public static let driftLinesPerSupplyNormal = 4
    public static let driftLinesPerSupplyMore = 6
    /// A drift line through a way point is at most this many times as long as the shortest way around the walls
    /// from where its drift starts to its outlet.
    public static let driftMaximumDetourFactor: Float = 1.6
    /// At a way point a drift line turns by at most this much, seen from above, so it never turns back.
    public static let driftMaximumTurnDegrees: Float = 75
    /// Smoothing passes that round the drift; see `AirflowDriftRounding`.
    static let driftRoundingPasses = 16
    /// A way point lies on free floor with at least this much room to the nearest wall or closed body. Less than
    /// the clearance drift keeps where it can, so a room full of furniture still has spots to spread over.
    public static let driftWayPointClearanceMeters: Float = 0.45
    /// Of the way points on offer, this many best ones are tested for a straight way on that keeps off the walls.
    static let driftWayPointsTestedForWalls = 12
    /// A way point lies at least this far from the lines already drawn and from the other way points, so the fan
    /// lines take their own ways instead of lying on top of each other.
    public static let driftWayPointSpacingMeters: Float = 0.45
    /// Branches of the drift start side by side at these distances across the way the air stream was going, so
    /// they leave the end of the stream over a width the way air does.
    public static let driftBranchSideOffsetsMeters: [Float] = [-0.35, 0.35, -0.7, 0.7]
    /// Branches may also split off a drift line this far along it.
    public static let driftBranchAlongMeters: [Float] = [1.0, 2.0]
    /// A fan line counts as through its way point when it passes this close to it, seen from above.
    public static let driftWayPointReachMeters: Float = 0.5
    /// Drift heads for the cell this many cells ahead on its way, so a pathway runs smoothly past corners.
    public static let driftRouteLookaheadCells = 3
    /// Guards memory when geometry is huge or corrupt. 40 000 cells covers a 60 x 60 m hall at 0.3 m.
    static let maximumDriftRouteCells = 40_000
    /// A return or exhaust this close to a supply, along the floor, gives the note that part of the air may take
    /// a short way there.
    public static let shortWayDistanceMeters: Float = 1.5
    /// Thickness of a table top, and of a chair's seat and back, below the top of the part.
    public static let furnitureSlabThicknessMeters: Float = 0.05
    /// A chair's seat lies at this share of its box height above the floor.
    public static let chairSeatHeightFraction: Float = 0.45
    /// Automatic detection can place a vent a few centimeters behind a wall or under the floor of the simplified
    /// room model. A vent this close behind a surface, along its into-room direction, is treated as on it.
    public static let ventSnapDistanceMeters: Float = 0.10
    /// A vent moved onto a surface sits this far in front of it, well inside the mounting tolerance.
    public static let snappedVentStandoffMeters: Float = 0.005
    /// A vent this close to an object's box counts as inside it, since the register is often flush with its bottom.
    public static let ventInsideObjectToleranceMeters: Float = 0.05
}

/// See `AirflowConstants.obstacleShapeByCategory`.
public enum AirflowObstacleShape: Sendable {
    /// The whole box blocks.
    case closedBody
    /// Only the top slab blocks. Air passes underneath, between the legs.
    case topOnLegs
    /// A seat slab and a back panel block. Air passes under the seat.
    case seatAndBackOnLegs
}

extension AirflowConstants {
    /// Vectors shorter than this have no usable direction. Far below the millimeter precision of ARKit and RoomPlan.
    static let degenerateLength: Float = 1e-6
    /// Points this close outside the room bounds still count as inside, so points exactly on a wall are not lost to rounding.
    static let boundsToleranceMeters: Float = 1e-4
    /// A streamline that hits a wall stops this far in front of it, so its last point never lands on the far side through rounding.
    static let wallStandoffMeters: Float = 0.001
    /// Keeps the standoff finite for a segment that runs almost parallel to the surface it touches.
    static let minimumApproachCosine: Float = 0.01
    /// A pathway that meets a surface turns along it only when at least this share of its direction already runs
    /// along the surface (about 3 degrees off head on). Below that no direction along the surface is better than
    /// another, and picking one would invent a path.
    static let surfaceRedirectMinimumTangent: Float = 0.05
    /// A redirected pathway that comes back this close to a point it already passed is shuttling on the surface.
    static let surfaceRevisitDistanceMeters: Float = 0.05
    /// RoomPlan places openings and doors a few centimeters off their parent wall's plane (wall thickness),
    /// so a passage this close behind a wall crossing still counts as the way through.
    static let passageCoplanarToleranceMeters: Float = 0.05
    /// A vent sits on a surface. Crossings this close to the vent are that surface, not a real obstruction.
    static let mountingSurfaceToleranceMeters: Float = 0.02
    /// Spec §60 suggests 0.25 to 0.50 m cells.
    static let gridResolutionRangeMeters: ClosedRange<Double> = 0.25...0.50
    /// Guards memory when geometry is huge or corrupt. One million cells covers a 60 x 60 x 17 m hall at 0.50 m.
    static let maximumGridCellCount = 1_000_000
    /// Taken off the number of cells along an axis before it is rounded up, in cells. It keeps an exact multiple
    /// (8 m at 0.5 m) from gaining a sliver cell through rounding.
    static let gridCellCountSlack: Float = 1e-3
}
