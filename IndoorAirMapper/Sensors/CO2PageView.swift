import IndoorAirMapperCore
import SwiftUI

/// Task 89: the room's CO2 page. "Start a reading", then the running session (the settle
/// "you can go" line, the current reading, the chart so far, Stop), and the past sessions with their
/// quality line, each opening its chart. Every reading of the room comes from here.
struct CO2PageView: View {
    let projectID: UUID
    let roomID: UUID
    let model: RoomSensorModel
    /// The room has a scan the camera can place the sensor in.
    let canPlaceWithCamera: Bool
    @State private var isStarting = false

    var body: some View {
        List {
            Section {
                Text(CO2SessionText.pageLine)
                    .accessibilityIdentifier("co2.pageLine")
                    .listRowBackground(Color.clear)
            }
            if let running = model.running {
                CO2RunningSection(model: model, session: running)
            } else {
                Section {
                    Button(CO2SessionText.startReading, systemImage: "play.circle") { isStarting = true }
                        .accessibilityIdentifier("co2.start")
                }
            }
            if model.readingLogOf != nil {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(CO2SessionText.readingTheLog)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("co2.readingLog")
                    .plainLine()
                }
            }
            if let note = model.logNote {
                Section {
                    Text(note)
                        .font(.callout)
                        .accessibilityIdentifier("co2.logNotRead")
                        .plainLine()
                }
            }
            Section(CO2SessionText.pastReadings) {
                if model.pastSessions.isEmpty {
                    Text(CO2SessionText.noPastReadings)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("co2.noPastReadings")
                        .plainLine()
                }
                ForEach(Array(model.pastSessions.enumerated()), id: \.element.id) { index, session in
                    NavigationLink {
                        CO2SessionDetailView(model: model, sessionID: session.id)
                    } label: {
                        CO2PastSessionRow(session: session)
                    }
                    .accessibilityIdentifier("co2.pastSession.\(index)")
                    if session.logReadAt == nil, model.readingLogOf == nil {
                        Button(CO2SessionText.readTheLog) {
                            Task { await model.readLog(of: session.id) }
                        }
                        .accessibilityIdentifier("co2.readLog.\(index)")
                    }
                }
            }
            if model.access.line != nil {
                Section {
                    CO2SensorAccessLine(access: model.access)
                        .plainLine()
                }
            }
        }
        .navigationTitle(CO2SessionText.pageTitle)
        .sheet(isPresented: $isStarting) {
            CO2StartSheet(projectID: projectID, roomID: roomID, model: model, canPlaceWithCamera: canPlaceWithCamera)
        }
        .onAppear { model.pageAppeared() }
        .onDisappear { model.pageDisappeared() }
        // The app's own notice: on the iPad the scene's phase didn't reach this page (build 76).
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            model.catchUpRunningSession()
        }
    }
}

/// The running session: what the sensor reads now, the settle, the chart so far, Stop.
struct CO2RunningSection: View {
    let model: RoomSensorModel
    let session: CO2Session

    var body: some View {
        Section(CO2SessionText.readingNow) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let now = CO2Clock.now()
                let minutes = model.minutes(of: session, now: now)
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent(session.sensorID) {
                        Text(CO2SensorText.liveValue(co2PPM: model.runningSensor?.reading?.co2PPM, ageSeconds: model.runningSensor?.ageSeconds(now: now)))
                            .accessibilityIdentifier("co2.current")
                    }
                    Text(CO2SessionText.placement(session.placement))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text(CO2SessionText.youCanGo)
                        .font(.callout)
                        .accessibilityIdentifier("co2.youCanGo")
                    // What the reading still needs takes the place of the hint, once there's something to say.
                    if let coach = CO2SessionText.coachLine(CO2ReadingCoach.look(minutes: minutes)) {
                        Text(coach)
                            .font(.callout)
                            .accessibilityIdentifier("co2.coach")
                    } else {
                        Text(CO2SessionText.runningAirHint)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("co2.runningAirHint")
                    }
                    CO2SessionChart(minutes: minutes)
                        .frame(height: 220)
                        .id(context.date)
                }
            }
            Button(CO2SessionText.stop, systemImage: "stop.circle", role: .destructive) {
                Task { await model.stop() }
            }
            .accessibilityIdentifier("co2.stop")
        }
    }
}

struct CO2PastSessionRow: View {
    let session: CO2Session

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
            Text(session.logReadAt == nil ? CO2SessionText.logWaits : (session.quality.map(CO2SessionText.qualityLine) ?? ""))
                .font(.callout)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("co2.quality")
            if let air = CO2SessionText.pastRowAirLine(session) {
                Text(air)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("co2.pastRowAir")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A past session: where the sensor sat, its quality line, the notes, the chart.
struct CO2SessionDetailView: View {
    let model: RoomSensorModel
    let sessionID: UUID

    var body: some View {
        List {
            if let session = model.sessions.first(where: { $0.id == sessionID }) {
                Section {
                    LabeledContent(CO2SessionText.sensorSection, value: session.sensorID)
                    Text(CO2SessionText.placement(session.placement))
                    if let quality = session.quality, session.logReadAt != nil {
                        Text(CO2SessionText.qualityLine(quality))
                            .accessibilityIdentifier("co2.detail.quality")
                    } else {
                        Text(CO2SessionText.logWaits)
                            .accessibilityIdentifier("co2.detail.quality")
                    }
                    if !session.notes.isEmpty {
                        Text(session.notes)
                            .foregroundStyle(.secondary)
                    }
                }
                Section(CO2SessionText.chartTitle) {
                    CO2SessionChart(minutes: model.minutes(of: session))
                        .frame(height: 300)
                }
                CO2AirSection(model: model, session: session)
            }
        }
        .navigationTitle(model.sessions.first { $0.id == sessionID }?.startedAt.formatted(date: .abbreviated, time: .shortened) ?? CO2SessionText.pageTitle)
    }
}

/// Who was in the room during a finished reading, and the fresh air that works out from it.
struct CO2AirSection: View {
    let model: RoomSensorModel
    let session: CO2Session
    @State private var peopleAtStart = 1
    @State private var peopleChanges: [PeopleRow] = []
    @State private var airChanges: [TimeRow] = []
    @State private var airCleanerRunning = false
    @State private var loaded = false
    @State private var betaIsOpen = false
    #if DEBUG
    @Environment(\.ipadDriveOpensBeta) private var driveOpensBeta
    #endif

    private struct PeopleRow: Identifiable {
        let id = UUID()
        var at: Date
        var people: Int
    }

    private struct TimeRow: Identifiable {
        let id = UUID()
        var at: Date
    }

    private var range: ClosedRange<Date> { session.startedAt...(session.stoppedAt ?? session.startedAt) }
    private var isWorking: Bool { model.workingOutAirOf == session.id }

    var body: some View {
        Section {
            Stepper(value: $peopleAtStart, in: 0...200) {
                LabeledContent(CO2SessionText.peopleAtStart, value: "\(peopleAtStart)")
            }
            .accessibilityIdentifier("co2.air.peopleAtStart")
            ForEach($peopleChanges) { $row in
                DatePicker(CO2SessionText.peopleChange, selection: $row.at, in: range, displayedComponents: [.date, .hourAndMinute])
                Stepper(value: $row.people, in: 0...200) {
                    LabeledContent(CO2SessionText.peopleSection, value: "\(row.people)")
                }
                .accessibilityIdentifier("co2.air.people")
                Button(CO2SessionText.remove, role: .destructive) { peopleChanges.removeAll { $0.id == row.id } }
            }
            Button(CO2SessionText.addPeopleChange, systemImage: "person.badge.plus") {
                var at = session.stoppedAt ?? session.startedAt
                #if DEBUG
                // UI tests: the time, without the wheels, which a clock change or midnight can break.
                at.addTimeInterval(-60 * Double(UserDefaults.standard.integer(forKey: "uiTestingPeopleLeftMinutesAgo")))
                #endif
                peopleChanges.append(PeopleRow(at: at, people: 0))
            }
            .accessibilityIdentifier("co2.air.addPeople")
            ForEach($airChanges) { $row in
                DatePicker(CO2SessionText.airChangedAt, selection: $row.at, in: range, displayedComponents: [.date, .hourAndMinute])
                Button(CO2SessionText.remove, role: .destructive) { airChanges.removeAll { $0.id == row.id } }
            }
            Button(CO2SessionText.addAirChange, systemImage: "wind") {
                airChanges.append(TimeRow(at: session.stoppedAt ?? session.startedAt))
            }
            .accessibilityIdentifier("co2.air.addAirChange")
            Toggle(CO2SessionText.airCleanerToggle, isOn: $airCleanerRunning)
                .accessibilityIdentifier("co2.air.cleaner")
            if !isWorking {
                Button(CO2SessionText.workOutAir, systemImage: "function") {
                    let people = [CO2SessionAir.PeopleChange(at: session.startedAt, people: peopleAtStart)] + peopleChanges.map { .init(at: $0.at, people: $0.people) }
                    Task { await model.workOutAir(of: session.id, air: CO2SessionAir(peopleChanges: people, airChangedAt: airChanges.map(\.at), airCleanerRunning: airCleanerRunning)) }
                }
                .accessibilityIdentifier("co2.air.workOut")
            }
        } header: {
            Text(CO2SessionText.airSection)
        } footer: {
            // What the work is doing and what it said, under the white rows.
            VStack(alignment: .leading, spacing: 6) {
                if isWorking {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(CO2SessionText.workingOutAir)
                            .foregroundStyle(Color.primary)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let note = model.airNote {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(Color.primary)
                        .accessibilityIdentifier("co2.air.note")
                }
                Text(CO2SessionText.airFooter)
            }
        }
        .onAppear(perform: load)
        if let estimate = session.air?.estimate, !isWorking {
            Section {
                if estimate.fitsTheReadings {
                    ForEach(estimate.airChangesPerHour.indices, id: \.self) { index in
                        Text(CO2SessionText.airLine(airChangesPerHour: estimate.airChangesPerHour[index], litersPerSecond: estimate.litersPerSecond[index]))
                            .accessibilityIdentifier("co2.air.result.\(index)")
                            .listRowBackground(Color.clear)
                    }
                    // What was saved with this number, not the toggle as it stands now.
                    if session.air?.airCleanerRunning == true {
                        Text(CO2SessionText.airCleanerLine)
                            .font(.callout)
                            .accessibilityIdentifier("co2.air.cleanerLine")
                            .listRowBackground(Color.clear)
                    }
                } else {
                    Text(CO2SessionText.airLooksOff)
                        .accessibilityIdentifier("co2.air.looksOff")
                        .listRowBackground(Color.clear)
                }
            } footer: {
                Text(CO2SessionText.airModelFooter)
            }
            if let risk = estimate.infectionRiskPercent, risk.isFinite {
                Section {
                    DisclosureGroup(isExpanded: $betaIsOpen) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(CO2SessionText.riskLine(percent: risk))
                                .font(.callout)
                                .accessibilityIdentifier("co2.air.risk")
                            ForEach(CO2SessionText.betaLines, id: \.self) { line in
                                Text(line)
                                    .font(.footnote)
                            }
                        }
                        Link(CO2SessionText.aboutCaimiraLink, destination: CO2SessionText.aboutCaimiraURL)
                        Link(CO2SessionText.paperLink, destination: CO2SessionText.paperURL)
                    } label: {
                        // On the label: on the whole group it would replace the identifiers inside it.
                        Text(CO2SessionText.betaLabel)
                            .accessibilityIdentifier("co2.air.beta")
                    }
                }
            }
        }
    }

    private func load() {
        #if DEBUG
        if driveOpensBeta { betaIsOpen = true }
        #endif
        guard !loaded else { return }
        loaded = true
        guard let air = session.air else { return }
        peopleAtStart = air.peopleChanges.first?.people ?? 1
        peopleChanges = air.peopleChanges.dropFirst().map { PeopleRow(at: $0.at, people: $0.people) }
        airChanges = air.airChangedAt.map { TimeRow(at: $0) }
        airCleanerRunning = air.airCleanerRunning ?? false
    }
}
