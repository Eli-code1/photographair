import Foundation
import IndoorAirMapperCore
import Observation

/// Task 82: the CO2 sensor of one room, for the room screen. Keeps the chosen sensor
/// (`co2-sensor.json`) and the readings file (`co2-readings.csv`) in the room folder, notes a
/// chosen sensor's readings as it announces them, downloads its log on "Fetch history", and
/// turns listening on and off by `AranetScanRules`. A store without files (UI tests) keeps both
/// in memory for the launch.
@MainActor @Observable final class RoomSensorModel {
    let projectID: UUID
    let roomID: UUID
    private(set) var chosen: ChosenCO2Sensor?
    private(set) var readings: [CO2Reading] = []
    private(set) var isFetching = false
    /// The one line when the log could not be read, cleared by the next try.
    private(set) var fetchNote: String?

    @ObservationIgnored private let store: any ProjectStoring
    @ObservationIgnored private let scanner: any CO2SensorScanning
    @ObservationIgnored private let onChange: () -> Void
    @ObservationIgnored private var directory: URL?
    @ObservationIgnored private var lastLiveTime: Date?
    @ObservationIgnored private var roomScreenShows = false
    @ObservationIgnored private var cameraStartedAt: Date?
    @ObservationIgnored private var quietTask: Task<Void, Never>?
    @ObservationIgnored private var sheetWasOpened = false

    /// In-memory keeping for a store without files.
    @MainActor private static var memory: [UUID: (chosen: ChosenCO2Sensor?, readings: [CO2Reading])] = [:]

    init(projectID: UUID, roomID: UUID, store: any ProjectStoring, scanner: any CO2SensorScanning, onChange: @escaping () -> Void) {
        self.projectID = projectID
        self.roomID = roomID
        self.store = store
        self.scanner = scanner
        self.onChange = onChange
    }

    var access: CO2SensorAccess { scanner.access }
    var sensorsInRange: [CO2SensorInRange] { scanner.sensorsInRange }
    var summary: CO2ReadingsSummary { CO2ReadingsSummary(readings) }

    /// The chosen sensor as the radio last heard it.
    var latest: CO2SensorInRange? {
        guard let chosen else { return nil }
        return scanner.sensorsInRange.first { $0.id == chosen.sensorID }
    }

    /// "Aranet4 12345, 612 ppm, 2 min ago", or "None chosen".
    func rowValue(now: Date) -> String {
        guard let chosen else { return CO2SensorText.noneChosen }
        return CO2SensorText.chosenValue(name: chosen.sensorID, co2PPM: latest?.reading?.co2PPM, ageSeconds: latest?.ageSeconds(now: now))
    }

    func load() async {
        directory = await store.roomDirectoryURL(projectID: projectID, roomID: roomID)
        if let directory {
            chosen = ChosenCO2Sensor.load(from: directory)
            readings = (try? CO2ReadingsFile.load(from: directory)) ?? []
        } else {
            chosen = Self.memory[roomID]?.chosen
            readings = Self.memory[roomID]?.readings ?? []
        }
        lastLiveTime = readings.filter { $0.source == .live && $0.sensorID == chosen?.sensorID }.map(\.time).max()
        scanner.onAdvertisement = { [weak self] sensor in self?.noteAdvertisement(sensor) }
        updateScanning()
    }

    // MARK: Choosing

    func choose(_ sensor: CO2SensorInRange?) {
        if let sensor {
            let record = ChosenCO2Sensor(sensorID: sensor.id, peripheralID: sensor.peripheralID, chosenAt: Date())
            chosen = record
            if let directory {
                do {
                    try record.save(to: directory)
                } catch {
                    AppLog.record("sensor", "chosen sensor not saved room=\(roomID.uuidString): \(error.localizedDescription)")
                }
            } else {
                Self.memory[roomID, default: (nil, [])].chosen = record
            }
            AppLog.record("sensor", "chosen sensor=\(sensor.id) room=\(roomID.uuidString) firmware=\(sensor.firmwareVersion) shares=\(sensor.sharesReadings)")
            lastLiveTime = nil
            noteAdvertisement(sensor)
        } else {
            chosen = nil
            if let directory { try? ChosenCO2Sensor.remove(from: directory) } else { Self.memory[roomID, default: (nil, [])].chosen = nil }
            AppLog.record("sensor", "chosen sensor cleared room=\(roomID.uuidString)")
        }
        onChange()
        updateScanning()
    }

    func sheetOpened() {
        sheetWasOpened = true
        updateScanning()
    }

    // MARK: Readings

    private func noteAdvertisement(_ sensor: CO2SensorInRange) {
        guard let chosen, sensor.id == chosen.sensorID, let reading = sensor.reading,
              let live = CO2Reading(reading, sensorID: sensor.id, now: sensor.seenAt),
              CO2ReadingsJoin.isNewMeasurement(lastTime: lastLiveTime, time: live.time) else { return }
        lastLiveTime = live.time
        append([live])
    }

    func fetchHistory() async {
        guard let chosen, !isFetching else { return }
        isFetching = true
        fetchNote = nil
        defer { isFetching = false }
        do {
            let log = try await scanner.fetchHistory(of: chosen.sensorID)
            let added = append(log)
            AppLog.record("sensor", "history fetched sensor=\(chosen.sensorID) room=\(roomID.uuidString) readings=\(log.count) added=\(added)")
        } catch {
            fetchNote = CO2SensorText.logNotRead
            AppLog.record("sensor", "history refused sensor=\(chosen.sensorID) room=\(roomID.uuidString): \(String(describing: error))")
        }
    }

    @discardableResult
    private func append(_ new: [CO2Reading]) -> Int {
        var added = 0
        if let directory {
            do {
                added = try CO2ReadingsFile.append(new, to: directory)
                readings = try CO2ReadingsFile.load(from: directory)
            } catch {
                AppLog.record("sensor", "readings not saved room=\(roomID.uuidString): \(error.localizedDescription)")
            }
        } else {
            let additions = CO2ReadingsFile.additions(to: readings, adding: new)
            added = additions.count
            readings += additions
            Self.memory[roomID, default: (nil, [])].readings = readings
        }
        if added > 0 { onChange() }
        return added
    }

    // MARK: When the iPad listens

    func roomScreenAppeared() {
        roomScreenShows = true
        updateScanning()
    }

    func roomScreenDisappeared() {
        roomScreenShows = false
        quietTask?.cancel()
        updateScanning()
    }

    /// The camera started or stopped (the session holds this room, or not).
    func cameraRuns(_ runs: Bool) {
        quietTask?.cancel()
        cameraStartedAt = runs ? Date() : nil
        updateScanning()
        if runs {
            // Look again when the camera's first seconds are over.
            quietTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(AranetScanRules.quietSecondsAfterCameraStart))
                guard !Task.isCancelled else { return }
                self?.updateScanning()
            }
        }
    }

    private func updateScanning() {
        let screen: CO2SensorScreen
        if let cameraStartedAt {
            screen = .cameraScreen(secondsSinceCameraStarted: Date().timeIntervalSince(cameraStartedAt))
        } else if roomScreenShows {
            screen = .roomScreen
        } else {
            screen = .none
        }
        if AranetScanRules.scans(screen: screen, sensorChosen: chosen != nil) {
            scanner.startScanning(askingPermission: sheetWasOpened || chosen != nil)
        } else {
            scanner.stopScanning()
        }
    }
}
