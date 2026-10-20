import Foundation

/// The raw numbers of the Aranet4 and what they mean, as `CurrentReading._set` of the Python
/// client has it. A number with its invalid flag set is what the sensor stores while it
/// calibrates; it is nil here.
enum AranetValue {
    /// Bit 15 set means no value.
    static func co2(_ raw: UInt16) -> Int? {
        raw >> 15 == 1 ? nil : Int(raw)
    }

    /// Twentieths of a degree Celsius; bit 14 set means no value.
    static func temperature(_ raw: UInt16) -> Double? {
        (raw >> 14) & 1 == 1 ? nil : Double(raw) * 0.05
    }

    /// Tenths of a hectopascal; bit 15 set means no value.
    static func pressure(_ raw: UInt16) -> Double? {
        raw >> 15 == 1 ? nil : Double(raw) * 0.1
    }

    /// Whole percent in one byte; anything above a byte means no value.
    static func humidity(_ raw: UInt16) -> Double? {
        raw >> 8 != 0 ? nil : Double(raw)
    }

    static func uint16(_ data: Data, at offset: Int) -> UInt16 {
        let bytes = Array(data)
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }
}

/// One reading of an Aranet4 as the sensor sends it. Over a connection the current values are
/// 9 bytes (`f0cd1503`) or 13 with the interval and the age (`f0cd3001`), little endian, in this
/// order (the client's `<HHHBBB` and `<HHHBBBHH`): CO2 ppm (2 bytes), temperature in twentieths
/// of a degree (2), pressure in tenths of a hPa (2), humidity percent (1), battery percent (1),
/// the status color (1: green, 2: yellow, 3: red), then the interval in seconds (2) and the age
/// of the reading in seconds (2). The advertisement carries the same fields (`AranetAdvertisement`).
public struct AranetReading: Equatable, Sendable {
    public var co2PPM: Int?
    public var temperatureCelsius: Double?
    public var humidityPercent: Double?
    public var pressureHPa: Double?
    public var batteryPercent: Int
    public var statusColor: Int
    /// The measurement interval in seconds; nil from the 9 byte reading.
    public var intervalSeconds: Int?
    /// Seconds since the sensor took this reading; nil from the 9 byte reading.
    public var ageSeconds: Int?

    public static let plainByteCount = 9
    public static let detailedByteCount = 13

    public init(co2PPM: Int?, temperatureCelsius: Double?, humidityPercent: Double?, pressureHPa: Double?, batteryPercent: Int, statusColor: Int, intervalSeconds: Int?, ageSeconds: Int?) {
        self.co2PPM = co2PPM
        self.temperatureCelsius = temperatureCelsius
        self.humidityPercent = humidityPercent
        self.pressureHPa = pressureHPa
        self.batteryPercent = batteryPercent
        self.statusColor = statusColor
        self.intervalSeconds = intervalSeconds
        self.ageSeconds = ageSeconds
    }

    /// The bytes of the current reading characteristic, 9 or 13 (more is ignored).
    public static func decodeCurrent(_ data: Data) -> AranetReading? {
        guard data.count >= plainByteCount else { return nil }
        return decodeFields(Data(data), at: 0, withDetails: data.count >= detailedByteCount)
    }

    /// The fields from `offset` on, in the order above.
    static func decodeFields(_ data: Data, at offset: Int, withDetails: Bool) -> AranetReading? {
        let needed = offset + (withDetails ? detailedByteCount : plainByteCount)
        guard data.count >= needed else { return nil }
        let bytes = Array(data)
        return AranetReading(
            co2PPM: AranetValue.co2(AranetValue.uint16(data, at: offset)),
            temperatureCelsius: AranetValue.temperature(AranetValue.uint16(data, at: offset + 2)),
            humidityPercent: AranetValue.humidity(UInt16(bytes[offset + 6])),
            pressureHPa: AranetValue.pressure(AranetValue.uint16(data, at: offset + 4)),
            batteryPercent: Int(bytes[offset + 7]),
            statusColor: Int(bytes[offset + 8]),
            intervalSeconds: withDetails ? Int(AranetValue.uint16(data, at: offset + 9)) : nil,
            ageSeconds: withDetails ? Int(AranetValue.uint16(data, at: offset + 11)) : nil
        )
    }

    /// When the sensor took the reading: `now` less the age, whole seconds. Nil without an age.
    public func measuredAt(now: Date) -> Date? {
        guard let ageSeconds else { return nil }
        return Date(timeIntervalSince1970: (now.timeIntervalSince1970 - Double(ageSeconds)).rounded(.down))
    }
}

/// What an Aranet4 says in its Bluetooth advertisement. With "Smart Home integration" on (set in
/// the Aranet app, firmware 1.2.0 or later) the current reading is in it, so the iPad reads the
/// sensor without connecting.
///
/// The manufacturer data (company 0x0702) is, after the two bytes of the company id: the flags
/// (bit 0 disconnected, bits 2 and 3 the calibration state, bit 4 firmware update, bit 5 Smart
/// Home integration on), the firmware version as patch, minor, major, four bytes the client does
/// not read, then from byte 8 the reading in the layout of `AranetReading` with the interval
/// and the age, and one counter byte: 22 bytes in all, 7 when the integration is off. The other
/// Aranet sensors put a type byte in front and are not CO2 sensors; they are left out here, as
/// the client does by the name, or by the length when a passive scan brought no name.
public struct AranetAdvertisement: Equatable, Sendable {
    public var firmwareVersion: String
    public var integrationsOn: Bool
    public var reading: AranetReading?

    public static let payloadByteCount = 22
    public static let shortPayloadByteCount = 7
    static let readingOffset = 8

    public init(firmwareVersion: String, integrationsOn: Bool, reading: AranetReading?) {
        self.firmwareVersion = firmwareVersion
        self.integrationsOn = integrationsOn
        self.reading = reading
    }

    /// Nil when the data is not an Aranet4's: another company, another Aranet, too short.
    public static func decode(manufacturerData: Data, name: String?) -> AranetAdvertisement? {
        let bytes = Array(manufacturerData)
        guard bytes.count >= 2, bytes[0] == UInt8(AranetBluetooth.companyID & 0xFF), bytes[1] == UInt8(AranetBluetooth.companyID >> 8) else { return nil }
        let payload = Data(bytes.dropFirst(2))
        guard payload.count >= 5 else { return nil }
        if let name {
            if AranetBluetooth.otherAranetNamePrefixes.contains(where: { name.hasPrefix($0) }) { return nil }
            if !name.hasPrefix(AranetBluetooth.aranet4NamePrefix), ![shortPayloadByteCount, payloadByteCount].contains(payload.count) { return nil }
        } else if ![shortPayloadByteCount, payloadByteCount].contains(payload.count) {
            return nil
        }
        let flags = payload[payload.startIndex]
        let version = "\(payload[payload.startIndex + 3]).\(payload[payload.startIndex + 2]).\(payload[payload.startIndex + 1])"
        let integrationsOn = flags & (1 << 5) != 0
        guard integrationsOn else { return AranetAdvertisement(firmwareVersion: version, integrationsOn: false, reading: nil) }
        guard let reading = AranetReading.decodeFields(payload, at: readingOffset, withDetails: true) else {
            // The flag says on, the bytes are not there (an older firmware): the client calls that off.
            return AranetAdvertisement(firmwareVersion: version, integrationsOn: false, reading: nil)
        }
        return AranetAdvertisement(firmwareVersion: version, integrationsOn: true, reading: reading)
    }
}
