import Foundation

/// b87b (the owner, 2026-11-07): "once you place it with the camera autofill the height box unless someone decides to
/// change it or has changed it." The start sheet's height box: placing with the camera fills it with the spot's height
/// above the scanned floor (the floor `MonitorPlacementCheck` reads, to a tenth of a meter), and each re-place fills it
/// again, so the saved height and the camera's spot can't disagree. A height the person typed is never written over;
/// clearing it lets the camera fill it again. Kept with the form only; the reading saves `meters` as before.
public struct CO2HeightField: Equatable, Sendable {
    /// What the box shows.
    public private(set) var text = ""
    /// The person typed what's there (not the camera).
    public private(set) var isTyped = false

    public init() {}

    /// The height in meters the box holds, nil when empty or not a height (0 up to 10 m, a comma read as a point).
    public var meters: Double? {
        // Task b92: "-0.0" is 0, so it never shows as "-0".
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")).flatMap { $0 >= 0 && $0 < 10 ? ($0 == 0 ? 0 : $0) : nil }
    }

    /// Audit CO2UI-14: the line under the box when it holds text that is no height, so it isn't dropped without a word.
    public var issue: String? {
        text.trimmingCharacters(in: .whitespaces).isEmpty || meters != nil ? nil : CO2SessionText.heightNotRead
    }

    /// The person changed the box. The same text handed back is no change; an empty box is no longer typed.
    public mutating func edited(to new: String) {
        guard new != text else { return }
        text = new
        isTyped = !new.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The camera placed (or placed again) the sensor. Unless the person typed a height, the box shows this spot's
    /// height, or empties when it can't be read here, so it never describes an earlier spot.
    public mutating func placed(at position: CodableVector3, floorY: Float?) {
        guard !isTyped else { return }
        text = Self.heightAboveFloor(position: position, floorY: floorY).map(Self.format) ?? ""
    }

    /// Task b92: the person chose Not Placed. A height the camera filled described the camera's spot, so it goes; a
    /// typed one stays. Placing again fills it again.
    public mutating func choseNotPlaced() {
        guard !isTyped else { return }
        text = ""
    }

    /// The spot's height above the floor to a tenth of a meter, nil without a floor or outside what the box takes. A
    /// spot a hair below the floor rounds to 0.0, never "-0.0" (task b92).
    public static func heightAboveFloor(position: CodableVector3, floorY: Float?) -> Double? {
        guard let floorY else { return nil }
        let height = (Double(position.y - floorY) * 10).rounded() / 10
        guard height.isFinite, height >= 0, height < 10 else { return nil }
        return height == 0 ? 0 : height
    }

    static func format(_ meters: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), meters)
    }
}
