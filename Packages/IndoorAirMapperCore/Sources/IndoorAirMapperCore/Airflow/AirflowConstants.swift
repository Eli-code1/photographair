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
    /// Since task 50 no pathway is led to a sink or ends there; this only keeps the field finite.
    public static let sinkClampDistanceMeters: Float = 0.30
    public static let streamlineStepMeters: Float = 0.10
    /// Task 74: no line is longer than this, whatever surfaces it follows. The length of an ordinary room and back.
    public static let streamlineMaximumLengthMeters: Float = 15
    /// A fan line starts on the vent's face, this far into the room, so it is never on the vent's own surface.
    static let fanStartStandoffMeters: Float = 0.01
    /// A fan line stopped before it got this far (aimed into its own wall) is not drawn.
    static let fanMinimumLineMeters: Float = 0.1
    /// Task 74: a line stopped at once counts as aimed into its own wall when its direction points back into the
    /// vent's surface by more than 60 degrees off the face; one that only brushes the surface turns along it.
    static let ownSurfaceMinimumCosine: Float = 0.5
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
    /// How far the outermost line of a fan opens from its throw: a jet spreads by about 20 to 24 degrees in all,
    /// nearly whatever its flow (CIBSE), so about 11 degrees to each side (task 50).
    public static let fanHalfAngleDegrees: Float = 11
    /// A throw that rises or falls less than this share per unit length counts as level: its fan opens sideways.
    static let levelThrowMaximumRise: Float = 0.7
    /// A line stopped this close below the top of the room model has met the ceiling and follows it; this close
    /// above the floor it has met the floor and follows that.
    static let ceilingToleranceMeters: Float = 0.05
    /// A surface whose normal is this level or more is a wall (not the floor, not the ceiling).
    static let wallFacingMaximumRise: Float = 0.3
    /// A vent whose face points down at least this much hangs in a ceiling.
    static let ceilingFacingMinimum: Float = 0.7
    /// Choice (task 50): a downward diffuser in a ceiling leaves this far below the ceiling plane, steeper than a
    /// four-way or slot one.
    public static let ceilingDownwardTiltDegrees: Float = 30
    /// Task 74: a supply's jet is drawn this many times the longer side of its vent long, within the range, and
    /// fades over that length. A jet is real and travels (CIBSE, the literature check), but how far depends on the
    /// flow rate, which a scan cannot see: a jet's speed falls about in proportion to the distance over the size of
    /// its opening, and catalog throws of grilles and diffusers run to some ten to thirty opening sizes. Fifteen is
    /// a middle value; the range keeps the picture inside an ordinary room. A vent whose size is not known gets
    /// the shortest. Along a ceiling a jet runs on to the wall whatever its length (the Coanda effect extends the
    /// throw, CIBSE). A picture choice with the literature as its source, never a measured throw.
    public static let throwLengthPerLongerSide: Float = 15
    public static let throwLengthRangeMeters: ClosedRange<Float> = 3.0...12.0
    /// The smaller opening of the bundle for a vent whose discharge pattern is not known.
    public static let unknownPatternHalfAngleDegrees: Float = 5
    /// A four-way or slot diffuser in a ceiling sends its air along the ceiling (the Coanda effect, CIBSE), so its
    /// throws, its arrows, and its pathways all leave this far below the ceiling plane. Real diffusers differ; this
    /// is one readable average, not a measured angle.
    public static let ceilingThrowTiltDegrees: Float = 10
    /// Pathways of one vent closer together than this read as one line.
    public static let bundleMinimumSeparationMeters: Float = 0.15
    /// A pathway that stays within the separation of an earlier pathway of its vent for more than this share of
    /// its points is a copy, and is not drawn.
    public static let bundleOverlapShareLimit: Double = 0.8
    /// Spacing of the room-wide direction arrows. Much coarser than the field grid, so the layer reads as a
    /// pattern of directions rather than thousands of arrows (spec §66).
    public static let directionGridSpacingMeters: Float = 0.75
    /// Task 50: a direction arrow is drawn only this close to a fan line, seen from above: half the grid spacing.
    /// Away from the fans the app does not know which way the air goes, and says so instead.
    public static let directionGridFanReachMeters: Float = 0.375
    /// "Room air: mixed" stands this high above the floor, where it can be read.
    public static let roomAirMixedLabelHeightMeters: Float = 1.0
    /// Every direction arrow has this one length. It shows a direction only, never a speed.
    public static let directionArrowLengthMeters: Float = 0.3
    /// "Not estimated here" marks lie this far above the floor, on the same grid as the direction arrows.
    public static let notEstimatedMarkHeightMeters: Float = 0.005
    /// Task 68: a place is hidden from a supply only when walls stand between it and every place the supply's
    /// air is: its grille and a point every this many steps (half a meter) along each fan line, and the line's end.
    static let airPlaceEveryPoints = 5
    /// Task 68: when fewer than this share of the grid's places can be estimated (a step less sure counts), the
    /// picture says one line that air in the room could not be estimated, instead of a field of marks.
    public static let minimumEstimatedShare: Float = 1.0 / 3

    // MARK: A floor register at the foot of a wall (task 68)

    /// A supply whose throw rises, with its center within these distances of a wall (seen from above) and of the
    /// floor, is a floor register at the foot of a wall. The same numbers as task 65's near-floor rule of the
    /// detector, which gives such a register the floor's direction.
    public static let wallFootWallDistanceMeters: Float = 0.20
    public static let wallFootFloorDistanceMeters: Float = 0.25
    /// Choice (task 68): the air of such a register leaves upward and, over this length of its line, bends into
    /// the room until it leans this far off the vertical. Its fan then rises and spreads out into the room in
    /// depth instead of lying flat against the wall. A picture choice; a scan cannot see how warm the air is.
    public static let wallFootBendMeters: Float = 0.5
    public static let wallFootLeanDegrees: Float = 45
    /// The middle of the floor, toward which a wall-foot register's air bends, is found on a grid this fine.
    static let floorMiddleGridMeters: Float = 0.25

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
    /// A return or exhaust this close to a supply, the straight distance with the height in it (task 68), gives
    /// the note that part of the air may take a short way there.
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
    /// Task 74: a jet that meets a surface turns along it only when at least this share of its direction already
    /// runs along the surface (about 3 degrees off head on). Head on, the air spreads every way along the surface
    /// and no one direction is better than another; only a jet pressed to the ceiling or the floor then turns down
    /// or up the wall it meets.
    static let surfaceRedirectMinimumTangent: Float = 0.05
    /// Task 74: a line that comes back this close to a point it already passed is going round, and ends.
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
    /// Task 143 (store audit pass 12): the direction layer's arrows per axis at most (150 m at 0.75 m apart), and the
    /// floor middle's grid steps per axis at most (50 m at 0.25 m). A room saved larger (a corrupt file) gets a coarser
    /// grid instead of millions of steps.
    static let maximumDirectionGridPerAxis = 200
    static let maximumFloorMiddleStepsPerAxis = 200
    /// Taken off the number of cells along an axis before it is rounded up, in cells. It keeps an exact multiple
    /// (8 m at 0.5 m) from gaining a sliver cell through rounding.
    static let gridCellCountSlack: Float = 1e-3
}
