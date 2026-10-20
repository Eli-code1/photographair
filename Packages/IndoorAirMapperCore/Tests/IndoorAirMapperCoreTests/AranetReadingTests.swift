import XCTest
@testable import IndoorAirMapperCore

/// Task 82: the bytes of an Aranet4 read as the Python `aranet4` client reads them. The
/// advertisement bytes are the client's own test fixture (tests/test_advertisements.py,
/// TEST_DATA_ARANET_4); the current reading bytes are the values of its tests/test_values.py laid
/// out by the client's struct format `<HHHBBBHH`.
final class AranetReadingTests: XCTestCase {
    /// The company id as Core Bluetooth hands the manufacturer data over, then the client's fixture
    /// `b"!\x05\x03\x01\x00\x05\x00\x01C\x04\x9f\x01\x8b\'5\x0c\x02<\x00\x10\x00U"`.
    static let companyID: [UInt8] = [0x02, 0x07]
    static let advertisementPayload: [UInt8] = [
        0x21, 0x05, 0x03, 0x01, 0x00, 0x05, 0x00, 0x01, 0x43, 0x04, 0x9f, 0x01, 0x8b, 0x27, 0x35, 0x0c, 0x02, 0x3c, 0x00, 0x10, 0x00, 0x55,
    ]
    /// CO2 933, temperature 21.75 (435 twentieths), pressure 1016.5 (10165 tenths), humidity 48,
    /// battery 93, status green, interval 300, age 44.
    static let currentReadingWithDetails: [UInt8] = [0xa5, 0x03, 0xb3, 0x01, 0xb5, 0x27, 0x30, 0x5d, 0x01, 0x2c, 0x01, 0x2c, 0x00]

    func testTheAdvertisementOfTheClientsFixtureReadsAsTheClientReadsIt() throws {
        let advertisement = try XCTUnwrap(AranetAdvertisement.decode(manufacturerData: Data(Self.companyID + Self.advertisementPayload), name: "Aranet4 12345"))
        XCTAssertEqual(advertisement.firmwareVersion, "1.3.5")
        XCTAssertTrue(advertisement.integrationsOn)
        let reading = try XCTUnwrap(advertisement.reading)
        XCTAssertEqual(reading.co2PPM, 1091)
        XCTAssertEqual(try XCTUnwrap(reading.temperatureCelsius), 20.75, accuracy: 0.001)
        XCTAssertEqual(reading.humidityPercent, 53)
        XCTAssertEqual(try XCTUnwrap(reading.pressureHPa), 1012.3, accuracy: 0.001)
        XCTAssertEqual(reading.batteryPercent, 12)
        XCTAssertEqual(reading.statusColor, 2)
        XCTAssertEqual(reading.intervalSeconds, 60)
        XCTAssertEqual(reading.ageSeconds, 16)
    }

    func testAPassiveScanWithoutANameIsReadByItsLength() {
        XCTAssertNotNil(AranetAdvertisement.decode(manufacturerData: Data(Self.companyID + Self.advertisementPayload), name: nil)?.reading)
    }

    func testTheClientsInvalidFixturesGiveNoReading() throws {
        // manufacturer_data_no_integrations: v1.2.0, the flag off, 7 bytes.
        let off = try XCTUnwrap(AranetAdvertisement.decode(manufacturerData: Data(Self.companyID + [0x01, 0x00, 0x02, 0x01, 0x00, 0x00, 0x00]), name: "Aranet4 12345"))
        XCTAssertEqual(off.firmwareVersion, "1.2.0")
        XCTAssertFalse(off.integrationsOn)
        XCTAssertNil(off.reading)
        // manufacturer_data_old_fw: v0.4.10, the flag set, no bytes behind it.
        let old = try XCTUnwrap(AranetAdvertisement.decode(manufacturerData: Data(Self.companyID + [0x21, 0x0a, 0x04, 0x00, 0x00, 0x00, 0x00]), name: "Aranet4 12345"))
        XCTAssertEqual(old.firmwareVersion, "0.4.10")
        XCTAssertFalse(old.integrationsOn)
        XCTAssertNil(old.reading)
        // manufacturer_data_short: the client's fixture without its last two bytes, 20 bytes, short of a reading.
        let short = try XCTUnwrap(AranetAdvertisement.decode(manufacturerData: Data(Self.companyID + Self.advertisementPayload.dropLast(2)), name: "Aranet4 12345"))
        XCTAssertFalse(short.integrationsOn)
        XCTAssertNil(short.reading)
        // manufacturer_data_bad: too short to be anything.
        XCTAssertNil(AranetAdvertisement.decode(manufacturerData: Data(Self.companyID + [0x01, 0x00, 0x02]), name: "Aranet4 12345"))
    }

    func testAnotherCompanyOrAnotherAranetIsNotACO2Sensor() {
        XCTAssertNil(AranetAdvertisement.decode(manufacturerData: Data([0x4c, 0x00] + Self.advertisementPayload), name: "Aranet4 12345"), "Apple's company id")
        // The client's Aranet2 fixture: a type byte in front, 24 bytes, and the name says Aranet2.
        let aranet2: [UInt8] = [0x01, 0x21, 0x04, 0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x99, 0x01, 0x00, 0x00, 0x0a, 0x02, 0x00, 0x3b, 0x09, 0x78, 0x00, 0x52, 0x00, 0x64]
        XCTAssertNil(AranetAdvertisement.decode(manufacturerData: Data(Self.companyID + aranet2), name: "Aranet2 278F8"))
        XCTAssertNil(AranetAdvertisement.decode(manufacturerData: Data(Self.companyID + aranet2), name: nil), "24 bytes is not an Aranet4's length")
    }

    func testTheCurrentReadingWithDetailsReadsAsTheClientsValues() throws {
        let reading = try XCTUnwrap(AranetReading.decodeCurrent(Data(Self.currentReadingWithDetails)))
        XCTAssertEqual(reading.co2PPM, 933)
        XCTAssertEqual(try XCTUnwrap(reading.temperatureCelsius), 21.75, accuracy: 0.001)
        XCTAssertEqual(reading.humidityPercent, 48)
        XCTAssertEqual(try XCTUnwrap(reading.pressureHPa), 1016.5, accuracy: 0.001)
        XCTAssertEqual(reading.batteryPercent, 93)
        XCTAssertEqual(reading.statusColor, 1)
        XCTAssertEqual(reading.intervalSeconds, 300)
        XCTAssertEqual(reading.ageSeconds, 44)
        let now = Date(timeIntervalSince1970: 1_792_000_044.7)
        XCTAssertEqual(reading.measuredAt(now: now), Date(timeIntervalSince1970: 1_792_000_000))
    }

    func testThePlainCurrentReadingHasNoIntervalAndNoAge() throws {
        let reading = try XCTUnwrap(AranetReading.decodeCurrent(Data(Self.currentReadingWithDetails.prefix(9))))
        XCTAssertEqual(reading.co2PPM, 933)
        XCTAssertNil(reading.intervalSeconds)
        XCTAssertNil(reading.ageSeconds)
        XCTAssertNil(reading.measuredAt(now: Date()))
        XCTAssertNil(AranetReading.decodeCurrent(Data(Self.currentReadingWithDetails.prefix(8))))
    }

    func testTheInvalidFlagsOfTheClientMeanNoValue() throws {
        // CO2 and pressure bit 15, temperature bit 14, humidity above a byte.
        var bytes = Self.currentReadingWithDetails
        bytes[1] |= 0x80
        bytes[3] |= 0x40
        bytes[5] |= 0x80
        let reading = try XCTUnwrap(AranetReading.decodeCurrent(Data(bytes)))
        XCTAssertNil(reading.co2PPM)
        XCTAssertNil(reading.temperatureCelsius)
        XCTAssertNil(reading.pressureHPa)
        XCTAssertEqual(reading.humidityPercent, 48)
        XCTAssertNil(AranetValue.humidity(0x0130))
    }

    func testTheFactsAreTheClients() {
        XCTAssertEqual(AranetBluetooth.companyID, 0x0702)
        XCTAssertEqual(AranetBluetooth.legacyServiceUUID, "f0cd1400-95da-4f4b-9ac8-aa55d312af0c")
        XCTAssertEqual(AranetBluetooth.serviceUUID, "FCE0")
        XCTAssertEqual(AranetBluetooth.currentReadingsCharacteristic, "f0cd1503-95da-4f4b-9ac8-aa55d312af0c")
        XCTAssertEqual(AranetBluetooth.currentReadingsWithDetailsCharacteristic, "f0cd3001-95da-4f4b-9ac8-aa55d312af0c")
        XCTAssertEqual(AranetBluetooth.commandCharacteristic, "f0cd1402-95da-4f4b-9ac8-aa55d312af0c")
        XCTAssertEqual(AranetBluetooth.historyV2Characteristic, "f0cd2005-95da-4f4b-9ac8-aa55d312af0c")
        XCTAssertEqual(AranetBluetooth.historyV1Characteristic, "f0cd2003-95da-4f4b-9ac8-aa55d312af0c")
        XCTAssertEqual(AranetBluetooth.totalReadingsCharacteristic, "f0cd2001-95da-4f4b-9ac8-aa55d312af0c")
        XCTAssertEqual(AranetBluetooth.intervalCharacteristic, "f0cd2002-95da-4f4b-9ac8-aa55d312af0c")
        XCTAssertEqual(AranetBluetooth.secondsSinceUpdateCharacteristic, "f0cd2004-95da-4f4b-9ac8-aa55d312af0c")
    }
}
