import Foundation

/// Task 89: the Aranet4's logging interval. Read from the sensor: the advertisement and the
/// detailed current reading carry it in seconds (`AranetReading.intervalSeconds`), and so does the
/// interval characteristic (`AranetBluetooth.intervalCharacteristic`, unsigned 16-bit little
/// endian, seconds).
///
/// Written with the community client's command, never guessed: github.com/Anrijs/Aranet4-Python,
/// `aranet4/client.py`, `Aranet4.set_readings_interval` (read on 2026-10-27 at commit 414079c):
/// `struct.pack("<BB", 0x90, interval)` written to the command characteristic with a response,
/// the interval in minutes (`aranetctl --set-interval MINUTES`); the client then reads the
/// interval again and compares it, in seconds, with the minutes times 60.
public enum AranetInterval {
    public static let commandByte: UInt8 = 0x90
    /// The sensor's own choices (the Aranet app's and the design note's). The client checks
    /// nothing; the app writes only these.
    public static let choicesMinutes = [1, 2, 5, 10]
    public static let wantedSeconds = CO2SessionRules.expectedIntervalSeconds

    public static func setCommand(minutes: Int) -> Data? {
        guard choicesMinutes.contains(minutes) else { return nil }
        return Data([commandByte, UInt8(minutes)])
    }

    public static let setToOneMinute = Data([commandByte, 0x01])

    /// "Set to 1 minute" is offered when the interval is known and is not one minute.
    public static func offersOneMinute(intervalSeconds: Int?) -> Bool {
        guard let intervalSeconds, intervalSeconds > 0 else { return false }
        return intervalSeconds != wantedSeconds
    }

    /// The client's check after the write.
    public static func isConfirmed(minutes: Int, readSeconds: Int) -> Bool {
        readSeconds == minutes * 60
    }
}
