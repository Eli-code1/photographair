import IndoorAirMapperCore
import SwiftUI

/// Task 89: "Start a reading": the sensor in range, where it sits (placed with the camera, or
/// Not placed), its height, notes. The chosen sensor gets set up by itself.
struct CO2StartSheet: View {
    let projectID: UUID
    let roomID: UUID
    let model: RoomSensorModel
    let canPlaceWithCamera: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var sensorID: String?
    @State private var place: CO2PlaceChoice = .undecided
    @State private var heightText = ""
    @State private var notes = ""
    @State private var isPlacingWithCamera = false
    /// Placing with the camera couldn't happen on the last try.
    @State private var couldNotPlace = false

    private var sensor: CO2SensorInRange? {
        model.sensorsInRange.first { $0.id == sensorID }
    }

    private var height: Double? {
        Double(heightText.replacingOccurrences(of: ",", with: ".")).flatMap { $0 >= 0 && $0 < 10 ? $0 : nil }
    }

    /// The readings that hold the chosen sensor in other rooms.
    private var elsewhere: [CO2RunningReading] {
        sensor.map { model.readingsElsewhere(on: $0.id) } ?? []
    }

    private var canStart: Bool {
        sensor != nil && place != .undecided && model.preparing == nil
            && model.hasLookedForRunningReadings && elsewhere.isEmpty && !model.isStoppingElsewhere
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(model.sensorsInRange) { candidate in
                        Button {
                            sensorID = candidate.id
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
                } header: {
                    Text(CO2SessionText.sensorHeader)
                } footer: {
                    // What the app is doing with the sensor, under the white rows.
                    VStack(alignment: .leading, spacing: 8) {
                        if model.preparing != nil {
                            Text(CO2SessionText.gettingSensorReady)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("co2.start.gettingReady")
                        } else if let sensor, model.setupFailed == sensor.id {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(CO2SessionText.setupNotDone)
                                    .font(.callout)
                                    .foregroundStyle(Color.primary)
                                    .accessibilityIdentifier("co2.start.setupNotDone")
                                Button(CO2SessionText.tryAgain) {
                                    Task { await model.prepare(sensor) }
                                }
                                .font(.callout)
                                .accessibilityIdentifier("co2.start.tryAgain")
                            }
                        }
                        if let sensor, !elsewhere.isEmpty {
                            readingElsewhereOffer(sensor: sensor)
                        } else if model.isStoppingElsewhere {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(CO2SessionText.readingTheLog)
                                    .foregroundStyle(Color.primary)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("co2.start.stoppingElsewhere")
                        }
                        if model.sensorsInRange.isEmpty, model.access.line == nil {
                            Text(CO2SensorText.noneInRange)
                                .accessibilityIdentifier("co2.start.noSensor")
                        }
                    }
                }
                if model.access.line != nil {
                    Section {
                        CO2SensorAccessLine(access: model.access)
                            .plainLine()
                    }
                }
                Section {
                    Button {
                        couldNotPlace = false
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
                    Text(CO2SessionText.placeHeader)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if couldNotPlace {
                            Text(place.couldNotPlaceLine)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .accessibilityIdentifier("co2.start.couldNotPlace")
                        }
                        Text(CO2SessionText.placeFooter(canPlaceWithCamera: canPlaceWithCamera))
                            .accessibilityIdentifier(canPlaceWithCamera ? "co2.start.placeFooter" : "co2.start.placeNeedsScan")
                    }
                }
                Section {
                    TextField(CO2SessionText.height, text: $heightText)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("co2.start.height")
                } header: {
                    Text(CO2SessionText.heightHeader)
                } footer: {
                    Text(CO2SessionText.heightFooter)
                }
                Section(CO2SessionText.notesHeader) {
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
                        .disabled(model.isStoppingElsewhere)
                        .accessibilityIdentifier("co2.start.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(CO2SessionText.start) { start() }
                        .disabled(!canStart)
                        .accessibilityIdentifier("co2.start.go")
                }
            }
            .interactiveDismissDisabled(model.isStoppingElsewhere)
            .task { await model.refreshRunningReadings() }
            .task(id: sensorID) {
                if let sensor { await model.prepare(sensor) }
            }
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains(Self.uiTestAlreadyPlacedArgument), place == .undecided {
                    place = .placed(CodableVector3(x: 1, y: 0.8, z: -2))
                }
                #endif
                chooseTheLastSensor()
            }
            // It may be heard a moment after the sheet opens.
            .onChange(of: model.sensorsInRange.map(\.id)) { chooseTheLastSensor() }
            .fullScreenCover(isPresented: $isPlacingWithCamera) {
                AnnotateView(projectID: projectID, roomID: roomID, placesCO2Sensor: { position in
                    place = .placed(position)
                }, cannotPlaceCO2Sensor: {
                    place = place.afterPlacingFailed
                    couldNotPlace = true
                })
            }
        }
    }

    private var placedPosition: CodableVector3? { place.position }

    /// The sensor of the last session, when it is in range.
    private func chooseTheLastSensor() {
        sensorID = CO2StartNeeds.sensorToChoose(current: sensorID, last: model.chosen?.sensorID, inRange: model.sensorsInRange.map(\.id))
    }

    #if DEBUG
    /// The simulator has no scan to place in, so a UI test starts the sheet with a place from before.
    static let uiTestAlreadyPlacedArgument = "-uiTestingCO2AlreadyPlaced"
    #endif

    private var placement: CO2SensorPlacement {
        CO2SensorPlacement(position: placedPosition, heightMeters: height)
    }

    private var trimmedNotes: String {
        notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func start() {
        guard let sensor else { return }
        model.start(sensor: sensor, placement: placement, notes: trimmedNotes)
        dismiss()
    }

    /// Build 75: the sensor is still reading in another room. Start is off, and this says where
    /// and offers to stop that one and start here.
    @ViewBuilder
    private func readingElsewhereOffer(sensor: CO2SensorInRange) -> some View {
        let rooms = elsewhere.map(\.roomName)
        VStack(alignment: .leading, spacing: 6) {
            Text(CO2SessionText.sensorStillReading(inRooms: rooms))
                .font(.callout)
                .foregroundStyle(Color.primary)
                .accessibilityIdentifier("co2.start.readingElsewhere")
            if place == .undecided {
                Text(CO2SessionText.chooseWhereItSitsFirst)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("co2.start.chooseWhereFirst")
            }
            Button(CO2SessionText.stopElsewhereAndStartHere(rooms: rooms.count)) {
                Task {
                    await model.stopElsewhereAndStart(sensor: sensor, placement: placement, notes: trimmedNotes)
                    if model.running != nil { dismiss() }
                }
            }
            .buttonStyle(.bordered)
            .disabled(place == .undecided || model.isStoppingElsewhere || model.preparing != nil)
            .accessibilityIdentifier("co2.start.stopElsewhere")
        }
    }
}
