import XCTest
@testable import IndoorAirMapperCore

final class ReviewLayerTests: XCTestCase {
    /// Spec §54: everything on except the airflow estimate. Task 45 puts chairs apart from furniture.
    func testTogglesWithSpecDefaults() {
        XCTAssertEqual(ReviewLayer.allCases.map(\.title), ["Walls", "Doors", "Windows", "Furniture", "Chairs", "Samplers", "Vents", "CO2 sensors", "Airflow estimate"])
        XCTAssertEqual(ReviewLayer.allCases.filter { !$0.isVisibleByDefault }, [.airflow])
    }

    func testEverySceneCategoryBelongsToExactlyOneLayerOrIsAlwaysShown() {
        let fromLayers = ReviewLayer.allCases.flatMap(\.sceneCategories)
        XCTAssertEqual(Set(fromLayers).count, fromLayers.count, "No category is switched by two toggles.")
        let all = Set(fromLayers).union(ReviewLayer.alwaysVisibleCategories)
        XCTAssertEqual(all, ["walls", "doors", "windows", "openings", "floor", "furniture", "chairs", "samplers", "hvac", "co2Sensors", "airflow", "measurements", "referencePoints"])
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

    /// A room with no placed CO2 sensor has the same Show menu as before; airflow has its own tab.
    func testTheShowMenuNamesCO2SensorsOnlyWhenTheRoomHasOne() {
        XCTAssertEqual(ReviewLayer.showMenuLayers(hasCO2Sensors: false), [.walls, .doors, .windows, .furniture, .chairs, .samplers, .hvac])
        XCTAssertEqual(ReviewLayer.showMenuLayers(hasCO2Sensors: true), [.walls, .doors, .windows, .furniture, .chairs, .samplers, .hvac, .co2Sensors])
    }

    func testCO2SensorsAreOnByDefaultAndSwitchApart() {
        var visibility = ReviewLayerVisibility()
        XCTAssertTrue(visibility.isCategoryVisible("co2Sensors"))
        visibility.set(.co2Sensors, visible: false)
        XCTAssertFalse(visibility.isCategoryVisible("co2Sensors"))
        XCTAssertTrue(visibility.isCategoryVisible("samplers"))
        XCTAssertTrue(visibility.isCategoryVisible("hvac"))
    }
}
