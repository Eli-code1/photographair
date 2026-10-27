import IndoorAirMapperCore
import SwiftUI

/// Task 89: the room's CO2 page. "Start a reading", then the running session (the settle
/// countdown, the current reading, the chart so far, Stop), and the past sessions with their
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
                }
            }
            if let note = model.logNote {
                Section {
                    Text(note)
                        .font(.callout)
                        .accessibilityIdentifier("co2.logNotRead")
                }
            }
            Section(CO2SessionText.pastReadings) {
                if model.pastSessions.isEmpty {
                    Text(CO2SessionText.noPastReadings)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("co2.noPastReadings")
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
                }
            }
        }
        .navigationTitle(CO2SessionText.pageTitle)
        .sheet(isPresented: $isStarting) {
            CO2StartSheet(projectID: projectID, roomID: roomID, model: model, canPlaceWithCamera: canPlaceWithCamera)
        }
        .onAppear { model.pageAppeared() }
        .onDisappear { model.pageDisappeared() }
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
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent(session.sensorID) {
                        Text(CO2SensorText.liveValue(co2PPM: model.runningSensor?.reading?.co2PPM, ageSeconds: model.runningSensor?.ageSeconds(now: now)))
                            .accessibilityIdentifier("co2.current")
                    }
                    Text(CO2SessionText.placement(session.placement))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Text(CO2SessionText.settling(secondsLeft: CO2SessionRules.settleSecondsLeft(start: session.startedAt, now: now)))
                        .font(.callout)
                        .accessibilityIdentifier("co2.settle")
                    CO2SessionChart(minutes: model.minutes(of: session, now: now))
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
            }
        }
        .navigationTitle(model.sessions.first { $0.id == sessionID }?.startedAt.formatted(date: .abbreviated, time: .shortened) ?? CO2SessionText.pageTitle)
    }
}
