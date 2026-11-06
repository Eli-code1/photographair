import XCTest
@testable import IndoorAirMapperCore

final class RoomObjectPresentationTests: XCTestCase {
    /// Every `CapturedRoom.Object.Category` case in the installed RoomPlan SDK, spelled the way
    /// `RoomGeometryConverter` stores it (the enum case name).
    private let roomPlanCategories = [
        "storage", "refrigerator", "stove", "bed", "sink", "washerDryer", "toilet", "bathtub",
        "oven", "dishwasher", "table", "sofa", "chair", "fireplace", "television", "stairs",
    ]

    func testEveryRoomPlanCategoryHasItsOwnNameAndSymbol() {
        XCTAssertEqual(Set(RoomObjectPresentation.knownCategories), Set(roomPlanCategories))
        var symbols: Set<String> = []
        for category in roomPlanCategories {
            let presentation = RoomObjectPresentation.forCategory(category)
            XCTAssertFalse(presentation.isGeneric, category)
            XCTAssertNotEqual(presentation.symbolName, RoomObjectPresentation.generic.symbolName, category)
            XCTAssertNotEqual(presentation.displayName, RoomObjectPresentation.generic.displayName, category)
            XCTAssertFalse(presentation.displayName.isEmpty)
            XCTAssertNotNil(ColorHex.rgb(presentation.colorHex), category)
            symbols.insert(presentation.symbolName)
        }
        XCTAssertEqual(symbols.count, roomPlanCategories.count, "each category has its own symbol")
    }

    func testMatchingIgnoresCaseAndWhitespace() {
        XCTAssertEqual(RoomObjectPresentation.forCategory(" Sofa ").displayName, "Sofa")
        XCTAssertEqual(RoomObjectPresentation.forCategory("WASHERDRYER").displayName, "Washer or dryer")
        XCTAssertEqual(RoomObjectPresentation.forCategory("table").displayName, "Table")
        XCTAssertEqual(RoomObjectPresentation.forCategory("storage").displayName, "Storage")
    }

    func testUnknownCategoriesAreGeneric() {
        for category in ["", "piano", "tableX", "Other"] {
            let presentation = RoomObjectPresentation.forCategory(category)
            XCTAssertTrue(presentation.isGeneric, category)
            XCTAssertEqual(presentation.displayName, "Object")
            XCTAssertEqual(presentation.symbolName, "cube")
        }
    }

    func testNoEmDashesInNames() {
        let all = RoomObjectPresentation.knownCategories.map(RoomObjectPresentation.forCategory)
            + [.generic]
        for presentation in all {
            XCTAssertFalse(presentation.displayName.contains("\u{2014}"), presentation.displayName)
        }
        XCTAssertEqual(Set(RoomObjectPresentation.allSymbolNames), Set(all.map(\.symbolName)))
    }
}
