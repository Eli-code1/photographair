import IndoorAirMapperCore
import SwiftUI

/// Task 89: "Start a Reading": the sensor in range, where it sits (placed with the camera, or
/// Not placed), its height, notes. The chosen sensor gets set up by itself.
struct CO2StartSheet: View {
    let projectID: UUID
    let roomID: UUID
    let model: RoomSensorModel
    let canPlaceWithCamera: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    /// Task 118 (the flow audit's M2): where the camera placed the sensor, and how the frame was lined up then.
    @State private var placedByTheCamera: (position: CodableVector3, frame: FrameAlignmentRecord?)?

    @State private var sensorID: String?
    @State private var place: CO2PlaceChoice = .undecided
    /// b87b: the camera fills the height unless the person typed one (`CO2HeightField`).
    @State private var heightField = CO2HeightField()
    @State private var notes = ""
    @State private var isPlacingWithCamera = false
    /// Placing with the camera couldn't happen on the last try.
    @State private var couldNotPlace = false
    /// Task 111: the spot placed on the Room Scanned screen that this sheet opened with.
    @State private var offeredSpot: CO2SensorSpotFromTheScan?
    /// Review of task 111: Not placed was chosen by the sheet itself (the camera can't place), not by the person, so a
    /// spot from the scan that arrives a moment later still takes its place.
    @State private var placeIsTheSheets = false

    private var sensor: CO2SensorInRange? {
        model.sensorsInRange.first { $0.id == sensorID }
    }

    private var height: Double? { heightField.meters }

    /// The readings that hold the chosen sensor in other rooms.
    private var elsewhere: [CO2RunningReading] {
        sensor.map { model.readingsElsewhere(on: $0.id) } ?? []
    }

    private var canStart: Bool {
        sensor != nil && place != .undecided && !model.setupHoldsStart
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
                    if model.sensorsInRange.isEmpty, model.access.line == nil {
                        StatusLine(headline: CO2SensorText.noneInRange, identifier: "co2.start.noSensor")
                            .plainLine()
                    }
                } header: {
                    Text(CO2SessionText.sensorHeader)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        // Build 87: the one kind of sensor the app reads, where the sensor is chosen.
                        Text(CO2SensorText.supportedSensors)
                            .accessibilityIdentifier("co2.start.supportedSensors")
                        if CO2StartSheetPlace.showsNeedsScanLine(canPlaceWithCamera: canPlaceWithCamera, hasSpotFromTheScan: offeredSpot != nil) {
                            Text(CO2SessionText.placeFooter(canPlaceWithCamera: false, hasRoomSize: model.roomVolume != nil))
                                .accessibilityIdentifier("co2.start.placeNeedsScan")
                        }
                    }
                }
                sensorStatus
                if model.access.line != nil {
                    Section {
                        CO2SensorAccessLine(access: model.access)
                            .plainLine()
                    }
                }
                // Without a scan there's nothing to choose: the sensor is Not placed by itself. Review of task 111: a
                // spot placed at the end of the scan is shown even where the camera can't place; only Place Again needs it.
                if CO2StartSheetPlace.showsPlaceRows(canPlaceWithCamera: canPlaceWithCamera, hasSpotFromTheScan: offeredSpot != nil) {
                    placeSection
                }
                Section {
                    TextField(CO2SessionText.height, text: Binding(get: { heightField.text }, set: { heightField.edited(to: $0) }))
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("co2.start.height")
                } header: {
                    Text(CO2SessionText.heightHeader)
                } footer: {
                    if let issue = heightField.issue {
                        Text(issue)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("co2.start.heightIssue")
                    }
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
                // Task 117: a spot from the scan counts for 24 hours; asked again here, as the page may have stayed open.
                model.refreshSpotFromTheScan()
                takeTheSpotFromTheScan()
                if !canPlaceWithCamera, place == .undecided {
                    place = .notPlaced
                    placeIsTheSheets = true
                }
                chooseTheLastSensor()
            }
            .onChange(of: model.spotFromTheScan) { takeTheSpotFromTheScan() }
            // It may be heard a moment after the sheet opens.
            .onChange(of: model.sensorsInRange.map(\.id)) { chooseTheLastSensor() }
            .fullScreenCover(isPresented: $isPlacingWithCamera) {
                AnnotateView(projectID: projectID, roomID: roomID, placesCO2Sensor: { position in
                    place = .placed(position)
                    placedByTheCamera = (position, environment.arSessionManager.frameAlignment)
                    heightField.placed(at: position, floorY: model.floorY)
                }, cannotPlaceCO2Sensor: {
                    place = place.afterPlacingFailed
                    couldNotPlace = true
                }, wentBackToTheReading: {
                    // Task 120 (audit m6): the person's own choice; nothing is chosen for them and nothing is said.
                    AppLog.record("sensor", "co2 sensor: back to the reading, the choice stays open place=\(place.position == nil ? "none" : "placed")")
                })
            }
        }
    }

    private var placedPosition: CodableVector3? { place.position }

    /// Task 111: a spot placed on the Room Scanned screen is chosen as if this sheet's camera had placed it, with its
    /// height, unless the person already chose. Review of task 111: also where the camera can't place (the spot needs no
    /// camera), over the Not placed the sheet chose by itself.
    private func takeTheSpotFromTheScan() {
        guard offeredSpot == nil, let spot = model.spotFromTheScan,
              CO2StartSheetPlace.takesTheSpot(current: place, choiceIsTheSheets: placeIsTheSheets) else { return }
        place = CO2SensorSpotFromTheScan.startingPlace(.undecided, waiting: spot)
        placeIsTheSheets = false
        heightField.placed(at: spot.position, floorY: model.floorY)
        offeredSpot = spot
        AppLog.record("sensor", "co2 start sheet opens with the spot from the scan room=\(roomID.uuidString)")
    }

    /// The sensor of the last session, when it is in range.
    private func chooseTheLastSensor() {
        sensorID = CO2StartNeeds.sensorToChoose(current: sensorID, last: model.chosen?.sensorID, inRange: model.sensorsInRange.map(\.id))
    }

    #if DEBUG
    /// The simulator has no scan to place in, so a UI test starts the sheet with a place from before.
    static let uiTestAlreadyPlacedArgument = "-uiTestingCO2AlreadyPlaced"
    #endif

    private var placement: CO2SensorPlacement {
        // Task 118: the record goes with the camera's own position only (not with a spot from the scan).
        let frame = placedByTheCamera.flatMap { $0.position == placedPosition ? $0.frame : nil }
        return CO2SensorPlacement(position: placedPosition, heightMeters: height, frameAlignment: frame)
    }

    private var trimmedNotes: String {
        notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func start() {
        guard let sensor else { return }
        model.start(sensor: sensor, placement: placement, notes: trimmedNotes, offeredSpot: offeredSpot)
        dismiss()
    }

    /// What the app is doing with the sensor, on the sheet's background. A button goes on its own row beneath.
    @ViewBuilder private var sensorStatus: some View {
        if model.preparing != nil {
            Section {
                StatusLine(mark: .working, headline: CO2SessionText.gettingSensorReady, identifier: "co2.start.gettingReady")
                    .plainLine()
                if let progress = model.logProgress {
                    CO2LogProgressLine(progress: progress, identifier: "co2.start.readingLog")
                        .plainLine()
                }
            }
        } else if let sensor, model.setupFailed == sensor.id {
            Section {
                StatusLine(mark: .info, headline: CO2SessionText.setupNotDoneLine(failedTries: model.failedSetups[sensor.id] ?? 1, reportedIntervalSeconds: model.reportedIntervals[sensor.id] ?? sensor.intervalSeconds), identifier: "co2.start.setupNotDone")
                    .plainLine()
            }
            .listSectionSpacing(.compact)
            Section {
                Button(CO2SessionText.tryAgain) {
                    Task { await model.prepare(sensor) }
                }
                .accessibilityIdentifier("co2.start.tryAgain")
            }
        }
        if let sensor, !elsewhere.isEmpty {
            readingElsewhereOffer(sensor: sensor)
        } else if model.isStoppingElsewhere {
            Section {
                StatusLine(mark: .working, headline: CO2SessionText.readingTheLog)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("co2.start.stoppingElsewhere")
                    .plainLine()
            }
        }
    }

    @ViewBuilder private var placeSection: some View {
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
            .disabled(!CO2StartSheetPlace.placeButtonIsOn(canPlaceWithCamera: canPlaceWithCamera))
            .accessibilityIdentifier("co2.start.placeWithCamera")
            Button {
                place = .notPlaced
                placeIsTheSheets = false
                // Task b92: a height the camera filled was the camera spot's; a typed one stays.
                heightField.choseNotPlaced()
            } label: {
                HStack {
                    Label(CO2SessionText.notPlacedButton, systemImage: "mappin.slash")
                    Spacer()
                    if place == .notPlaced {
                        Image(systemName: "checkmark")
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                    }
                }
            }
            // Task b80 (item 21): the two answers to "Where it sits" are the same kind of row, both in the tint
            // with their mark and a checkmark on the chosen one.
            .accessibilityIdentifier("co2.start.notPlaced")
        } header: {
            Text(CO2SessionText.placeHeader)
        } footer: {
            Text(CO2SessionText.placeFooter)
                .accessibilityIdentifier("co2.start.placeFooter")
        }
        if couldNotPlace {
            Section {
                StatusLine(mark: .info, headline: place.couldNotPlaceLine, identifier: "co2.start.couldNotPlace")
                    .plainLine()
            }
        }
    }

    /// Build 75: the sensor is still reading in another room. Start is off, and this says where
    /// and offers to stop that one and start here.
    @ViewBuilder
    private func readingElsewhereOffer(sensor: CO2SensorInRange) -> some View {
        let rooms = elsewhere.map(\.roomName)
        Section {
            StatusLine(mark: .info, headline: CO2SessionText.sensorStillReading(inRooms: rooms), detail: place == .undecided ? CO2SessionText.chooseWhereItSitsFirst : nil, identifier: "co2.start.readingElsewhere", detailIdentifier: "co2.start.chooseWhereFirst")
                .plainLine()
        }
        .listSectionSpacing(.compact)
        Section {
            Button(CO2SessionText.stopElsewhereAndStartHere(rooms: rooms.count)) {
                Task {
                    await model.stopElsewhereAndStart(sensor: sensor, placement: placement, notes: trimmedNotes, offeredSpot: offeredSpot)
                    if model.running != nil { dismiss() }
                }
            }
            .disabled(place == .undecided || model.isStoppingElsewhere || model.setupHoldsStart)
            .accessibilityIdentifier("co2.start.stopElsewhere")
        }
    }
}
