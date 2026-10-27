import IndoorAirMapperCore
import SwiftUI

/// Task 89: "Start a reading": the sensor in range, where it sits (placed with the camera, or
/// Not placed), its height, notes. A sensor that logs less often than every minute gets
/// "Set to 1 minute" first.
struct CO2StartSheet: View {
    let projectID: UUID
    let roomID: UUID
    let model: RoomSensorModel
    let canPlaceWithCamera: Bool
    @Environment(\.dismiss) private var dismiss

    private enum Place: Equatable {
        case undecided, notPlaced, placed(CodableVector3)
    }

    @State private var sensorID: String?
    @State private var place: Place = .undecided
    @State private var heightText = ""
    @State private var notes = ""
    @State private var isPlacingWithCamera = false

    private var sensor: CO2SensorInRange? {
        model.sensorsInRange.first { $0.id == sensorID }
    }

    private var height: Double? {
        Double(heightText.replacingOccurrences(of: ",", with: ".")).flatMap { $0 >= 0 && $0 < 10 ? $0 : nil }
    }

    private var canStart: Bool {
        sensor != nil && place != .undecided
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(model.sensorsInRange) { candidate in
                        Button {
                            sensorID = candidate.id
                            model.clearIntervalNote()
                        } label: {
                            HStack {
                                Text(candidate.name)
                                Spacer()
                                Text(CO2SensorText.inRangeValue(co2PPM: candidate.reading?.co2PPM, sharesReadings: candidate.sharesReadings))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.trailing)
                                if sensorID == candidate.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("co2.start.sensor.\(candidate.name)")
                    }
                    if let sensor, AranetInterval.offersOneMinute(intervalSeconds: sensor.intervalSeconds), let seconds = sensor.intervalSeconds {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(CO2SessionText.intervalOffer(intervalSeconds: seconds))
                                .font(.callout)
                                .accessibilityIdentifier("co2.start.intervalOffer")
                            Button(CO2SessionText.setToOneMinute) {
                                Task { await model.setIntervalToOneMinute(sensor) }
                            }
                            .disabled(model.isSettingInterval)
                            .accessibilityIdentifier("co2.start.setInterval")
                        }
                    }
                    if let note = model.intervalNote {
                        Text(note)
                            .font(.callout)
                            .accessibilityIdentifier("co2.start.intervalNote")
                    }
                } header: {
                    Text(CO2SessionText.sensorSection)
                } footer: {
                    if model.sensorsInRange.isEmpty, model.access.line == nil {
                        Text(CO2SensorText.noneInRange)
                            .accessibilityIdentifier("co2.start.noSensor")
                    }
                }
                if model.access.line != nil {
                    Section {
                        CO2SensorAccessLine(access: model.access)
                    }
                }
                Section {
                    Button {
                        isPlacingWithCamera = true
                    } label: {
                        HStack {
                            Label(placedPosition == nil ? CO2SessionText.placeWithCamera : CO2SessionText.placeAgain, systemImage: "camera.viewfinder")
                            Spacer()
                            if placedPosition != nil {
                                Text(CO2SessionText.placedWithCamera)
                                    .foregroundStyle(.secondary)
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .disabled(!canPlaceWithCamera)
                    .accessibilityIdentifier("co2.start.placeWithCamera")
                    Button {
                        place = .notPlaced
                    } label: {
                        HStack {
                            Text(CO2SessionText.notPlaced)
                            Spacer()
                            if place == .notPlaced {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("co2.start.notPlaced")
                } header: {
                    Text(CO2SessionText.placeSection)
                } footer: {
                    Text(CO2SessionText.placeFooter)
                }
                Section {
                    TextField(CO2SessionText.height, text: $heightText)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("co2.start.height")
                } header: {
                    Text(CO2SessionText.height)
                } footer: {
                    Text(CO2SessionText.heightFooter)
                }
                Section(CO2SessionText.notes) {
                    TextField(CO2SessionText.notes, text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityIdentifier("co2.start.notes")
                }
            }
            .navigationTitle(CO2SessionText.startReading)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CO2SessionText.cancel) { dismiss() }
                        .accessibilityIdentifier("co2.start.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(CO2SessionText.start) { start() }
                        .disabled(!canStart)
                        .accessibilityIdentifier("co2.start.go")
                }
            }
            .onAppear {
                // The sensor of the last session, when it is in range.
                if sensorID == nil, let last = model.chosen?.sensorID, model.sensorsInRange.contains(where: { $0.id == last }) {
                    sensorID = last
                }
            }
            .fullScreenCover(isPresented: $isPlacingWithCamera) {
                AnnotateView(projectID: projectID, roomID: roomID, placesCO2Sensor: { position in
                    place = .placed(position)
                })
            }
        }
    }

    private var placedPosition: CodableVector3? {
        if case .placed(let position) = place { return position }
        return nil
    }

    private func start() {
        guard let sensor else { return }
        let placement = CO2SensorPlacement(position: placedPosition, heightMeters: height)
        model.start(sensor: sensor, placement: placement, notes: notes.trimmingCharacters(in: .whitespacesAndNewlines))
        dismiss()
    }
}
