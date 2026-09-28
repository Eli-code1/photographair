/// Tuning values for the qualitative airflow picture (spec §60 to §66, §145).
/// Every value is a length in meters or a dimensionless weight. No speeds, flow rates, or
/// air change rates exist anywhere in this module, because a scan cannot observe them (spec §57, §67).
public enum AirflowConstants {
    /// Distance at which a vent's relative influence has fallen to one half.
    public static let decayDistanceMeters: Float = 1.5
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
    /// Return and exhaust arrows start this far into the room and point back at the vent.
    public static let intakeArrowStandoffMeters: Float = 0.60
    /// Four-way diffusers throw air sideways along the ceiling and somewhat down. 45 degrees is a
    /// readable compromise for a picture, not a claim about any real diffuser's throw angle.
    public static let fourWayDownwardTiltDegrees: Float = 45
    /// Added to a supply's angular weight so air just beside or behind a supply still moves away from it
    /// instead of being pulled back through the vent by distant sinks.
    public static let supplyAngularWeightFloor: Float = 0.1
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
}
