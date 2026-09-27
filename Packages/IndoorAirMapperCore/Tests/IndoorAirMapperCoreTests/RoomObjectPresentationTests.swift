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

    func testOpeningSurfacesHaveNamesAndSymbols() {
        for kind in [SurfaceKind.door, .window, .opening] {
            let presentation = RoomObjectPresentation.forSurface(kind)
            XCTAssertNotNil(presentation, kind.rawValue)
            XCTAssertFalse(presentation?.isGeneric ?? true)
        }
        XCTAssertNil(RoomObjectPresentation.forSurface(.wall))
        XCTAssertNil(RoomObjectPresentation.forSurface(.floor))
    }

    func testNoEmDashesInNames() {
        let all = RoomObjectPresentation.knownCategories.map(RoomObjectPresentation.forCategory)
            + [SurfaceKind.door, .window, .opening].compactMap(RoomObjectPresentation.forSurface) + [.generic]
        for presentation in all {
            XCTAssertFalse(presentation.displayName.contains("\u{2014}"), presentation.displayName)
        }
        XCTAssertEqual(Set(RoomObjectPresentation.allSymbolNames), Set(all.map(\.symbolName)))
    }

    func testLegendCountsEachCategoryOnceInNameOrder() throws {
        let objects = try ["table", "chair", "Table", "piano", "chair", "storage"].map { category in
            RoomObject(id: UUID(), category: category, transform: try SpatialTransform(translation: .zero), dimensions: CodableVector3(x: 1, y: 1, z: 1), confidence: .high)
        }
        let legend = RoomObjectPresentation.legend(for: objects)
        XCTAssertEqual(legend.map(\.presentation.displayName), ["Chair", "Object", "Storage", "Table"])
        XCTAssertEqual(legend.map(\.count), [2, 1, 1, 2])
        XCTAssertTrue(RoomObjectPresentation.legend(for: []).isEmpty)
    }

    /// Openings follow the objects, in a fixed door, window, opening order. Walls and floors are not listed.
    func testLegendListsOpeningsAfterObjects() throws {
        func surface(_ kind: SurfaceKind) throws -> RoomSurface {
            RoomSurface(id: UUID(), kind: kind, transform: try SpatialTransform(translation: .zero), dimensions: CodableVector3(x: 1, y: 2, z: 0), confidence: .high)
        }
        let object = RoomObject(category: "sofa", transform: .identity, dimensions: CodableVector3(x: 1, y: 1, z: 1))
        let legend = RoomObjectPresentation.legend(for: [object], surfaces: try [.wall, .window, .door, .window, .floor].map(surface))
        XCTAssertEqual(legend.map(\.presentation.displayName), ["Sofa", "Door", "Window"])
        XCTAssertEqual(legend.map(\.count), [1, 1, 2])
    }
}
