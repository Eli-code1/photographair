import Foundation

/// The numbers of the door and window drawing and numbering, in one place (spec §145).
public enum OpeningConstants {
    /// Leaf turn of an open and a partly open door, about its hinge edge.
    public static let openDoorDegrees: Float = 80
    public static let partlyOpenDoorDegrees: Float = 30
    /// Task 106 (the owner: "focus on US windows"): an open window is drawn as a double hung window with its lower
    /// sash raised, the most common kind in the US. These are the share of the window's inner height left open under
    /// the raised sash: open is the lower sash raised all the way (half the height), partly open about a fifth. They
    /// belong to the drawing, the same for every window, and never measure how far a window is open. (Task 103 drew a
    /// pane tilted in from its bottom by 18 and 8 degrees, a European window.)
    public static let openWindowGapShare: Float = 0.5
    public static let partlyOpenWindowGapShare: Float = 0.2
    /// Two hinge edges closer to their nearest wall corners than this are a tie.
    static let hingeTieMeters: Float = 0.01
    /// Walls within this many meters of each other count as the same length when numbering.
    static let lengthToleranceMeters: Float = 0.01
    /// Angles this close below a full turn count as the start, so a door right at the start never
    /// jumps from first to last by rounding.
    static let angleToleranceRadians: Float = 1e-3
}
