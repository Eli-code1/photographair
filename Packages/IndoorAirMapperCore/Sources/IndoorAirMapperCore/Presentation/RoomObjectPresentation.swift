import Foundation

/// How a RoomPlan-detected object is labeled in the 3D review: a plain name, an SF
/// Symbol, and a tint. Symbol names are chosen from those present in iPadOS 18, the deployment
/// target; the app checks each one exists in a DEBUG UI test, since the package cannot.
public struct RoomObjectPresentation: Equatable, Sendable {
    public var displayName: String
    public var symbolName: String
    public var colorHex: String
    /// True for categories this version does not know.
    public var isGeneric: Bool

    public init(displayName: String, symbolName: String, colorHex: String, isGeneric: Bool = false) {
        self.displayName = displayName
        self.symbolName = symbolName
        self.colorHex = colorHex
        self.isGeneric = isGeneric
    }

    public static let generic = RoomObjectPresentation(displayName: "Object", symbolName: "cube", colorHex: "#7C7F86", isGeneric: true)

    private enum Tint {
        static let furniture = "#8A6A45"
        static let storage = "#6F5B8C"
        static let kitchen = "#3F7F8C"
        static let bath = "#3A78B5"
        static let home = "#A2573A"
        static let building = "#5E6B52"
    }

    /// Keyed by the `CapturedRoom.Object.Category` case name that `RoomGeometryConverter` stores,
    /// lowercased, so every case in the RoomPlan SDK is covered.
    private static let byCategory: [String: RoomObjectPresentation] = [
        "storage": .init(displayName: "Storage", symbolName: "cabinet", colorHex: Tint.storage),
        "refrigerator": .init(displayName: "Refrigerator", symbolName: "refrigerator", colorHex: Tint.kitchen),
        "stove": .init(displayName: "Stove", symbolName: "stove", colorHex: Tint.kitchen),
        "bed": .init(displayName: "Bed", symbolName: "bed.double", colorHex: Tint.furniture),
        "sink": .init(displayName: "Sink", symbolName: "sink", colorHex: Tint.bath),
        "washerdryer": .init(displayName: "Washer or dryer", symbolName: "washer", colorHex: Tint.kitchen),
        "toilet": .init(displayName: "Toilet", symbolName: "toilet", colorHex: Tint.bath),
        "bathtub": .init(displayName: "Bathtub", symbolName: "bathtub", colorHex: Tint.bath),
        "oven": .init(displayName: "Oven", symbolName: "oven", colorHex: Tint.kitchen),
        "dishwasher": .init(displayName: "Dishwasher", symbolName: "dishwasher", colorHex: Tint.kitchen),
        "table": .init(displayName: "Table", symbolName: "table.furniture", colorHex: Tint.furniture),
        "sofa": .init(displayName: "Sofa", symbolName: "sofa", colorHex: Tint.furniture),
        "chair": .init(displayName: "Chair", symbolName: "chair", colorHex: Tint.furniture),
        "fireplace": .init(displayName: "Fireplace", symbolName: "fireplace", colorHex: Tint.home),
        "television": .init(displayName: "Television", symbolName: "tv", colorHex: Tint.home),
        "stairs": .init(displayName: "Stairs", symbolName: "stairs", colorHex: Tint.building),
    ]

    public static var knownCategories: [String] {
        ["storage", "refrigerator", "stove", "bed", "sink", "washerDryer", "toilet", "bathtub",
         "oven", "dishwasher", "table", "sofa", "chair", "fireplace", "television", "stairs"]
    }

    public static func forCategory(_ category: String) -> RoomObjectPresentation {
        byCategory[category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] ?? generic
    }

    /// Every symbol the app may draw, for the app's symbol existence check.
    public static var allSymbolNames: [String] {
        knownCategories.map { forCategory($0).symbolName } + [generic.symbolName]
    }
}
