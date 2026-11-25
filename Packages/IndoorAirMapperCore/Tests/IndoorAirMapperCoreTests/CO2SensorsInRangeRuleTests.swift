import XCTest
@testable import IndoorAirMapperCore

/// Audit CO2UI-11: a sensor switched off or carried away stayed in the list with its last number for as long as the
/// app ran, also with Bluetooth off.
final class CO2SensorsInRangeRuleTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testASensorNotHeardForFiveMinutesIsGone() {
        XCTAssertTrue(CO2SensorsInRangeRule.isCurrent(seenAt: now.addingTimeInterval(-299), now: now, radioIsOn: true))
        XCTAssertFalse(CO2SensorsInRangeRule.isCurrent(seenAt: now.addingTimeInterval(-300), now: now, radioIsOn: true))
    }

    func testWithBluetoothOffNoSensorIsInRange() {
        XCTAssertFalse(CO2SensorsInRangeRule.isCurrent(seenAt: now, now: now, radioIsOn: false))
    }
}
