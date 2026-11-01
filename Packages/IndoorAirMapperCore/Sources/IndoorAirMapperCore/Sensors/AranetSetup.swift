import Foundation

/// The owner, 2026-10-31: the app gets the sensor ready by itself, with no buttons and no trip to
/// the Aranet app: Smart Home integration on, so it announces its readings, and a reading saved
/// every minute (`AranetInterval`).
///
/// The bytes are the community client's: github.com/Anrijs/Aranet4-Python, `aranet4/client.py`
/// (read on 2026-10-31): `set_home_integration_enabled` writes 0x91, then 1, to the command
/// characteristic with a response, and `SensorState.decode` reads it back as the top bit of the
/// third byte of the state characteristic.
public enum AranetSetup {
    public static let turnOnSmartHome = Data([0x91, 0x01])

    /// Nil when the state is too short to say.
    public static func smartHomeIsOn(state: Data) -> Bool? {
        let bytes = Array(state)
        guard bytes.count >= 3 else { return nil }
        return bytes[2] & 0x80 != 0
    }

    /// A sensor that shares its readings and saves every minute is left alone: Aranet says a change
    /// of interval rearranges the log the sensor already holds.
    public static func isNeeded(sharesReadings: Bool, intervalSeconds: Int?) -> Bool {
        !sharesReadings || intervalSeconds != AranetInterval.wantedSeconds
    }

    // MARK: The log before a change of interval

    /// Only a change of interval puts the log at risk: a sensor already at a minute is left alone.
    public static func needsLogFirst(intervalSeconds: Int) -> Bool {
        intervalSeconds != AranetInterval.wantedSeconds
    }

    /// What became of the interval.
    public struct IntervalChange: Equatable, Sendable {
        /// What the sensor is set to now: the old interval when the log wasn't safe.
        public var intervalSeconds: Int
        /// How many readings came off the sensor; nil when none were asked for or the download failed.
        public var readingsDownloaded: Int?
        /// Why the interval was left alone, for the flight recorder.
        public var refusal: String?

        public init(intervalSeconds: Int, readingsDownloaded: Int?, refusal: String?) {
            self.intervalSeconds = intervalSeconds
            self.readingsDownloaded = readingsDownloaded
            self.refusal = refusal
        }
    }

    /// The order of a change of interval, for the real sensor and the stub alike: the log comes off
    /// the sensor, it's kept, and only then is the interval written. A log that didn't come off or
    /// couldn't be kept leaves the interval as it was, so setup counts as not done
    /// (`AranetSetupOutcome.isDone` wants a minute) and the person gets Try again. A failed write
    /// throws, as any lost connection does: the log is already safe by then.
    public static func changeInterval(
        from before: Int,
        isolation: isolated (any Actor)? = #isolation,
        downloadLog: () async throws -> [CO2Reading],
        keepLog: ([CO2Reading]) async throws -> Void,
        writeInterval: () async throws -> Int
    ) async throws -> IntervalChange {
        guard needsLogFirst(intervalSeconds: before) else {
            return IntervalChange(intervalSeconds: before, readingsDownloaded: nil, refusal: nil)
        }
        let log: [CO2Reading]
        do {
            log = try await downloadLog()
        } catch {
            return IntervalChange(intervalSeconds: before, readingsDownloaded: nil, refusal: "download: \(error)")
        }
        do {
            try await keepLog(log)
        } catch {
            return IntervalChange(intervalSeconds: before, readingsDownloaded: log.count, refusal: "keeping: \(error)")
        }
        return IntervalChange(intervalSeconds: try await writeInterval(), readingsDownloaded: log.count, refusal: nil)
    }

    /// The finished sessions of this sensor still without their log: the download keeps their minutes.
    public static func sessionsWaitingForLog(_ sessions: [CO2Session], sensorID: String) -> [CO2Session] {
        sessions.filter { $0.sensorID == sensorID && $0.stoppedAt != nil && $0.logReadAt == nil }
    }
}
