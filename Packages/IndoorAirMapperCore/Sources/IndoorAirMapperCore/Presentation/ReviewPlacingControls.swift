import Foundation

/// Design batch C (review D, rank 4): placing in the 3D review with half the controls. One raise
/// and lower column with the height between the arrows, the dial for turning, dragging on the model,
/// and the gesture hint only the first time.

/// "Drag to turn the view, pinch to zoom." is shown while placing until the person has seen it once.
/// Kept in the app's defaults on this iPad: a convenience, not part of a project or an export.
public enum ReviewGestureHint {
    public static let storageKey = "review.gestureHintSeen"
    public static var text: String { RoomModelPlacementText.orbitHint }

    public static func shows(seenBefore: Bool) -> Bool { !seenBefore }

    /// A placing that showed the hint, ended by Place Here or Cancel, counts as seen.
    public static func seenAfterPlacing(seenBefore: Bool, wasShown: Bool) -> Bool { seenBefore || wasShown }
}

/// The value between the raise and lower arrows: how high the ghost is above the floor (for a
/// sampler, its intake). Derived from the room model, never typed.
public enum ReviewHeightColumn {
    public static let label = "Height above the floor"

    public static func value(of placement: RoomModelPlacement, geometry: RoomGeometry?, locale: Locale = .current) -> String {
        ReviewInspectorFormatter.distance(DerivedMetrics.heightAboveFloor(of: placement.position, geometry: geometry), locale: locale)
    }
}

/// Review D, J15: the typed X, Y, Z position left the edit sheets. Moving on the room model is the
/// way to change where something is. For repairs, Settings > Diagnostics can bring the typed fields
/// back into the edit sheets; off by default.
public enum TypedPositionRepair {
    public static let storageKey = "diagnostics.typedPositions"
    public static let isOnByDefault = false
    public static let switchTitle = "Type positions in the edit sheets"
    public static let switchFooter = "For repairs. A typed position is saved as typed by hand."
    /// Under the position the edit sheet shows without the typed fields.
    public static let movesOnTheModel = "To change where it is, use Move in the 3D review."
}
