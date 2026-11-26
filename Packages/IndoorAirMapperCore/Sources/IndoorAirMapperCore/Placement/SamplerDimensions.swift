import Foundation

/// The physical size of each sampler the lab uses, in one place so the placement facts and, later, the sampler
/// catalog (Task 17, `SamplerCatalog`) read the same numbers. `samplerType` is the name stored on a
/// `SamplerAnnotation`.
public enum SamplerDimensions {
    public struct Entry: Equatable, Sendable {
        public var samplerType: String
        /// Seen from above: the two sides of the base.
        public var widthMeters: Double
        public var depthMeters: Double
        /// Nil when it was not measured.
        public var heightMeters: Double?
        /// Height of the air intake above the device's base, as given by the controller for the guidance.
        public var intakeHeightAboveBaseMeters: Double?
        public var source: String
        /// On a tripod, when the type can go on one and looks different there (the Apollo stands on
        /// its tripod mount instead of its rubber feet).
        public var onTripod: OnTripod? = nil
    }

    public struct OnTripod: Equatable, Sendable {
        public var heightMeters: Double
        public var intakeHeightAboveBaseMeters: Double
    }

    /// The same size as Task 17's sampler catalog (`SamplerCatalog.aerosolSenseOverallSize`), which the controller
    /// ruled is the one to use.
    public static let aerosolSense = Entry(
        samplerType: "AerosolSense", widthMeters: 0.356, depthMeters: 0.330, heightMeters: 0.368,
        intakeHeightAboveBaseMeters: 0.368,
        source: "Task 17 sampler catalog (overall size of the AerosolSense model)"
    )
    public static let apollo = Entry(
        samplerType: "Apollo", widthMeters: 0.1105, depthMeters: 0.0635, heightMeters: 0.122,
        intakeHeightAboveBaseMeters: 0.067,
        source: "Caliper measurement by the owner, 2026-09-27; intake height from the owner's video, 2026-11-02; two rubber strips (3 mm, estimated; the owner, 2026-11-05) or the tripod mount, the owner, 2026-11-03",
        onTripod: OnTripod(heightMeters: 0.124, intakeHeightAboveBaseMeters: 0.069)
    )

    /// The OOTA (task 105) has no entry on purpose: its assembled size and intake height are not
    /// confirmed (docs/OOTA-SAMPLER.md), so Suggest a Spot treats it as a type without measurements.
    /// Placing and drawing it use the provisional point in `SamplerMount.body`.
    public static let all = [aerosolSense, apollo]

    /// Case-insensitive lookup by the stored sampler type.
    public static func entry(for samplerType: String?) -> Entry? {
        guard let samplerType else { return nil }
        return all.first { $0.samplerType.lowercased() == samplerType.lowercased() }
    }
}
