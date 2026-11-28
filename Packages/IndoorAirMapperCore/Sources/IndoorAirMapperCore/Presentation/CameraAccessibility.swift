import Foundation

/// Task 141: the words VoiceOver and Switch Control read on the camera and in Review in 3D (`AppMessage.cameraAccessibility`).
public enum CameraAccessibilityText {
    public static let cameraLabel = "Camera"
    public static let markTheCorner = "Mark the Corner at the Center"
    /// Review 1 of task 141, I2: the scan's one action, the same tap search two taps on the middle of the view run.
    public static let lookForAVent = "Look for a Vent at the Center"
    public static let atTheCenter = " at the Center"
    public static let placeHere = CO2GuideText.placeHere
    public static let reviewPlace = "Place"
    public static let turnLeft = "Turn Left"
    public static let turnRight = "Turn Right"
    public static let zoomIn = "Zoom In"
    public static let zoomOut = "Zoom Out"
    public static let moveUp = "Move Up"
    public static let moveDown = "Move Down"
    public static let moveLeft = "Move Left"
    public static let moveRight = "Move Right"

    public static func select(_ name: String) -> String { "Select \(name)" }

    public static var all: [String] {
        [cameraLabel, markTheCorner, CameraAccessibility.centerActionName(placeTitle: reviewPlace),
         CameraAccessibility.centerActionName(placeTitle: "Place Sampler"), placeHere,
         turnLeft, turnRight, zoomIn, zoomOut, moveUp, moveDown, moveLeft, moveRight, lookForAVent,
         select("Sampler A-01"), select("Supply Vent 2"), select("Reference Point A"), select("Measurement 1.20 m")]
    }
}

/// Task 141: placing with the camera needs no tap on a point. The camera offers, as accessibility actions, the place
/// button's own step at the middle of the screen (where the aim already points; the same `place()` the button runs), the
/// corner at the middle while the room is lined up by its corners (a tap is a corner then), and each placed marker by
/// its name while nothing is being placed (a tap on a marker selects it).
public enum CameraAccessibility {
    public enum Action: Hashable, Sendable {
        case placeAtTheCenter
        case markTheCornerAtTheCenter
        case select(UUID)
    }

    public struct Choice: Equatable, Sendable {
        public let name: String
        public let action: Action
        public init(name: String, action: Action) {
            self.name = name
            self.action = action
        }
    }

    public enum MarkerKind: Equatable, Sendable {
        case sampler(String)
        case vent(HVACType)
        case measurement(meters: Double)
        case referencePoint(String)
    }

    public struct Marker: Equatable, Sendable {
        public let id: UUID
        public let kind: MarkerKind
        public init(id: UUID, kind: MarkerKind) {
            self.id = id
            self.kind = kind
        }
    }

    /// Review 1 of task 141, m3: in Title Case, as an action is named.
    public static func markerName(_ kind: MarkerKind) -> String {
        switch kind {
        case .sampler(let id): return "Sampler \(id)"
        case .vent(let type): return "\(ReviewInspectorFormatter.title(for: type)) Vent"
        case .measurement(let meters): return "Measurement " + String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), meters) + " m"
        case .referencePoint(let label): return "Reference Point \(label)"
        }
    }

    /// Review 1 of task 141, I1: a name that two markers share gets a number, in the order they come (placed), so each
    /// is its own action and the person hears which is which.
    public static func markerNames(_ markers: [Marker]) -> [String] {
        let names = markers.map { markerName($0.kind) }
        var counts: [String: Int] = [:]
        for name in names { counts[name, default: 0] += 1 }
        var seen: [String: Int] = [:]
        return names.map { name in
            guard (counts[name] ?? 0) > 1 else { return name }
            seen[name, default: 0] += 1
            return "\(name) \(seen[name] ?? 1)"
        }
    }

    /// Review 1 of task 141, I2: the scan's camera offers Look for a Vent at the Center only while the vent outlines
    /// show (the scan runs, it searches for vents, and the outlines are switched on).
    public static func scanActionNames(outlinesShow: Bool) -> [String] {
        outlinesShow ? [CameraAccessibilityText.lookForAVent] : []
    }

    /// The taps the look makes: the middle of the view (`origin` is the view's top left in the window, so the taps are
    /// in the window's points), as many as bring a hidden vent up (`ScanTapBringUpConstants.tapsNeeded`).
    public static func centerTaps(origin: SIMD2<Float>, size: SIMD2<Float>) -> [SIMD2<Float>] {
        guard size.x > 0, size.y > 0 else { return [] }
        return Array(repeating: origin + size / 2, count: ScanTapBringUpConstants.tapsNeeded)
    }

    /// "Place Sampler at the Center"; Place Here already says it stores where the aim is.
    public static func centerActionName(placeTitle: String) -> String {
        placeTitle == CameraAccessibilityText.placeHere ? placeTitle : placeTitle + CameraAccessibilityText.atTheCenter
    }

    /// `placeTitle` is the place button's title (nil while nothing is being placed); `canPlace` whether that button is on.
    public static func actions(placeTitle: String?, canPlace: Bool, cornerTakesATap: Bool, markers: [Marker]) -> [Choice] {
        if cornerTakesATap {
            return [Choice(name: CameraAccessibilityText.markTheCorner, action: .markTheCornerAtTheCenter)]
        }
        if let placeTitle {
            return canPlace ? [Choice(name: centerActionName(placeTitle: placeTitle), action: .placeAtTheCenter)] : []
        }
        return zip(markers, markerNames(markers)).map { Choice(name: CameraAccessibilityText.select($1), action: .select($0.id)) }
    }

    /// Review in 3D: the middle of the view while placing, and the steps that turn and zoom the view the fingers move.
    public static func reviewActionNames(isPlacing: Bool) -> [String] {
        (isPlacing ? [centerActionName(placeTitle: CameraAccessibilityText.reviewPlace)] : [])
            + [CameraAccessibilityText.turnLeft, CameraAccessibilityText.turnRight, CameraAccessibilityText.zoomIn, CameraAccessibilityText.zoomOut]
    }
}
