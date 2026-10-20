#if DEBUG
import Foundation
import IndoorAirMapperCore
import Observation

/// UI tests only (`-uiTestingAranetStub`): two sensors in range at once, and a log of twelve
/// readings over the last hour on "Fetch history". Nothing reaches the radio.
@MainActor @Observable final class AranetStubScanner: CO2SensorScanning {
    static let launchArgument = "-uiTestingAranetStub"

    private(set) var access: CO2SensorAccess = .unknown
    private(set) var sensorsInRange: [CO2SensorInRange] = []
    @ObservationIgnored var onAdvertisement: ((CO2SensorInRange) -> Void)?

    func startScanning(askingPermission: Bool) {
        access = .ready
        let now = Date()
        sensorsInRange = [
            CO2SensorInRange(name: "Aranet4 12345", peripheralID: "STUB-1", reading: Self.reading(co2: 612, age: 120), sharesReadings: true, seenAt: now, firmwareVersion: "1.3.5"),
            CO2SensorInRange(name: "Aranet4 2A7F1", peripheralID: "STUB-2", reading: Self.reading(co2: 845, age: 30), sharesReadings: true, seenAt: now, firmwareVersion: "1.3.5"),
        ]
        for sensor in sensorsInRange { onAdvertisement?(sensor) }
    }

    func stopScanning() {}

    func fetchHistory(of sensorID: String) async throws -> [CO2Reading] {
        let now = Date()
        return (0..<12).map { index in
            CO2Reading(time: now.addingTimeInterval(Double(-3600 + index * 300)), co2PPM: 600 + index * 8, temperatureCelsius: 21.5, humidityPercent: 45, pressureHPa: 1010.2, sensorID: sensorID, source: .history)
        }
    }

    private static func reading(co2: Int, age: Int) -> AranetReading {
        AranetReading(co2PPM: co2, temperatureCelsius: 21.5, humidityPercent: 45, pressureHPa: 1010.2, batteryPercent: 80, statusColor: 1, intervalSeconds: 300, ageSeconds: age)
    }
}
#endif
