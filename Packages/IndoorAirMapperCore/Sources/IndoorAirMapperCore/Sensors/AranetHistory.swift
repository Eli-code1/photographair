import Foundation

/// The parameters of the sensor's log, with the codes the sensor knows them by (the client's
/// `Param`). Humidity is one byte per value in the log, the others two.
public enum AranetHistoryParameter: UInt8, CaseIterable, Sendable {
    case temperature = 1, humidity = 2, pressure = 3, co2 = 4

    public var valueByteCount: Int {
        self == .humidity ? 1 : 2
    }
}

/// The commands that ask for the log, written to the command characteristic.
public enum AranetHistoryCommand {
    static let v2Header: UInt8 = 0x61
    static let v1Header: UInt8 = 0x82

    /// `<BBH`: 0x61, the parameter, the first index (the log counts from 1). The log is then read
    /// from the V2 characteristic in chunks until the last index arrives.
    public static func v2(_ parameter: AranetHistoryParameter, start: Int = 1) -> Data {
        let start = UInt16(clamping: max(start, 1))
        return Data([v2Header, parameter.rawValue, UInt8(start & 0xFF), UInt8(start >> 8)])
    }

    /// `<BBHHH`: 0x82, the parameter, two zero bytes, the first and the last index. The V1
    /// characteristic then notifies the values.
    public static func v1(_ parameter: AranetHistoryParameter, start: Int = 1, end: Int = 0xFFFF) -> Data {
        let start = UInt16(clamping: max(start, 1))
        let end = UInt16(clamping: end)
        return Data([v1Header, parameter.rawValue, 0, 0, UInt8(start & 0xFF), UInt8(start >> 8), UInt8(end & 0xFF), UInt8(end >> 8)])
    }
}

/// One chunk of the log as the sensor sends it. V2 (a read): a 10 byte header `<BHHHHB`, the
/// parameter, the interval in seconds, the total number of readings, the age of the newest in
/// seconds, the index of the first value here (from 1) and how many follow; then the values.
/// V1 (a notification): a 4 byte header `<BHB`, the parameter, the first index, the count; then
/// the values. Values are little endian, raw, as `AranetValue` reads them.
public struct AranetHistoryChunk: Equatable, Sendable {
    public var parameter: AranetHistoryParameter
    public var intervalSeconds: Int?
    public var totalReadings: Int?
    public var ageSeconds: Int?
    /// The index of the first value, counting from 1.
    public var start: Int
    public var values: [UInt16]

    public static let v2HeaderByteCount = 10
    public static let v1HeaderByteCount = 4

    public init(parameter: AranetHistoryParameter, intervalSeconds: Int?, totalReadings: Int?, ageSeconds: Int?, start: Int, values: [UInt16]) {
        self.parameter = parameter
        self.intervalSeconds = intervalSeconds
        self.totalReadings = totalReadings
        self.ageSeconds = ageSeconds
        self.start = start
        self.values = values
    }

    public static func decodeV2(_ data: Data) -> AranetHistoryChunk? {
        let bytes = Array(data)
        guard bytes.count >= v2HeaderByteCount, let parameter = AranetHistoryParameter(rawValue: bytes[0]) else { return nil }
        let data = Data(bytes)
        let count = Int(bytes[9])
        return AranetHistoryChunk(
            parameter: parameter,
            intervalSeconds: Int(AranetValue.uint16(data, at: 1)),
            totalReadings: Int(AranetValue.uint16(data, at: 3)),
            ageSeconds: Int(AranetValue.uint16(data, at: 5)),
            start: Int(AranetValue.uint16(data, at: 7)),
            values: values(in: bytes, from: v2HeaderByteCount, count: count, width: parameter.valueByteCount)
        )
    }

    public static func decodeV1(_ data: Data) -> AranetHistoryChunk? {
        let bytes = Array(data)
        guard bytes.count >= v1HeaderByteCount, let parameter = AranetHistoryParameter(rawValue: bytes[0]) else { return nil }
        let count = Int(bytes[3])
        return AranetHistoryChunk(
            parameter: parameter, intervalSeconds: nil, totalReadings: nil, ageSeconds: nil,
            start: Int(AranetValue.uint16(Data(bytes), at: 1)),
            values: values(in: bytes, from: v1HeaderByteCount, count: count, width: parameter.valueByteCount)
        )
    }

    /// At most `count` values; a trailing part value is dropped, as the client trims it.
    private static func values(in bytes: [UInt8], from offset: Int, count: Int, width: Int) -> [UInt16] {
        let available = (bytes.count - offset) / width
        return (0..<min(count, max(available, 0))).map { index in
            let at = offset + index * width
            return width == 1 ? UInt16(bytes[at]) : UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8
        }
    }
}

/// One reading of the sensor's log with its time.
public struct AranetHistoryEntry: Equatable, Sendable {
    public var time: Date
    public var co2PPM: Int?
    public var temperatureCelsius: Double?
    public var humidityPercent: Double?
    public var pressureHPa: Double?
}

/// Collects the chunks of a download, one parameter after another, and gives the log as
/// readings with their times. The sensor holds `totalReadings` readings `intervalSeconds` apart;
/// the newest was taken `ageSeconds` before now. So, as the client's `_log_times` has it, the
/// first reading was at now minus ((total minus 1) times the interval plus the age), and reading
/// i is i intervals later.
public struct AranetHistory: Equatable, Sendable {
    public var totalReadings: Int
    public var intervalSeconds: Int
    public var ageSeconds: Int
    private var raw: [AranetHistoryParameter: [UInt16?]] = [:]

    public init(totalReadings: Int, intervalSeconds: Int, ageSeconds: Int) {
        self.totalReadings = max(totalReadings, 0)
        self.intervalSeconds = intervalSeconds
        self.ageSeconds = ageSeconds
    }

    /// From the header of a V2 chunk.
    public init?(firstChunk: AranetHistoryChunk) {
        guard let total = firstChunk.totalReadings, let interval = firstChunk.intervalSeconds, let age = firstChunk.ageSeconds else { return nil }
        self.init(totalReadings: total, intervalSeconds: interval, ageSeconds: age)
    }

    /// Puts the chunk's values at their indices. Values past the end are dropped. Returns how
    /// many indices were new.
    @discardableResult
    public mutating func add(_ chunk: AranetHistoryChunk) -> Int {
        var slots = raw[chunk.parameter] ?? Array(repeating: nil, count: totalReadings)
        var added = 0
        for (offset, value) in chunk.values.enumerated() {
            let index = chunk.start - 1 + offset
            guard index >= 0, index < totalReadings else { continue }
            if slots[index] == nil { added += 1 }
            slots[index] = value
        }
        raw[chunk.parameter] = slots
        return added
    }

    public func received(_ parameter: AranetHistoryParameter) -> Int {
        (raw[parameter] ?? []).compactMap { $0 }.count
    }

    /// Every index of the parameter has arrived.
    public func isComplete(_ parameter: AranetHistoryParameter) -> Bool {
        received(parameter) == totalReadings
    }

    /// Every parameter has every index: nothing is missing from the download.
    public var isWhole: Bool {
        AranetHistoryParameter.allCases.allSatisfy(isComplete)
    }

    /// Audit H5: whether a download can be kept. Setup (`wholeOnly`) needs every parameter, because the
    /// sensor's copy is about to be rearranged. Any other download needs every CO2 value: one that came
    /// back short on CO2 would be kept as if whole, and the reading would never ask the sensor again. A
    /// short temperature, humidity or pressure still keeps the CO2.
    public func canBeKept(wholeOnly: Bool) -> Bool {
        wholeOnly ? isWhole : isComplete(.co2)
    }

    /// The index, from 1, that a next request should start at: the first one not received.
    public func nextStart(_ parameter: AranetHistoryParameter) -> Int {
        let slots = raw[parameter] ?? []
        return (slots.firstIndex { $0 == nil } ?? slots.count) + 1
    }

    public func times(now: Date) -> [Date] {
        guard totalReadings > 0 else { return [] }
        let first = now.timeIntervalSince1970.rounded(.down) - Double((totalReadings - 1) * intervalSeconds + ageSeconds)
        return (0..<totalReadings).map { Date(timeIntervalSince1970: first + Double($0 * intervalSeconds)) }
    }

    /// The log as readings, oldest first. A parameter that was not downloaded is nil throughout;
    /// an entry with no value at all is left out.
    public func entries(now: Date) -> [AranetHistoryEntry] {
        let times = times(now: now)
        return times.indices.compactMap { index in
            let entry = AranetHistoryEntry(
                time: times[index],
                co2PPM: value(.co2, index).flatMap(AranetValue.co2),
                temperatureCelsius: value(.temperature, index).flatMap(AranetValue.temperature),
                humidityPercent: value(.humidity, index).flatMap(AranetValue.humidity),
                pressureHPa: value(.pressure, index).flatMap(AranetValue.pressure)
            )
            let hasAValue = entry.co2PPM != nil || entry.temperatureCelsius != nil || entry.humidityPercent != nil || entry.pressureHPa != nil
            return hasAValue ? entry : nil
        }
    }

    private func value(_ parameter: AranetHistoryParameter, _ index: Int) -> UInt16? {
        guard let slots = raw[parameter], index < slots.count else { return nil }
        return slots[index]
    }
}
