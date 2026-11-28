import Foundation

/// Task 82: the Bluetooth facts of the Aranet4 as the community documented them. Aranet publishes
/// no interface; these numbers are the ones of the Python `aranet4` client
/// (github.com/Anrijs/Aranet4-Python, `aranet4/client.py` and `docs/UUIDs.md`, read on
/// 2026-10-19 at commit 414079c). The byte layouts are with `AranetReading` and `AranetHistory`.
public enum AranetBluetooth {
    /// The Bluetooth company identifier of SAF Tehnika, the maker. The advertisement's manufacturer
    /// data starts with it, little endian: 0x02, 0x07.
    public static let companyID: UInt16 = 0x0702

    /// The sensor's service from firmware 1.2.0 on (a 16-bit UUID), and the one until then. The
    /// advertisement names one of the two.
    public static let serviceUUID = "FCE0"
    public static let legacyServiceUUID = "f0cd1400-95da-4f4b-9ac8-aa55d312af0c"

    /// Where commands are written: the history request among them.
    public static let commandCharacteristic = "f0cd1402-95da-4f4b-9ac8-aa55d312af0c"
    /// The sensor's settings, read only: Smart Home integration among them (`AranetSetup`).
    public static let sensorStateCharacteristic = "f0cd1401-95da-4f4b-9ac8-aa55d312af0c"
    /// The current reading, 9 bytes.
    public static let currentReadingsCharacteristic = "f0cd1503-95da-4f4b-9ac8-aa55d312af0c"
    /// The current reading with the interval and the age, 13 bytes.
    public static let currentReadingsWithDetailsCharacteristic = "f0cd3001-95da-4f4b-9ac8-aa55d312af0c"
    /// How many readings the sensor holds, an unsigned 16-bit little endian number.
    public static let totalReadingsCharacteristic = "f0cd2001-95da-4f4b-9ac8-aa55d312af0c"
    /// The measurement interval in seconds, unsigned 16-bit little endian.
    public static let intervalCharacteristic = "f0cd2002-95da-4f4b-9ac8-aa55d312af0c"
    /// Seconds since the newest reading, unsigned 16-bit little endian.
    public static let secondsSinceUpdateCharacteristic = "f0cd2004-95da-4f4b-9ac8-aa55d312af0c"
    /// The history, the older way: notifications after a 0x82 command, written only once the sensor says they are on
    /// (`AranetV1LogRead`, task 140).
    public static let historyV1Characteristic = "f0cd2003-95da-4f4b-9ac8-aa55d312af0c"
    /// The history, the newer way: read in chunks after a 0x61 command. Used when present.
    public static let historyV2Characteristic = "f0cd2005-95da-4f4b-9ac8-aa55d312af0c"
    /// The name, "Aranet4 12345", from the generic access service.
    public static let deviceNameCharacteristic = "2A00"

    /// The advertised names of the maker's sensors. Only the first is a CO2 sensor.
    public static let aranet4NamePrefix = "Aranet4"
    public static let otherAranetNamePrefixes = ["Aranet2", "Aranet\u{2622}", "AranetRn"]
}
