import Foundation

/// Task b116: the button on the room screen's Location row and the line under it.
public enum TurnOnLocationText {
    public static let button = "Turn On Location"
    public static let line = "Turn it on and the next scan saves where this room is."

    public static var allTexts: [String] { [RoomLocationText.label, button, line] }
}
