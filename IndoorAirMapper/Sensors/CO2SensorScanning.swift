import Foundation
import IndoorAirMapperCore

/// Whether the iPad can listen for sensors right now.
enum CO2SensorAccess: Equatable {
    /// Not asked yet, or the radio is starting.
    case unknown
    case ready
    /// Bluetooth is off.
    case off
    /// The person refused Bluetooth for the app.
    case refused
    /// This device has no Bluetooth the app can use.
    case unavailable

    /// The one calm line for the room screen, nil when there is nothing to say.
    var line: String? {
        switch self {
        case .unknown, .ready: return nil
        case .off: return CO2SensorText.bluetoothOff
        case .refused: return CO2SensorText.bluetoothRefused
        case .unavailable: return CO2SensorText.bluetoothUnavailable
        }
    }

    /// The line gets a link to the system Settings when the person can change it there.
    var offersSettings: Bool {
        self == .off || self == .refused
    }
}

/// An Aranet4 the iPad has heard, with the newest reading it announced.
struct CO2SensorInRange: Identifiable, Equatable {
    /// The sensor's name, "Aranet4 12345": what the readings file knows it by.
    var id: String { name }
    var name: String
    /// This iPad's handle for the sensor.
    var peripheralID: String?
    var reading: AranetReading?
    /// False when the sensor's Smart Home integration is off, so it announces no readings.
    var sharesReadings: Bool
    var seenAt: Date
    var firmwareVersion: String

    /// Task 89: the sensor's logging interval in seconds, as it announces it.
    var intervalSeconds: Int? { reading?.intervalSeconds }

    /// The age of the newest reading now: what the sensor said plus the time since it said it.
    func ageSeconds(now: Date) -> Int? {
        guard let age = reading?.ageSeconds else { return nil }
        return age + max(0, Int(now.timeIntervalSince(seenAt)))
    }
}

/// What the sensor said after `prepare`.
struct AranetSetupOutcome: Equatable {
    var smartHomeOn: Bool
    var intervalSeconds: Int
    /// How many readings came off the sensor before its interval changed; nil when none did.
    var readingsDownloaded: Int? = nil
    /// Why the interval was left alone, for the flight recorder.
    var logRefusal: String? = nil
    var isDone: Bool { smartHomeOn && AranetInterval.isConfirmed(minutes: 1, readSeconds: intervalSeconds) }
}

enum CO2SensorError: Error, Equatable {
    case notReady, notInRange, busy, timedOut, disconnected, noLog, noCharacteristic(String)
}

/// Task 82: what the room screen needs from the radio. `AranetScanner` is the real one;
/// `AranetStubScanner` answers in UI tests. Both are observable, so the screen follows
/// `sensorsInRange` and `access` as they change.
@MainActor
protocol CO2SensorScanning: AnyObject {
    var access: CO2SensorAccess { get }
    var sensorsInRange: [CO2SensorInRange] { get }
    /// Every advertisement of an Aranet4 while scanning, with the sensor as it stands now.
    var onAdvertisement: ((CO2SensorInRange) -> Void)? { get set }
    /// Listens for sensors. The first start on an iPad asks the person for Bluetooth; that is done
    /// only when `askingPermission` is true (the sheet was opened, or the room has a chosen sensor),
    /// so the question comes when it has a reason.
    func startScanning(askingPermission: Bool)
    func stopScanning()
    /// Task b85: how far the log being read has got, nil when no log is being read. It is set by
    /// `fetchHistory` and by the log read inside `prepare`, so every screen follows the one value.
    var logProgress: CO2LogProgress? { get }
    /// Connects once, downloads the sensor's whole log, disconnects. A download short on CO2 throws (task 92), so the
    /// reading keeps waiting for its log.
    func fetchHistory(of sensorID: String) async throws -> [CO2Reading]
    /// Connects once, turns on Smart Home integration and sets a reading a minute, whichever is
    /// still needed, reads both back, disconnects. A change of interval goes by
    /// `AranetSetup.changeInterval`: the whole log comes off first and goes to `keepLog`, and if
    /// either fails the interval stays as it was and the outcome isn't done.
    func prepare(_ sensorID: String, keepLog: @MainActor ([CO2Reading]) async throws -> Void) async throws -> AranetSetupOutcome
}
