import Charts
import IndoorAirMapperCore
import SwiftUI

/// CO2 over the minutes of a reading. What it draws comes from `CO2ChartRules`: no colour and no line
/// says whether a number is good or bad. A shaded stretch is a stretch the fresh air doesn't use.
struct CO2SessionChart: View, Equatable {
    let minutes: [CO2SessionMinute]
    /// What decides a new drawing (`CO2ChartRules.Redraw`): comparing about 4,300 minutes on each tap would defeat the point.
    let redraw: CO2ChartRules.Redraw

    private var running: Bool { redraw.running }
    private var domain: ClosedRange<Date> { redraw.domain }
    private var marks: [CO2ChartRules.Mark] { redraw.marks }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.redraw == rhs.redraw
    }

    private struct Series: Identifiable {
        let id: Int
        let points: [CO2ChartRules.Point]
    }

    private var series: [Series] {
        CO2ChartRules.lines(minutes).enumerated().map { Series(id: $0.offset, points: $0.element) }
    }

    private var shades: [CO2ChartRules.Shade] {
        CO2ChartRules.shades(minutes, running: running, domain: domain)
    }

    private var yDomain: ClosedRange<Int> {
        CO2ChartRules.yDomain(ppm: minutes.compactMap { $0.reading?.co2PPM })
    }

    var body: some View {
        // Worked out once for this drawing: a 3 day reading has about 4,300 minutes.
        let series = series
        let shades = shades
        let yDomain = yDomain
        VStack(alignment: .leading, spacing: 8) {
            chart(series: series, shades: shades, yDomain: yDomain)
                .accessibilityIdentifier("co2.chart")
            if !shades.isEmpty {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.primary.opacity(Self.shadeOpacity))
                        .frame(width: 14, height: 10)
                        .accessibilityHidden(true)
                    Text(CO2SessionText.shadedNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("co2.chart.shadedNote")
                }
            }
        }
    }

    private static let shadeOpacity = 0.08

    private static func alignment(of place: CO2ChartRules.OutdoorLabelPlace) -> Alignment {
        switch place {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }

    private func chart(series: [Series], shades: [CO2ChartRules.Shade], yDomain: ClosedRange<Int>) -> some View {
        Chart {
            ForEach(shades) { shade in
                RectangleMark(xStart: .value(CO2SessionText.timeAxis, shade.start), xEnd: .value(CO2SessionText.timeAxis, shade.end))
                    .foregroundStyle(Color.primary.opacity(Self.shadeOpacity))
                    .annotation(position: .overlay, alignment: .top) {
                        if shade.showsReason, let reason = shade.reason {
                            Text(reason)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .padding(.top, 2)
                        }
                    }
            }
            // Build 82: the scale fits the readings, so the outdoor line shows only when it falls inside it.
            if CO2ChartRules.showsOutdoorLine(in: yDomain) {
                RuleMark(y: .value(CO2SessionText.ppmAxis, CO2ChartRules.outdoorPPM))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 0.75, dash: [4, 3]))
                    // Build 97 walk: where the curve stays farthest above the line (`CO2ChartRules.outdoorLabelPlace`), so
                    // the curve never runs through the caption; a finished reading settles near outdoor air at its end.
                    .annotation(position: .top, alignment: Self.alignment(of: CO2ChartRules.outdoorLabelPlace(lines: series.map(\.points), domain: domain)), spacing: 1) {
                        Text(CO2SessionText.outdoorAir)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
            }
            ForEach(marks) { mark in
                RuleMark(x: .value(CO2SessionText.timeAxis, mark.time))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, alignment: .center, spacing: 2, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        if let label = mark.label {
                            Text(label)
                                .font(.caption2)
                                .foregroundStyle(.primary)
                                .accessibilityIdentifier("co2.chart.mark")
                        }
                    }
            }
            ForEach(series) { line in
                if line.points.count == 1, let point = line.points.first {
                    PointMark(x: .value(CO2SessionText.timeAxis, point.time), y: .value(CO2SessionText.ppmAxis, point.ppm))
                        .symbolSize(16)
                        .foregroundStyle(Color.accentColor)
                } else {
                    ForEach(line.points, id: \.time) { point in
                        LineMark(x: .value(CO2SessionText.timeAxis, point.time), y: .value(CO2SessionText.ppmAxis, point.ppm), series: .value("Stretch", line.id))
                            .interpolationMethod(.linear)
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartYAxisLabel(CO2SessionText.ppmAxis)
        .chartYScale(domain: yDomain)
        .chartXScale(domain: domain)
        .chartXAxis { xAxis }
    }

    /// No vertical grid lines. A label on the very edge starts at its tick, so the edge doesn't cut it off.
    @AxisContentBuilder private var xAxis: some AxisContent {
        let ticks = CO2ChartRules.ticks(hours: CO2ChartRules.hours(of: domain))
        let spansDays = CO2ChartRules.spansDays(domain)
        let edge = domain.lowerBound.addingTimeInterval(domain.upperBound.timeIntervalSince(domain.lowerBound) * 0.04)
        AxisMarks(values: CO2ChartRules.tickTimes(domain: domain)) { value in
            AxisTick()
            let anchor: UnitPoint = (value.as(Date.self).map { $0 < edge } ?? false) ? .topLeading : .top
            if ticks == .days {
                AxisValueLabel(format: .dateTime.weekday(.abbreviated).month(.abbreviated).day(), anchor: anchor, collisionResolution: .disabled)
            } else {
                AxisValueLabel(format: spansDays ? .dateTime.weekday(.abbreviated).hour().minute() : .dateTime.hour().minute(), anchor: anchor, collisionResolution: .disabled)
            }
        }
    }
}
