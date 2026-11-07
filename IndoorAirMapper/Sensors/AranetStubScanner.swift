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
    /// The log is `CO2MovingTestCurve`: a rise while people are in, then a decay after they leave, with no
    /// breath spike, so a reading has every minute kept and the fresh air fit can tell the air from the
    /// breathing once the test enters the people.
    static let co2MovesArgument = "-uiTestingCO2Moves"
    /// Followed by a number: this many log downloads fail, whoever asks for them, then they work.
    static let logFailsArgument = "-uiTestingAranetLogFails"
    /// Task b85: a log read takes a few seconds and reports how far it has got, so a test can see the bar.
    static let slowLogArgument = "-uiTestingAranetSlowLog"
    /// Task b85: the sensor is heard but its announcements carry no reading, so a running reading has a gap
    /// that only its log can fill.
    static let noLiveArgument = "-uiTestingAranetNoLive"
    /// No sensor is heard, as when the person has walked away from it.
    static let silentArgument = "-uiTestingAranetSilent"

    private(set) var access: CO2SensorAccess = .unknown
    private(set) var sensorsInRange: [CO2SensorInRange] = []
    @ObservationIgnored var onAdvertisement: ((CO2SensorInRange) -> Void)?
    private(set) var logProgress: CO2LogProgress?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var intervals: [String: Int] = ["Aranet4 12345": 60, "Aranet4 2A7F1": 300]
    @ObservationIgnored private var sharing: Set<String> = ["Aranet4 12345"]
    @ObservationIgnored private var tick = 0
    @ObservationIgnored private var logFailuresLeft: Int = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: AranetStubScanner.logFailsArgument), arguments.indices.contains(index + 1) else { return 0 }
        return Int(arguments[index + 1]) ?? 0
    }()

    func startScanning(askingPermission: Bool) {
        access = .ready
        if ProcessInfo.processInfo.arguments.contains(Self.silentArgument) { return }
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
        let live = !ProcessInfo.processInfo.arguments.contains(Self.noLiveArgument)
        sensorsInRange = [
            CO2SensorInRange(name: "Aranet4 12345", peripheralID: "STUB-1", reading: live ? reading(co2: 612 + (tick % 4) * 3, age: 5, sensor: "Aranet4 12345") : nil, sharesReadings: true, seenAt: now, firmwareVersion: "1.3.5"),
            CO2SensorInRange(name: "Aranet4 2A7F1", peripheralID: "STUB-2", reading: sharing.contains("Aranet4 2A7F1") ? reading(co2: 845, age: 30, sensor: "Aranet4 2A7F1") : nil, sharesReadings: sharing.contains("Aranet4 2A7F1"), seenAt: now, firmwareVersion: "1.3.5"),
        ]
        for sensor in sensorsInRange { onAdvertisement?(sensor) }
    }

    func fetchHistory(of sensorID: String) async throws -> [CO2Reading] {
        if logFailuresLeft > 0 {
            logFailuresLeft -= 1
            throw CO2SensorError.noLog
        }
        if ProcessInfo.processInfo.arguments.contains(Self.slowLogArgument) {
            defer { logProgress = nil }
            logProgress = .starting
            try await Task.sleep(for: .milliseconds(600))
            let total = 120, parameters = AranetHistoryParameter.allCases.count
            for step in 1...8 {
                logProgress = CO2LogProgress(received: total * parameters * step / 8, total: total, parameters: parameters)
                try await Task.sleep(for: .milliseconds(500))
            }
        }
        let now = CO2Clock.now()
        if ProcessInfo.processInfo.arguments.contains(Self.co2MovesArgument) {
            let curve = CO2MovingTestCurve.logPPM
            return curve.indices.map { index in
                let time = now.addingTimeInterval(Double((index - curve.count) * 60))
                return CO2Reading(time: time, co2PPM: Int(curve[index].rounded()), temperatureCelsius: 21.5, humidityPercent: 45, pressureHPa: 1010.2, sensorID: sensorID, source: .history)
            }
        }
        let spike = [-7: 790, -6: 770, -5: 720, -4: 680]
        return (0..<120).map { index in
            let minutesBefore = index - 120
            let co2 = spike[minutesBefore] ?? (600 + (index % 4) * 3)
            return CO2Reading(time: now.addingTimeInterval(Double(minutesBefore * 60)), co2PPM: co2, temperatureCelsius: 21.5, humidityPercent: 45, pressureHPa: 1010.2, sensorID: sensorID, source: .history)
        }
    }

    func prepare(_ sensorID: String, keepLog: @MainActor ([CO2Reading]) async throws -> Void) async throws -> AranetSetupOutcome {
        try await Task.sleep(for: .seconds(1))
        sharing.insert(sensorID)
        let change = try await AranetSetup.changeInterval(
            from: intervals[sensorID] ?? AranetInterval.wantedSeconds,
            downloadLog: { try await self.fetchHistory(of: sensorID) },
            keepLog: keepLog,
            writeInterval: {
                self.intervals[sensorID] = AranetInterval.wantedSeconds
                return AranetInterval.wantedSeconds
            }
        )
        announce()
        return AranetSetupOutcome(smartHomeOn: true, intervalSeconds: change.intervalSeconds, readingsDownloaded: change.readingsDownloaded, logRefusal: change.refusal)
    }

    private func reading(co2: Int, age: Int, sensor: String) -> AranetReading {
        AranetReading(co2PPM: co2, temperatureCelsius: 21.5, humidityPercent: 45, pressureHPa: 1010.2, batteryPercent: 80, statusColor: 1, intervalSeconds: intervals[sensor], ageSeconds: age)
    }
}
#endif
