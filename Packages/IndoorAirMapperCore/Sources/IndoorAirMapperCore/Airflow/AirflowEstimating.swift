/// Everything an airflow estimator needs. Geometry is optional because a room may not be scanned yet.
public struct AirflowInput: Sendable {
    public var geometry: RoomGeometry?
    public var hvac: [HVACAnnotation]
    public var settings: AirflowSettings
    public var includeStreamlines: Bool

    public init(geometry: RoomGeometry? = nil, hvac: [HVACAnnotation], settings: AirflowSettings = AirflowSettings(), includeStreamlines: Bool) {
        self.geometry = geometry
        self.hvac = hvac
        self.settings = settings
        self.includeStreamlines = includeStreamlines
    }
}

/// Produces a qualitative "Estimated Air Movement" picture, never measured values (spec §57, §67).
public protocol AirflowEstimating: Sendable {
    func estimate(_ input: AirflowInput) throws -> AirflowEstimate
}
