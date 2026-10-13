import XCTest
@testable import IndoorAirMapperCore

final class ReviewLayerTests: XCTestCase {
    /// Spec §54: everything on except the airflow estimate. Task 45 puts chairs apart from furniture.
    func testTogglesWithSpecDefaults() {
        XCTAssertEqual(ReviewLayer.allCases.map(\.title), ["Walls", "Doors", "Windows", "Furniture", "Chairs", "Samplers", "Vents", "Airflow estimate"])
        XCTAssertEqual(ReviewLayer.allCases.filter { !$0.isVisibleByDefault }, [.airflow])
    }

    func testEverySceneCategoryBelongsToExactlyOneLayerOrIsAlwaysShown() {
        let fromLayers = ReviewLayer.allCases.flatMap(\.sceneCategories)
        XCTAssertEqual(Set(fromLayers).count, fromLayers.count, "No category is switched by two toggles.")
        let all = Set(fromLayers).union(ReviewLayer.alwaysVisibleCategories)
        XCTAssertEqual(all, ["walls", "doors", "windows", "openings", "floor", "furniture", "chairs", "samplers", "hvac", "airflow", "measurements", "referencePoints"])
    }

    func testVisibilityDefaults() {
        let visibility = ReviewLayerVisibility()
        XCTAssertTrue(visibility.isVisible(.walls))
        XCTAssertFalse(visibility.isVisible(.airflow))
    }

    func testCategoryVisibilityFollowsItsLayer() {
        var visibility = ReviewLayerVisibility()
        visibility.set(.doors, visible: false)
        XCTAssertFalse(visibility.isCategoryVisible("openings"))
        XCTAssertFalse(visibility.isCategoryVisible("doors"))
        XCTAssertTrue(visibility.isCategoryVisible("walls"))
        XCTAssertTrue(visibility.isCategoryVisible("measurements"))
    }
}
