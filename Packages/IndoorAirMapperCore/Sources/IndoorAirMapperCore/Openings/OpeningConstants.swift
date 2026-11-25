import Foundation

/// The numbers of the door and window drawing and numbering, in one place (spec §145).
public enum OpeningConstants {
    /// Leaf turn of an open and a partly open door, about its hinge edge.
    public static let openDoorDegrees: Float = 80
    public static let partlyOpenDoorDegrees: Float = 30
    /// A tilt-in window: the pane turns about its bottom edge, the top leaning into the room. Easy to
    /// read from any side and from above, where a sliding pane would look almost closed.
    /// Task 103 (the owner, build 97: "the open window drawings look HORRIBLE, like a cross weirdly sticking out"):
    /// a real tilt-in window opens about as far as these, so the pane stays close to its frame (35 and 12 before).
    public static let openWindowDegrees: Float = 18
    public static let partlyOpenWindowDegrees: Float = 8
    /// Two hinge edges closer to their nearest wall corners than this are a tie.
    static let hingeTieMeters: Float = 0.01
    /// Walls within this many meters of each other count as the same length when numbering.
    static let lengthToleranceMeters: Float = 0.01
    /// Angles this close below a full turn count as the start, so a door right at the start never
    /// jumps from first to last by rounding.
    static let angleToleranceRadians: Float = 1e-3
}
