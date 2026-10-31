import XCTest
@testable import IndoorAirMapperCore

/// The owner, 2026-10-31: the app turns on the sensor's Smart Home integration and sets how often
/// it saves, with no buttons. The bytes are the community client's (`aranet4/client.py`,
/// `set_home_integration_enabled` and `SensorState.decode`).
final class AranetSetupTests: XCTestCase {
    func testTheCommandIsNinetyOneHexThenOne() {
        XCTAssertEqual(AranetSetup.turnOnSmartHome, Data([0x91, 0x01]))
    }

    func testTheStateCharacteristicIsTheClients() {
        XCTAssertEqual(AranetBluetooth.sensorStateCharacteristic, "f0cd1401-95da-4f4b-9ac8-aa55d312af0c")
    }

    /// The top bit of the state's third byte.
    func testSmartHomeIsReadFromTheThirdByte() {
        XCTAssertEqual(AranetSetup.smartHomeIsOn(state: Data([0xF1, 0x00, 0x80, 0x00])), true)
        XCTAssertEqual(AranetSetup.smartHomeIsOn(state: Data([0xF1, 0xFF, 0x7F, 0x00])), false)
        XCTAssertNil(AranetSetup.smartHomeIsOn(state: Data([0xF1, 0x00])))
    }

    func testASensorNeedsSetupUnlessItSharesAndSavesEveryMinute() {
        XCTAssertFalse(AranetSetup.isNeeded(sharesReadings: true, intervalSeconds: 60))
        XCTAssertTrue(AranetSetup.isNeeded(sharesReadings: true, intervalSeconds: 300))
        XCTAssertTrue(AranetSetup.isNeeded(sharesReadings: false, intervalSeconds: nil))
        XCTAssertTrue(AranetSetup.isNeeded(sharesReadings: true, intervalSeconds: nil))
    }

    func testTheWords() {
        XCTAssertEqual(CO2SessionText.youCanGo, "You can go now: leave the sensor where it is and come back within 3 days to tap Stop.")
        XCTAssertEqual(CO2SessionText.gettingSensorReady, "Getting the sensor ready")
        XCTAssertEqual(CO2SessionText.setupNotDone, "The sensor didn't get set up this time: stay within a few meters of it and tap Try again.")
        XCTAssertEqual(CO2SessionText.tryAgain, "Try again")
        XCTAssertEqual(CO2SensorText.inRangeValue(co2PPM: nil, sharesReadings: false), "no reading yet")
    }
}
