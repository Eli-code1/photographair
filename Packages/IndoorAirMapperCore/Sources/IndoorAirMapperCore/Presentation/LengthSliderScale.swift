import Foundation

/// The scale of the length sliders in the forms: whole centimeters on screen, meters in storage.
///
/// The app has no unit setting, so lengths are shown in centimeters without decimals. A value
/// is stored as `centimeters / 100` and read back rounded to the nearest centimeter, so any
/// number of open, change, and save cycles gives the same centimeters and the same meters.
public enum LengthSliderScale {
    public static let minimumCentimeters = 5
    /// Audit PRES-11: 3 m, so a slot diffuser of 1.8 to 2.4 m can be set (150 cm until task 96).
    public static let maximumCentimeters = 300
    public static let stepCentimeters = 1
    /// 10 km. A stored size past it came from a damaged file, and reads as this so it stays a whole number.
    public static let largestCentimeters = 1_000_000

    public static var range: ClosedRange<Int> { minimumCentimeters...maximumCentimeters }

    public static func centimeters(fromMeters meters: Double) -> Int {
        guard meters.isFinite else { return minimumCentimeters }
        let largest = Double(largestCentimeters)
        return Int(min(max((meters * 100).rounded(), -largest), largest))
    }

    public static func meters(fromCentimeters centimeters: Int) -> Double {
        Double(centimeters) / 100
    }

    public static func clamped(_ centimeters: Int) -> Int {
        min(max(centimeters, minimumCentimeters), maximumCentimeters)
    }

    /// The minus and plus buttons and VoiceOver: `steps` slider steps, kept inside the range.
    /// Audit PRES-11: a stored size outside the range steps from where it is, never jumps to the end of the slider.
    public static func stepped(_ centimeters: Int, by steps: Int) -> Int {
        min(max(centimeters + steps * stepCentimeters, minimumCentimeters), max(maximumCentimeters, centimeters))
    }

    /// "61 cm", next to the slider.
    public static func displayText(centimeters: Int) -> String {
        "\(centimeters) cm"
    }

    /// "61 centimeters", what VoiceOver says for the slider.
    public static func spokenText(centimeters: Int) -> String {
        centimeters == 1 ? "1 centimeter" : "\(centimeters) centimeters"
    }
}
