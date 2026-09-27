import XCTest
@testable import IndoorAirMapperCore

final class SchemaVersionTests: XCTestCase {
    func testCurrentSchemaVersionIsOne() {
        XCTAssertEqual(SchemaVersion.current, 1)
    }

    func testCoordinateUnitsAreMeters() {
        XCTAssertEqual(CoordinateUnits.meters, "meters")
    }
}
