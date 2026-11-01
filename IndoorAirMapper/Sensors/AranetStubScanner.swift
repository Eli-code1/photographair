#if DEBUG
import Foundation
import IndoorAirMapperCore
import Observation

/// UI tests only (`-uiTestingAranetStub`): two sensors in range at once, announcing a new reading
/// every page minute (`CO2Clock`; a real second with `-uiTestingCO2FastClock`). "Aranet4 2A7F1"
/// shares nothing and logs every 5 minutes until it's prepared. The log is one reading a minute over the last two
/// hours with a breath spike four to seven minutes before the download, so a session that ran
/// long enough shows flagged minutes. Nothing reaches the radio.
@MainActor @Observable final class AranetStubScanner: CO2SensorScanning {
    static let launchArgument = "-uiTestingAranetStub"
    /// The log rises smoothly from 600 to 1200 ppm, every value different and no breath spike, so a
    /// reading has every minute kept and enough change for the fresh air fit.
    static let co2MovesArgument = "-uiTestingCO2Moves"

    private(set) var access: CO2SensorAccess = .unknown
    private(set) var sensorsInRange: [CO2SensorInRange] = []
    @ObservationIgnored var onAdvertisement: ((CO2SensorInRange) -> Void)?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var intervals: [String: Int] = ["Aranet4 12345": 60, "Aranet4 2A7F1": 300]
    @ObservationIgnored private var sharing: Set<String> = ["Aranet4 12345"]
    @ObservationIgnored private var tick = 0

    func startScanning(askingPermission: Bool) {
        access = .ready
        announce()
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(CO2Clock.realSeconds(60)))
                guard !Task.isCancelled else { return }
                self?.announce()
            }
        }
    }

    func stopScanning() {
        ticker?.cancel()
        ticker = nil
    }

    private func announce() {
        tick += 1
        let now = CO2Clock.now()
        sensorsInRange = [
            CO2SensorInRange(name: "Aranet4 12345", peripheralID: "STUB-1", reading: reading(co2: 612 + (tick % 4) * 3, age: 5, sensor: "Aranet4 12345"), sharesReadings: true, seenAt: now, firmwareVersion: "1.3.5"),
            CO2SensorInRange(name: "Aranet4 2A7F1", peripheralID: "STUB-2", reading: sharing.contains("Aranet4 2A7F1") ? reading(co2: 845, age: 30, sensor: "Aranet4 2A7F1") : nil, sharesReadings: sharing.contains("Aranet4 2A7F1"), seenAt: now, firmwareVersion: "1.3.5"),
        ]
        for sensor in sensorsInRange { onAdvertisement?(sensor) }
    }

    func fetchHistory(of sensorID: String) async throws -> [CO2Reading] {
        let now = CO2Clock.now()
        if ProcessInfo.processInfo.arguments.contains(Self.co2MovesArgument) {
            let timeConstant = 120.0
            return (0..<120).map { index in
                let rise = (1 - exp(-Double(index) / timeConstant)) / (1 - exp(-119 / timeConstant))
                let time = now.addingTimeInterval(Double((index - 120) * 60))
                return CO2Reading(time: time, co2PPM: Int((600 + 600 * rise).rounded()), temperatureCelsius: 21.5, humidityPercent: 45, pressureHPa: 1010.2, sensorID: sensorID, source: .history)
            }
        }
        let spike = [-7: 790, -6: 770, -5: 720, -4: 680]
        return (0..<120).map { index in
            let minutesBefore = index - 120
            let co2 = spike[minutesBefore] ?? (600 + (index % 4) * 3)
            return CO2Reading(time: now.addingTimeInterval(Double(minutesBefore * 60)), co2PPM: co2, temperatureCelsius: 21.5, humidityPercent: 45, pressureHPa: 1010.2, sensorID: sensorID, source: .history)
        }
    }

    func prepare(_ sensorID: String) async throws -> AranetSetupOutcome {
        try await Task.sleep(for: .seconds(1))
        intervals[sensorID] = 60
        sharing.insert(sensorID)
        announce()
        return AranetSetupOutcome(smartHomeOn: true, intervalSeconds: 60)
    }

    private func reading(co2: Int, age: Int, sensor: String) -> AranetReading {
        AranetReading(co2PPM: co2, temperatureCelsius: 21.5, humidityPercent: 45, pressureHPa: 1010.2, batteryPercent: 80, statusColor: 1, intervalSeconds: intervals[sensor], ageSeconds: age)
    }
}
#endif
