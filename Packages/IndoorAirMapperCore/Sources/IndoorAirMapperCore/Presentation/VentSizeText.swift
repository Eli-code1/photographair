import Foundation

/// Task b80 (item 14): the one spelling of a vent's size on a screen, "61 × 61 cm", to the
/// centimeter. The Vents tab, the inspector, Possible Vents and Is This a Vent? all use it. Files keep
/// meters (EXPORT-FORMAT.md). Whole centimeters need no decimal separator, so no locale.
public enum VentSizeText {
    public static func onScreen(widthMeters: Double, heightMeters: Double) -> String {
        "\(centimeters(widthMeters)) × \(centimeters(heightMeters)) cm"
    }

    /// A size from a damaged file stops at 10 km either way (`LengthSliderScale.largestCentimeters`), so it stays a
    /// whole number; a size that isn't a number reads 0.
    private static func centimeters(_ meters: Double) -> Int {
        guard !meters.isNaN else { return 0 }
        let largest = Double(LengthSliderScale.largestCentimeters)
        return Int(min(max((meters * 100).rounded(), -largest), largest))
    }
}
