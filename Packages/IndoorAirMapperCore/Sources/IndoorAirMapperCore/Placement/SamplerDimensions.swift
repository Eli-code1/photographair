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
        public var source: String
    }

    public static let aerosolSense = Entry(
        samplerType: "AerosolSense", widthMeters: 0.33, depthMeters: 0.36, heightMeters: nil,
        source: "Thermo Fisher AerosolSense reseller specification sheet"
    )
    public static let apollo = Entry(
        samplerType: "Apollo", widthMeters: 0.1105, depthMeters: 0.0635, heightMeters: 0.119,
        source: "Caliper measurement by the owner, 2026-09-27"
    )

    public static let all = [aerosolSense, apollo]

    /// Case-insensitive lookup by the stored sampler type.
    public static func entry(for samplerType: String?) -> Entry? {
        guard let samplerType else { return nil }
        return all.first { $0.samplerType.lowercased() == samplerType.lowercased() }
    }
}
