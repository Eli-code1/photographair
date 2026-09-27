import Foundation
import simd

/// A nudge control in the 3D review. Up and down are world vertical; the other four follow the
/// screen, flattened onto the floor, so "right" moves the ghost to the right on screen however the
/// camera is turned.
public enum PlacementNudge: String, CaseIterable, Sendable {
    case up, down, left, right, away, toward
}

/// What a tap on the room model is placing.
public enum RoomModelPlacementGoal: Equatable, Sendable {
    case sampler
    case hvac(HVACType)
    case referencePoint
    case moveSampler
    case moveHVAC
}

/// The ghost marker while placing on the room model: the surface a tap hit, plus any nudges.
///
/// RoomPlan does not capture every shelf or ledge, so the person can nudge the ghost off the
/// surface that was hit. The height above the floor is always derived from `position`, never typed.
public struct RoomModelPlacement: Equatable, Sendable {
    public static let nudgeStepMeters: Float = 0.01
    private static let worldUp = SIMD3<Float>(0, 1, 0)

    public let hit: RoomModelHit
    public private(set) var offset: SIMD3<Float> = .zero

    public init(hit: RoomModelHit) {
        self.hit = hit
    }

    public var position: SIMD3<Float> { hit.position + offset }
    /// The normal of the surface that was hit. A nudge moves the point, not the surface it belongs to.
    public var normal: SIMD3<Float> { hit.normal }
    public var isNudged: Bool { simd_length(offset) > Self.nudgeStepMeters / 10 }

    /// `cameraRight` is the review camera's local X axis in world space.
    public mutating func nudge(_ direction: PlacementNudge, cameraRight: SIMD3<Float>) {
        let step = Self.nudgeStepMeters
        switch direction {
        case .up: offset += Self.worldUp * step
        case .down: offset -= Self.worldUp * step
        case .left, .right, .away, .toward:
            guard let right = Self.horizontal(cameraRight) else { return }
            // up x right is the horizontal part of the camera's forward direction.
            let away = simd_cross(Self.worldUp, right)
            switch direction {
            case .right: offset += right * step
            case .left: offset -= right * step
            case .away: offset += away * step
            default: offset -= away * step
            }
        }
    }

    /// Plane aligned to the surface that was hit (rectangle in local XY, normal local Z), the pose
    /// every annotation on a wall or ceiling uses.
    public func transform() throws -> SpatialTransform {
        try SpatialTransform.planeAligned(center: position, normal: normal)
    }

    private static func horizontal(_ vector: SIMD3<Float>) -> SIMD3<Float>? {
        let flat = SIMD3<Float>(vector.x, 0, vector.z)
        guard SpatialMath.isFinite(flat), simd_length(flat) > 1e-4 else { return nil }
        return simd_normalize(flat)
    }
}

/// Plain words for placing on the room model in the 3D review.
public enum RoomModelPlacementText {
    public static let missMessage = "That spot is outside the room model. Tap a surface."
    public static let adjustHint = "Tap somewhere else to move it, or use Nudge for small steps."
    public static let ceilingHint = "For a ceiling vent, zoom into the room and tilt the view up to see the ceiling."
    public static let orbitHint = "Drag to turn the view, pinch to zoom."

    public static func instruction(for goal: RoomModelPlacementGoal) -> String {
        switch goal {
        case .sampler: return "Tap the spot where the sampler stands."
        case .hvac(.unknown): return "Tap the center of the HVAC feature."
        case .hvac(let type): return "Tap the center of the \(ReviewInspectorFormatter.title(for: type).lowercased()) vent."
        case .referencePoint: return "Tap a fixed landmark, such as a door frame corner."
        case .moveSampler: return "Tap the new spot for the sampler."
        case .moveHVAC: return "Tap the new spot for the vent."
        }
    }

    /// "On Table, 0.75 m above the floor". After a nudge the ghost may no longer touch that
    /// surface, so it says "Near".
    public static func description(of placement: RoomModelPlacement, geometry: RoomGeometry?, locale: Locale = .current) -> String {
        let place = "\(placement.isNudged ? "Near" : "On") \(name(of: placement.hit.target))"
        guard let height = DerivedMetrics.heightAboveFloor(of: placement.position, geometry: geometry) else {
            return "\(place). Height above the floor not available."
        }
        return "\(place), \(LocalizedNumberParser.formatMeters(height, locale: locale)) above the floor"
    }

    public static func name(of target: RoomModelHitTarget) -> String {
        switch target {
        case .ceiling: return "Ceiling"
        case .surface(let kind, _):
            switch kind {
            case .floor: return "Floor"
            case .wall: return "Wall"
            case .door: return "Door"
            case .window: return "Window"
            case .opening: return "Opening"
            }
        case .object(let category, _, let face):
            let object = objectName(category)
            switch face {
            case .top: return object
            case .side: return "Side of \(object)"
            case .bottom: return "Underside of \(object)"
            }
        }
    }

    /// RoomPlan category names are camel case ("washerDryer"): split into words, first one capitalized.
    private static func objectName(_ category: String) -> String {
        var words: [String] = []
        var current = ""
        for character in category {
            if character.isUppercase, !current.isEmpty {
                words.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty { words.append(current) }
        guard let first = words.first else { return "Object" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + words.dropFirst().map { $0.lowercased() }).joined(separator: " ")
    }
}
