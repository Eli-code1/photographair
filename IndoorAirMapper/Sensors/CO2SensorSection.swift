import IndoorAirMapperCore
import SwiftUI
import UIKit

/// Task 82: the "CO2 sensor" row of the room screen, "Fetch history" under it for a chosen
/// sensor, and the one calm line when Bluetooth is off or refused. The row opens the sheet of
/// the sensors in range.
struct CO2SensorSection: View {
    let model: RoomSensorModel
    @State private var isShowingSheet = false

    var body: some View {
        Section {
            Button {
                model.sheetOpened()
                isShowingSheet = true
            } label: {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    LabeledContent(CO2SensorText.rowTitle) {
                        HStack(spacing: 6) {
                            Text(model.rowValue(now: context.date))
                                .multilineTextAlignment(.trailing)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("room.co2Sensor")
            // The sheet hangs on the row, not on the section: a section is no view of its own.
            .sheet(isPresented: $isShowingSheet) {
                CO2SensorSheet(model: model)
            }
            if model.chosen != nil {
                HStack {
                    Button(CO2SensorText.fetchHistory) {
                        Task { await model.fetchHistory() }
                    }
                    .disabled(model.isFetching)
                    .accessibilityIdentifier("room.co2FetchHistory")
                    Spacer()
                    Text(historyValue)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("room.co2History")
                }
                if let note = model.fetchNote {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("room.co2LogNotRead")
                }
            }
            CO2SensorAccessLine(access: model.access)
        }
    }

    private var historyValue: String {
        if model.isFetching { return CO2SensorText.fetching }
        let summary = model.summary
        return CO2SensorText.historyValue(count: summary.count, sinceText: summary.first?.formatted(date: .abbreviated, time: .shortened))
    }
}

/// The calm line with the system Settings link, nothing when the radio is ready.
struct CO2SensorAccessLine: View {
    let access: CO2SensorAccess

    var body: some View {
        if let line = access.line {
            VStack(alignment: .leading, spacing: 4) {
                Text(line)
                    .font(.callout)
                    .accessibilityIdentifier("room.co2AccessLine")
                if access.offersSettings {
                    Button(CO2SensorText.openSettings) {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        UIApplication.shared.open(url)
                    }
                    .font(.callout)
                }
            }
        }
    }
}

/// The sensors in range by name with their current ppm; one tap chooses. "None" clears the choice.
struct CO2SensorSheet: View {
    let model: RoomSensorModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        model.choose(nil)
                        dismiss()
                    } label: {
                        HStack {
                            Text(CO2SensorText.noneRow)
                            Spacer()
                            if model.chosen == nil { checkmark }
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("room.co2Sensor.sheet.none")
                    ForEach(model.sensorsInRange) { sensor in
                        Button {
                            model.choose(sensor)
                            dismiss()
                        } label: {
                            HStack {
                                Text(sensor.name)
                                Spacer()
                                Text(CO2SensorText.inRangeValue(co2PPM: sensor.reading?.co2PPM, sharesReadings: sensor.sharesReadings))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.trailing)
                                if model.chosen?.sensorID == sensor.id { checkmark }
                            }
                        }
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("room.co2Sensor.sheet.\(sensor.name)")
                    }
                } footer: {
                    if model.sensorsInRange.isEmpty, model.access.line == nil {
                        Text(CO2SensorText.noneInRange)
                            .accessibilityIdentifier("room.co2Sensor.sheet.empty")
                    }
                }
                if model.access.line != nil {
                    Section {
                        CO2SensorAccessLine(access: model.access)
                    }
                }
            }
            .navigationTitle(CO2SensorText.sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("room.co2Sensor.sheet.done")
                }
            }
        }
    }

    private var checkmark: some View {
        Image(systemName: "checkmark")
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
    }
}
