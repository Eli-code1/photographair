import Foundation

/// One of the one-tap sizes under the vent size sliders.
public struct VentCommonSize: Equatable, Identifiable, Sendable {
    public var widthCentimeters: Int
    public var heightCentimeters: Int

    public init(widthCentimeters: Int, heightCentimeters: Int) {
        self.widthCentimeters = widthCentimeters
        self.heightCentimeters = heightCentimeters
    }

    public var id: String { "\(widthCentimeters)x\(heightCentimeters)" }
    /// "30 x 15", on the button.
    public var title: String { "\(widthCentimeters) x \(heightCentimeters)" }
    /// "30 by 15 centimeters", what VoiceOver says for the button.
    public var spokenTitle: String { "\(widthCentimeters) by \(heightCentimeters) centimeters" }
}

/// A convenience list of vent face sizes that are often seen, so a common vent takes one tap.
/// It is NOT a standard: vents come in many sizes, and the sliders set any size in the range.
public enum VentCommonSizes {
    public static let all: [VentCommonSize] = [
        VentCommonSize(widthCentimeters: 15, heightCentimeters: 15),
        VentCommonSize(widthCentimeters: 20, heightCentimeters: 20),
        VentCommonSize(widthCentimeters: 30, heightCentimeters: 15),
        VentCommonSize(widthCentimeters: 30, heightCentimeters: 30),
        VentCommonSize(widthCentimeters: 45, heightCentimeters: 15),
        VentCommonSize(widthCentimeters: 60, heightCentimeters: 30),
        VentCommonSize(widthCentimeters: 60, heightCentimeters: 60),
    ]
}
