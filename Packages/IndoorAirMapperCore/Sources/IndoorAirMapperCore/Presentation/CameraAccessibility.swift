import Foundation

/// Task 141: the words VoiceOver and Switch Control read on the camera and in Review in 3D (`AppMessage.cameraAccessibility`).
public enum CameraAccessibilityText {
    public static let cameraLabel = "Camera"
    public static let markTheCorner = "Mark the Corner at the Center"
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
         turnLeft, turnRight, zoomIn, zoomOut, moveUp, moveDown, moveLeft, moveRight, select("Sampler A-01")]
    }
}

/// Task 141: placing with the camera needs no tap on a point. The camera offers, as accessibility actions, the place
/// button's own step at the middle of the screen (where the aim already points; the same `place()` the button runs), the
/// corner at the middle while the room is lined up by its corners (a tap is a corner then), and each placed marker by
/// its name while nothing is being placed (a tap on a marker selects it).
public enum CameraAccessibility {
    public enum Action: Equatable, Sendable {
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

    public struct Marker: Equatable, Sendable {
        public let id: UUID
        public let name: String
        public init(id: UUID, name: String) {
            self.id = id
            self.name = name
        }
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
        return markers.map { Choice(name: CameraAccessibilityText.select($0.name), action: .select($0.id)) }
    }

    /// Review in 3D: the middle of the view while placing, and the steps that turn and zoom the view the fingers move.
    public static func reviewActionNames(isPlacing: Bool) -> [String] {
        (isPlacing ? [centerActionName(placeTitle: CameraAccessibilityText.reviewPlace)] : [])
            + [CameraAccessibilityText.turnLeft, CameraAccessibilityText.turnRight, CameraAccessibilityText.zoomIn, CameraAccessibilityText.zoomOut]
    }
}
