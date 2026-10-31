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
}
