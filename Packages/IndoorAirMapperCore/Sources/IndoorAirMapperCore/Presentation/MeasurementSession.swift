import Foundation
import simd

/// The two-point AR measurement tool (spec §39): Set Point A, Set Point B, then Save or Discard.
public struct MeasurementSession: Equatable, Sendable {
    public enum Stage: Equatable, Sendable {
        case noPoints
        case pointA(SIMD3<Float>)
        case bothPoints(SIMD3<Float>, SIMD3<Float>)
    }

    /// Two points closer than this are the same spot measured twice, not a distance.
    public static let minimumDistanceMeters: Float = 0.01
    public static let pointsTooCloseMessage = "The two points are in the same place. Aim at a different point."

    public private(set) var stage: Stage = .noPoints
    private var qualities: [TrackingQuality] = []

    public init() {}

    /// Title of the button that sets the next point, nil once both are set.
    public var nextPointTitle: String? {
        switch stage {
        case .noPoints: return "Set Point A"
        case .pointA: return "Set Point B"
        case .bothPoints: return nil
        }
    }

    public var canSave: Bool {
        if case .bothPoints = stage { return true }
        return false
    }

    public var distanceMeters: Double? {
        guard case .bothPoints(let a, let b) = stage else { return nil }
        return Double(SpatialMath.distance(a, b))
    }

    /// The tracking quality to record for the measurement: the worse of the two points, since
    /// the distance is only as good as its weaker end. Nil until both points are set.
    public var trackingQuality: TrackingQuality? {
        guard canSave else { return nil }
        return qualities.max { Self.rank($0) < Self.rank($1) }
    }

    private static func rank(_ quality: TrackingQuality) -> Int {
        switch quality {
        case .normal: return 0
        case .limited: return 1
        case .unknown: return 2
        case .notAvailable: return 3
        }
    }

    public var distanceText: String? {
        distanceMeters.map { MeasurementText.distance($0) }
    }

    /// Returns false and changes nothing for a non-finite point, for point B within
    /// `minimumDistanceMeters` of point A, and once both points are set.
    @discardableResult
    public mutating func setPoint(_ point: SIMD3<Float>, trackingQuality: TrackingQuality = .unknown) -> Bool {
        guard SpatialMath.isFinite(point) else { return false }
        switch stage {
        case .noPoints:
            stage = .pointA(point)
            qualities = [trackingQuality]
            return true
        case .pointA(let a):
            guard SpatialMath.distance(a, point) >= Self.minimumDistanceMeters else { return false }
            stage = .bothPoints(a, point)
            qualities.append(trackingQuality)
            return true
        case .bothPoints:
            return false
        }
    }

    public mutating func discard() {
        stage = .noPoints
        qualities = []
    }
}

public enum MeasurementText {
    /// "Distance: 0.612 m". Always three decimals and "." whatever the device locale, so the
    /// value on screen reads the same as the value in the export.
    public static func distance(_ meters: Double) -> String {
        return "Distance: " + String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), meters) + " m"
    }
}
