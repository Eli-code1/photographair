import Foundation

/// The CO2 log the UI tests' stub sensor gives with `-uiTestingCO2Moves`, kept here so a package test can
/// hold it to the fit: people come in, then leave, in the demo room, by the model's own arithmetic. So many
/// people because the session is short and the room big: the rise and fall have to clear the sensor's error.
public enum CO2MovingTestCurve {
    public static let people = 20
    public static let volumeCubicMeters = 144.0
    /// The log's last minutes after the people left.
    public static let minutesAfterPeopleLeave = 25
    public static let airChangesPerHour = 3.0
    public static let exhalationRate = 0.6
    static let minutesAfterPeopleCome = 60
    static let logMinutes = 120
    static let firstPPM = 500.0

    /// One reading a minute, oldest first; the last is a minute before the download.
    public static var logPPM: [Double] {
        let end = Double(logMinutes - 1) / 60
        let times = (0..<logMinutes).map { Double($0) / 60 }
        let came = Double(logMinutes - minutesAfterPeopleCome) / 60
        let left = Double(logMinutes - minutesAfterPeopleLeave) / 60
        guard let occupancy = try? Caimira.IntPiecewiseConstant(transitionTimes: [0, came, left, end], values: [0, people, 0]),
              let model = try? Caimira.CO2DataModel(volume: volumeCubicMeters, occupancy: occupancy, ventilationTransitionTimes: [0, end],
                                                    times: times, concentrations: times.map { _ in 0 }, startConcentration: firstPPM) else { return [] }
        return model.predicted(exhalationRate: exhalationRate, airChanges: [airChangesPerHour])
    }
}
