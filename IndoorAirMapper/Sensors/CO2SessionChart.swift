import Charts
import IndoorAirMapperCore
import SwiftUI

/// Task 89: CO2 over the minutes of a session. The line is the CO2 of the minutes with a
/// reading; a flagged minute is shaded and named in the legend (the first reason in the order
/// stuck, moved, breath, missing; settling for the first minutes).
struct CO2SessionChart: View {
    let minutes: [CO2SessionMinute]

    private struct Shade: Identifiable {
        var id: Int
        var start: Date
        var end: Date
        var name: String
    }

    private static let order: [CO2MinuteFlag] = [.stuck, .moved, .breath, .gap, .settling]

    private var shades: [Shade] {
        minutes.compactMap { minute in
            guard let flag = Self.order.first(where: { minute.flags.contains($0) }) else { return nil }
            return Shade(id: minute.index, start: minute.start, end: minute.start.addingTimeInterval(60), name: CO2SessionText.name(of: flag))
        }
    }

    private var line: [(Date, Int)] {
        minutes.compactMap { minute in minute.reading?.co2PPM.map { (minute.start.addingTimeInterval(30), $0) } }
    }

    /// The names in the legend: the CO2 line, then the reasons that are in the chart.
    private var legend: [(String, Color)] {
        let present = Set(shades.map(\.name))
        let all: [(String, Color)] = [
            (CO2SessionText.rowTitle, .accentColor),
            (CO2SessionText.legendSettling, .gray),
            (CO2SessionText.legendStuck, .purple),
            (CO2SessionText.legendMoved, .orange),
            (CO2SessionText.legendBreath, .pink),
            (CO2SessionText.legendMissing, .brown),  // not .secondary: it drew as the same grey as Settling
        ]
        return all.filter { $0.0 == CO2SessionText.rowTitle || present.contains($0.0) }
    }

    var body: some View {
        Chart {
            ForEach(shades) { shade in
                RectangleMark(xStart: .value(CO2SessionText.timeAxis, shade.start), xEnd: .value(CO2SessionText.timeAxis, shade.end))
                    .foregroundStyle(by: .value("Minute", shade.name))
                    .opacity(0.25)
            }
            ForEach(line, id: \.0) { point in
                LineMark(x: .value(CO2SessionText.timeAxis, point.0), y: .value(CO2SessionText.ppmAxis, point.1))
                    .foregroundStyle(by: .value("Minute", CO2SessionText.rowTitle))
                    .interpolationMethod(.monotone)
            }
        }
        .chartForegroundStyleScale(domain: legend.map(\.0), range: legend.map(\.1))
        .chartYAxisLabel(CO2SessionText.ppmAxis)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartLegend(position: .bottom, alignment: .leading)
        // Aligned: the last time label stays inside the chart instead of being cut off.
        .chartXAxis { AxisMarks(preset: .aligned) }
        .accessibilityIdentifier("co2.chart")
    }
}
