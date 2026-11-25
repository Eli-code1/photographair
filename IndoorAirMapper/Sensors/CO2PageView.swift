import IndoorAirMapperCore
import SwiftUI

/// Task 89: the room's CO2 page. "Start a Reading", then the running session (the current reading, the
/// chart so far, Stop), and the past sessions, each opening its chart. Every reading of the room comes from here.
struct CO2PageView: View {
    let projectID: UUID
    let roomID: UUID
    let model: RoomSensorModel
    /// The room has a scan the camera can place the sensor in.
    let canPlaceWithCamera: Bool
    @State private var isStarting = false
    /// A reading that just stopped and can give the fresh air opens by itself.
    @State private var openedSession: UUID?
    @State private var pageIsOnScreen = false

    var body: some View {
        List {
            if model.sessions.isEmpty {
                Section {
                    Text(CO2SessionText.pageLine)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("co2.pageLine")
                        .plainLine()
                }
            }
            if let line = model.saveWatch.line {
                Section {
                    StatusLine(mark: .info, headline: line, identifier: "co2.notSaved")
                        .plainLine()
                }
            }
            if let line = model.sessionsLine {
                Section {
                    StatusLine(mark: .info, headline: line, identifier: "co2.sessionsLine")
                        .plainLine()
                }
            }
            if let running = model.running {
                CO2RunningSection(model: model, session: running, stopped: openIfItCanGiveTheFreshAir, isShowing: isShowing)
            } else {
                Section {
                    Button(CO2SessionText.startReading, systemImage: "play.circle") { isStarting = true }
                        .disabled(model.sessionsFileIsHeld)
                        .accessibilityIdentifier("co2.start")
                }
            }
            if let progress = model.logProgress {
                Section {
                    CO2LogProgressLine(progress: progress, identifier: "co2.readingLog")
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
                        CO2PastSessionRow(session: session, whyNot: model.whyNoAir(of: session), minutes: model.minutes(of: session))
                    }
                    .accessibilityIdentifier("co2.pastSession.\(index)")
                }
            }
            if model.access.line != nil {
                Section {
                    CO2SensorAccessLine(access: model.access)
                        .plainLine()
                }
            }
        }
        // Task b80 (item 2): a page mostly of plain lines, so the small gap between Sections, not the one
        // made for groups of white rows.
        .listSectionSpacing(.compact)
        .navigationTitle(CO2SessionText.pageTitle)
        // Small, as on a reading's own page: the large title stood further left than every plain line under it.
        .navigationBarTitleDisplayMode(.inline)
        // Task b86: the title with its small Beta tag; the plain title above stays for the back button.
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 6) {
                    Text(CO2SessionText.pageTitle)
                        .font(.headline)
                    BetaTag()
                }
                .fixedSize()
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("co2.pageTitle")
            }
        }
        .navigationDestination(item: $openedSession) { id in
            CO2SessionDetailView(model: model, sessionID: id)
        }
        .sheet(isPresented: $isStarting) {
            CO2StartSheet(projectID: projectID, roomID: roomID, model: model, canPlaceWithCamera: canPlaceWithCamera)
        }
        .onAppear {
            pageIsOnScreen = true
            model.pageAppeared()
        }
        .onDisappear {
            pageIsOnScreen = false
            model.pageDisappeared()
        }
        // The app's own notice: on the iPad the scene's phase didn't reach this page (build 76).
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            model.catchUpRunningSession()
        }
    }

    /// The finished reading, opened or in the list, is what's on screen.
    private func isShowing(_ id: UUID) -> Bool {
        CO2AfterStopScreen.asksAboutReminder(readingID: id, openedReading: openedSession, pageIsOnScreen: pageIsOnScreen)
    }

    private func openIfItCanGiveTheFreshAir(_ id: UUID) {
        // Someone who went elsewhere while the log came off the sensor isn't pulled back.
        guard CO2AfterStopScreen.opensReading(model.sessions.first(where: { $0.id == id }), pageIsOnScreen: pageIsOnScreen, whyNot: { model.whyNoAir(of: $0) }) else { return }
        openedSession = id
    }
}

/// The running session: what the sensor reads now, where it sits, how long it has run, the chart so far.
/// Stop is the only white row.
struct CO2RunningSection: View {
    let model: RoomSensorModel
    let session: CO2Session
    let stopped: (UUID) -> Void
    let isShowing: (UUID) -> Bool
    @State private var stopWarning: CO2StopWarning?

    var body: some View {
        Section(CO2SessionText.readingNow) {
            VStack(alignment: .leading, spacing: 10) {
                // Only the words "just now" change every second.
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    currentReading(now: CO2Clock.now())
                }
                // A minute on the sensor's clock: a 3 day reading has about 4,300 points to draw.
                TimelineView(.periodic(from: .now, by: CO2Clock.realSeconds(60))) { _ in
                    minuteByMinute(now: CO2Clock.now())
                }
            }
            .plainLine()
        }
        Section {
            Button(CO2SessionText.stop, systemImage: "stop.circle") {
                // A reading that couldn't give the fresh air gets a calm word first (the owner, 2026-11-06).
                let now = CO2Clock.now()
                let look = model.coachLook(of: session, minutes: model.minutes(of: session, now: now))
                if let warning = CO2StopWarning.make(session: session, now: now, look: look) {
                    stopWarning = warning
                } else {
                    stop()
                }
            }
            .accessibilityIdentifier("co2.stop")
            .confirmationDialog(
                stopWarning?.title ?? "",
                isPresented: Binding(get: { stopWarning != nil }, set: { if !$0 { stopWarning = nil } }),
                titleVisibility: .visible,
                presenting: stopWarning
            ) { warning in
                Button(warning.stopButton, role: .destructive) { stop() }
                    .accessibilityIdentifier("co2.stop.anyway")
                Button(warning.keepButton, role: .cancel) {}
                    .accessibilityIdentifier("co2.stop.keep")
            } message: { warning in
                Text(warning.message)
            }
        }
    }

    private func stop() {
        let id = session.id
        Task {
            await model.stop()
            stopped(id)
            await model.askReminderPermissionAfterStop(stillShowing: { isShowing(id) })
        }
    }

    /// What the radio last heard, or the last reading the iPad holds when it hears nothing now.
    @ViewBuilder private func currentReading(now: Date) -> some View {
        let last = model.readings.last { $0.session.id == session.id && $0.co2PPM != nil }
        let heard = model.runningSensor?.reading?.co2PPM
        let value = heard ?? last?.co2PPM
        let age = heard != nil ? model.runningSensor?.ageSeconds(now: now) : last.map { max(Int(now.timeIntervalSince($0.time)), 0) }
        VStack(alignment: .leading, spacing: 2) {
            if let value {
                Text(CO2SensorText.ppm(value))
                    .font(.title.weight(.medium))
                    .monospacedDigit()
                    .accessibilityIdentifier("co2.current")
            }
            Text(CO2SensorText.currentLine(ageSeconds: age, sensorID: session.sensorID))
                .detailLine()
        }
    }

    @ViewBuilder private func minuteByMinute(now: Date) -> some View {
        let minutes = model.minutes(of: session, now: now)
        VStack(alignment: .leading, spacing: 6) {
            if let placement = CO2SessionText.placement(session.placement) {
                Text(placement)
                    .detailLine()
            }
            // Task b92 (the owner): no placement advice on the page. The check stays in the saved answer, the export and
            // Settings > Diagnostics.
            CO2NextStepsView(steps: CO2NextSteps.make(session: session, now: now, look: model.coachLook(of: session, minutes: minutes)))
            if CO2ChartRules.isAway(minutes: minutes, start: session.startedAt, now: now) {
                Text(CO2SessionText.runningAway)
                    .detailLine()
                    .accessibilityIdentifier("co2.away")
            }
            CO2SessionChart(minutes: minutes, redraw: .running(start: session.startedAt, now: now, readingsHeld: model.readings.count))
                .equatable()
                .frame(height: 240)
                .padding(.top, 10)
        }
    }
}

struct CO2PastSessionRow: View {
    let session: CO2Session
    let whyNot: CO2AirRules.Refusal?
    /// For the reason's own numbers (task b85). A finished reading's minutes are worked out once by the model.
    let minutes: [CO2SessionMinute]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
            Text(session.logReadAt == nil ? session.logWaitingLine : (session.quality.map { CO2SessionText.duration(minutes: $0.minutesRun) } ?? ""))
                .detailLine()
                .accessibilityIdentifier("co2.quality")
            // Build 84: a reading that stopped by itself at the sensor's limit says so, calmly.
            if let line = CO2SessionText.stoppedByItselfLine(session) {
                Text(line)
                    .detailLine()
                    .accessibilityIdentifier("co2.pastRowStoppedByItself")
            }
            if let air = CO2SessionText.pastRowAirLine(session, whyNot: whyNot, minutes: minutes) {
                Text(air)
                    .detailLine()
                    .accessibilityIdentifier("co2.pastRowAir")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A past session: where the sensor sat, the chart, the fresh air's answer, the form it came from, and
/// last of all the infection estimate. The form lives here so the chart's marks move with it.
struct CO2SessionDetailView: View {
    let model: RoomSensorModel
    let sessionID: UUID
    @State private var form = CO2AirForm()
    @State private var formIsLoaded = false

    private static let answerAnchor = "co2.air.answer"

    private var session: CO2Session? { model.sessions.first { $0.id == sessionID } }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if let session {
                    factLines(session)
                    let minutes = model.minutes(of: session)
                    let domain = CO2ChartRules.pastDomain(start: session.startedAt, stop: session.stoppedAt ?? session.startedAt)
                    // With the form hidden there's no row to take a mark away.
                    let hasForm = session.logReadAt != nil && (session.air?.estimate != nil || model.whyNoAir(of: session) == nil)
                    // Before its log is in, a reading has nothing to draw: its fact lines say when the minutes come.
                    if CO2ChartRules.hasReadings(minutes) {
                        Section(CO2SessionText.chartTitle) {
                            CO2SessionChart(minutes: minutes,
                                            redraw: .finished(start: session.startedAt, stop: session.stoppedAt ?? session.startedAt,
                                                              marks: hasForm ? CO2ChartRules.marks(peopleChanges: form.peopleChanges(startedAt: session.startedAt), airChangedAt: form.airRows.map(\.at), domain: domain) : [],
                                                              readingsHeld: model.readings.count))
                                // Only when its marks or readings change, not on each tap of the form.
                                .equatable()
                                .frame(height: 300)
                                .padding(.top, 4)
                                .plainLine()
                        }
                    }
                    CO2AirSection(model: model, session: session, minutes: minutes, form: $form, formIsLoaded: formIsLoaded, answerAnchor: Self.answerAnchor)
                }
            }
            // Task b80 (item 2): plain lines, the chart and the answer without a white row's gaps between them.
            .listSectionSpacing(.compact)
            .onChange(of: model.workingOutAirOf) { old, new in
                guard old == sessionID, new == nil else { return }
                withAnimation { proxy.scrollTo(Self.answerAnchor, anchor: .top) }
            }
        }
        .navigationTitle(session?.startedAt.formatted(date: .abbreviated, time: .shortened) ?? CO2SessionText.pageTitle)
        .navigationBarTitleDisplayMode(.inline)
        .co2HardTopEdge()
        // Again when the log comes in with the page open: a change couldn't be checked against readings
        // that weren't there yet.
        .task(id: session?.logReadAt) {
            guard let session else { return }
            // b87 fix round 1 (B1): the openings, so the question asks about the fall the running page used.
            await model.loadOpenings(of: session)
            let prefilled = CO2AirForm.needsPrefill(saved: session.air) ? await model.prefilledAirChanges(of: session) : []
            if formIsLoaded {
                form.addPrefilled(prefilled)
            } else {
                form = CO2AirForm(saved: session.air, prefilledAirChanges: prefilled)
                formIsLoaded = true
            }
        }
    }

    /// Facts, on the screen's background: nothing here can be tapped.
    @ViewBuilder private func factLines(_ session: CO2Session) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(CO2SessionText.sensorLine(session.sensorID))
                if let placement = CO2SessionText.placement(session.placement) {
                    Text(placement)
                }
                if let line = CO2SessionText.stoppedByItselfLine(session) {
                    Text(line)
                        .accessibilityIdentifier("co2.detail.stoppedByItself")
                }
                if session.logReadAt == nil {
                    Text(session.logWaitingLine)
                        .accessibilityIdentifier("co2.detail.quality")
                } else {
                    if let agedOff = session.logAgedOffBefore {
                        Text(CO2SessionText.agedOffLine(before: agedOff))
                            .accessibilityIdentifier("co2.detail.agedOff")
                    }
                    if let line = session.quality.flatMap(CO2SessionText.leftOutLine) {
                        Text(line)
                            .accessibilityIdentifier("co2.detail.quality")
                    }
                }
                if !session.notes.isEmpty {
                    Text(session.notes)
                        .detailLine()
                        .accessibilityIdentifier("co2.detail.notes")
                }
            }
            .plainLine()
        }
    }
}

private extension CO2Session {
    /// What a reading still waiting for its log says, on its row and on its page.
    var logWaitingLine: String {
        logIsGone ? CO2SessionText.logGone : CO2SessionText.logWaits(session: self, now: CO2Clock.now())
    }
}

private extension View {
    /// The list's top edge stays a clean line under the bar, where iOS has the setting.
    @ViewBuilder func co2HardTopEdge() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.hard, for: .top)
        } else {
            self
        }
    }
}

/// The fresh air of a finished reading: the answer, what it was worked out from, the estimate. When the
/// fit would refuse whoever was there, one line takes the place of the form.
struct CO2AirSection: View {
    let model: RoomSensorModel
    let session: CO2Session
    let minutes: [CO2SessionMinute]
    @Binding var form: CO2AirForm
    /// Until then the form holds nothing yet, which says nothing about the answer.
    let formIsLoaded: Bool
    let answerAnchor: String
    @State private var betaIsOpen = false
    @State private var peopleRework: Task<Void, Never>?
    #if DEBUG
    @Environment(\.ipadDriveOpensBeta) private var driveOpensBeta
    #endif

    private var range: ClosedRange<Date> { session.startedAt...(session.stoppedAt ?? session.startedAt) }
    private var isWorking: Bool { model.workingOutAirOf == session.id }
    private var estimate: CO2SessionAir.Estimate? { session.air?.estimate }
    private var formIsStale: Bool { formIsLoaded && form.differs(from: session.air, startedAt: session.startedAt) }
    /// A room with nothing placed in it can be scanned again, and its size changes under the number.
    private var sizeIsStale: Bool { CO2AirExchange.roomSizeChanged(air: session.air, volumeCubicMeters: model.roomVolume) }
    private var isStale: Bool { formIsStale || sizeIsStale }

    /// The reason to show instead of the form. An answer saved earlier keeps its form.
    private var whyNot: CO2AirRules.Refusal? {
        guard estimate == nil, session.air?.exchange == nil, session.logReadAt != nil else { return nil }
        return model.whyNoAir(of: session)
    }

    private var timeOnly: Bool {
        Calendar.current.isDate(range.lowerBound, inSameDayAs: range.upperBound)
    }

    private var pickerParts: DatePickerComponents {
        timeOnly ? [.hourAndMinute] : [.date, .hourAndMinute]
    }

    /// Audit SENS-2: the answer asks whether more people were in the room.
    private var asksAboutPeople: Bool {
        session.air?.asksAboutPeople == true
    }

    var body: some View {
        answerSection
            // Audit SENS-2: when the page asks about people, a new count works the answer out again, once the person
            // has stopped tapping for a moment (each Work Out reads the whole log). Review 2, M3: only a count that
            // differs from the saved one, so opening the page (the saved count loading into the form) starts nothing.
            .onChange(of: form.peopleAtStart) { _, _ in
                peopleRework?.cancel()
                guard formIsLoaded, form.reworksForPeople(saved: session.air) else { return }
                let sessionID = session.id
                let startedAt = session.startedAt
                peopleRework = Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    guard !Task.isCancelled,
                          form.reworksForPeople(saved: model.sessions.first(where: { $0.id == sessionID })?.air) else { return }
                    await model.workOutAir(of: sessionID, air: form.air(startedAt: startedAt))
                    // Review 2, S1: the count can't change while it works (the steppers wait), but a Work Out of another
                    // reading may have held this one off: a count still not saved gets one more turn.
                    guard !Task.isCancelled, model.workingOutAirOf == nil,
                          form.reworksForPeople(saved: model.sessions.first(where: { $0.id == sessionID })?.air) else { return }
                    await model.workOutAir(of: sessionID, air: form.air(startedAt: startedAt))
                }
            }
        if session.logReadAt != nil, whyNot == nil {
            formSections
        }
        betaSection
            .onAppear {
                #if DEBUG
                if driveOpensBeta { betaIsOpen = true }
                #endif
            }
    }

    // MARK: The answer

    @ViewBuilder private var answerSection: some View {
        if isWorking {
            Section {
                StatusLine(mark: .working, headline: CO2SessionText.workingOutAir)
                    .accessibilityElement(children: .combine)
                    .plainLine()
                    .id(answerAnchor)
            }
        } else if let whyNot {
            Section {
                StatusLine(mark: .info, headline: CO2SessionText.whyNotLine(whyNot, minutes: minutes), identifier: "co2.air.whyNot")
                    .plainLine()
            }
        } else if let air = session.air, case .newAnswer(let exchange) = AirExchangeText.choice(for: air), let value = AirExchangeText.answerValue(exchange) {
            // Task b85j: the free-background answer is the one shown; CAiMIRA's number stays in the file and Diagnostics.
            // Task b97: a used rough answer shows as rough, with its way back.
            switch AirExchangeText.answerKind(exchange) {
            case .firm: firmAnswer(exchange, air: air, value: value)
            case .rough: roughAnswer(value: value, reason: AirExchangeText.firmReasonLine(for: air), isTheAnswer: true, button: air.roughAnswerButton)
            }
        } else if let air = session.air, case .roughOffered(let rise, let reason) = AirExchangeText.choice(for: air), let value = AirExchangeText.answerValue(rise) {
            // Task b97: no fall gave a number, the rise did: offered, never used by itself.
            roughAnswer(value: value, reason: reason, isTheAnswer: false, button: air.roughAnswerButton)
        } else if let air = session.air, case .noRate(let line) = AirExchangeText.choice(for: air) {
            // The owner, 2026-11-06: with no rate from the new method, its reason and what to do next time, never
            // CAiMIRA's number.
            Section {
                StatusLine(mark: .info, headline: line, isMuted: isStale, identifier: "co2.air.noRate")
                    .plainLine()
                    .id(answerAnchor)
                peopleQuestionCount
                staleLine
            }
        } else if let air = session.air, case .legacy = AirExchangeText.choice(for: air) {
            // Fix round 2 (the re-review's N1, the owner's decision A): worked out by CAiMIRA before the new method,
            // so no number, no doubt and no estimate here, only the line to work it out again. The fit stays in the file.
            Section {
                StatusLine(mark: .info, headline: AirExchangeText.legacyLine, identifier: "co2.air.workOutAgain")
                    .plainLine()
                    .id(answerAnchor)
            }
        } else if let note = model.airNote(of: session.id) {
            Section {
                StatusLine(mark: .info, headline: note, isMuted: isStale, identifier: "co2.air.note")
                    .plainLine()
                    .id(answerAnchor)
                staleLine
            }
        }
    }

    /// Audit SENS-2, the owner's choice "Ask about people": the people count right under the question; a change works
    /// the answer out again by itself. Review 2, S4: above a rough answer too.
    private var questionShowsCount: Bool { asksAboutPeople && formIsLoaded && !isWorking }

    @ViewBuilder private var peopleQuestionCount: some View {
        if questionShowsCount {
            Stepper(value: $form.peopleAtStart, in: 0...200) {
                LabeledContent(CO2SessionText.peopleAtStart) {
                    Text("\(form.peopleAtStart)")
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                }
            }
            .disabled(model.workingOutAirOf != nil)
            .accessibilityIdentifier("co2.air.morePeople.count")
        }
    }

    /// Task b97 (the owner's choices of 2026-11-08): the firm answer, from a fall, in a white label and value row under
    /// its header, then its lines as before.
    @ViewBuilder private func firmAnswer(_ exchange: AirExchangeResult, air: CO2SessionAir, value: String) -> some View {
        Section {
            answerRow(value, identifier: "co2.air.result.0")
                .id(answerAnchor)
        } header: {
            Text(AirExchangeText.firmHeader)
                .accessibilityIdentifier("co2.air.answerHeader")
        } footer: {
            Text(AirExchangeText.firmFooter(exchange))
                .accessibilityIdentifier("co2.air.firm.footer")
        }
        Section {
            if let detail = AirExchangeText.detail(exchange) {
                Text(detail)
                    .detailLine()
                    .accessibilityIdentifier("co2.air.detail")
                    .plainLine()
            }
            ForEach(Array(exchangeLines(exchange).enumerated()), id: \.offset) { index, line in
                Text(line)
                    .detailLine()
                    .accessibilityIdentifier("co2.air.exchange.\(index)")
                    .plainLine()
            }
            if exchange.incomingAir == .houseAir {
                Text(AirExchangeText.oneSensorNote)
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("co2.air.oneSensor")
                    .plainLine()
            }
            if air.airCleanerRunning == true {
                Text(CO2SessionText.airCleanerLine)
                    .detailLine()
                    .accessibilityIdentifier("co2.air.cleanerLine")
                    .plainLine()
            }
            roughRoomSizeLine
            staleLine
        }
    }

    /// Audit H6: the scan gave only a rough room size. Review of task 92, L3: beside every answer that uses the size.
    @ViewBuilder private var roughRoomSizeLine: some View {
        if model.roomVolumeIsRough {
            Text(CO2SessionText.roughRoomSizeLine)
                .detailLine()
                .accessibilityIdentifier("co2.air.roughRoomSize")
                .plainLine()
        }
    }

    /// Task b97: the rough answer from CO2 rising after people came in, offered (Use the Rough Answer) or used (Leave It
    /// Out). The reason no fall gave a number comes first, as with no answer; the header stays Rough Answer after it's
    /// used. Stale, the row is muted and the button waits for Work Out, as the beta section does. Fix round 1 (M1): the
    /// button is the one the saved answer says the tap can do (`CO2SessionAir.roughAnswerButton`), so the page and
    /// Leave It Out always agree.
    @ViewBuilder private func roughAnswer(value: String, reason: String?, isTheAnswer: Bool, button: CO2SessionAir.RoughAnswerButton?) -> some View {
        if let reason {
            Section {
                StatusLine(mark: .info, headline: reason, isMuted: isStale, identifier: "co2.air.noRate")
                    .plainLine()
                    .id(answerAnchor)
                peopleQuestionCount
            }
        }
        Section {
            answerRow(value, identifier: isTheAnswer ? "co2.air.result.0" : "co2.air.rough.offer")
                .id(reason == nil ? answerAnchor : "co2.air.rough.row")
        } header: {
            Text(AirExchangeText.roughHeader)
                .accessibilityIdentifier("co2.air.answerHeader")
        } footer: {
            // Kind shouldKnow: a calm line in the normal text color.
            Text(AirExchangeText.riseAnswerLine)
                .foregroundStyle(.primary)
                .accessibilityIdentifier("co2.air.rough.footer")
        }
        Section {
            if !isStale, let button {
                switch button {
                case .useIt:
                    Button(AirExchangeText.useRoughAnswer) { model.useRoughAnswer(of: session.id) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("co2.air.rough.use")
                        .plainLine()
                case .leaveItOut:
                    Button(AirExchangeText.leaveOutRoughAnswer) { model.leaveOutRoughAnswer(of: session.id) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("co2.air.rough.leaveOut")
                        .plainLine()
                }
            }
            roughRoomSizeLine
            staleLine
        }
    }

    /// A calculated value: one white label and value row, its unit in the value.
    private func answerRow(_ value: String, identifier: String) -> some View {
        LabeledContent(AirExchangeText.answerRowLabel) {
            Text(value)
                .foregroundStyle(isStale ? Color.secondary : Color.primary)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .foregroundStyle(isStale ? Color.secondary : Color.primary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    /// What came in, and what was left out of the reading, under the answer.
    private func exchangeLines(_ exchange: AirExchangeResult) -> [String] {
        AirExchangeText.answerLines(exchange, readings: CO2AirExchange.readings(minutes))
    }

    @ViewBuilder private var staleLine: some View {
        if isStale {
            Text(formIsStale ? CO2SessionText.airStale : CO2SessionText.airStaleRoomSize)
                .foregroundStyle(.primary)
                .accessibilityIdentifier("co2.air.stale")
                .plainLine()
        }
    }

    // MARK: The form

    @ViewBuilder private var formSections: some View {
        if formIsLoaded, !isWorking, let fall = form.fallToAsk(model.fallToAsk(of: session)) {
            fallQuestion(fall)
        }
        Section {
            // Review 2, S4: while the question's own count shows, the page carries one row for it, not two.
            if !questionShowsCount {
                Stepper(value: $form.peopleAtStart, in: 0...200) {
                    LabeledContent(CO2SessionText.peopleAtStart) {
                        Text("\(form.peopleAtStart)")
                            .foregroundStyle(.primary)
                            .monospacedDigit()
                    }
                }
                // Review 2, S1: a count changed while the answer is worked out would be dropped, so it waits.
                .disabled(model.workingOutAirOf != nil)
                .accessibilityIdentifier("co2.air.peopleAtStart")
            }
            ForEach($form.peopleRows) { $row in
                peopleRow($row)
            }
            Button(CO2SessionText.addPeopleChange, systemImage: "person.badge.plus") {
                form.peopleRows.append(.init(at: newPeopleTime, people: 0))
            }
            .accessibilityIdentifier("co2.air.addPeople")
            ForEach($form.airRows) { $row in
                airRow($row)
            }
            Button(CO2SessionText.addAirChange, systemImage: "wind") {
                form.airRows.append(.init(at: newTime))
            }
            .accessibilityIdentifier("co2.air.addAirChange")
            Toggle(CO2SessionText.airCleanerToggle, isOn: $form.airCleanerRunning)
                .accessibilityIdentifier("co2.air.cleaner")
        } header: {
            Text(CO2SessionText.airSection)
        } footer: {
            Text(CO2SessionText.airFooter)
        }
        if !isWorking {
            Section {
                Button(CO2SessionText.workOutAir) {
                    let air = form.air(startedAt: session.startedAt)
                    Task { await model.workOutAir(of: session.id, air: air) }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("co2.air.workOut")
                .plainLine()
            } footer: {
                if modelFooterPlace == .workOut {
                    modelFooter
                }
            }
        }
    }

    // MARK: The model's credit, at the end of the page

    /// Task b80 (item 6): the CERN line names where the number came from, so it goes under the last Section
    /// of the page, as Calendar and Health put a source at the end, not between the answer and the form.
    private enum ModelFooterPlace { case none, answer, workOut, beta }

    private var showsBeta: Bool {
        guard let air = session.air, !isWorking, !isStale else { return false }
        return CO2AirExchange.riskPercent(of: air) != nil
    }

    private var modelFooterPlace: ModelFooterPlace {
        // Task b85j: the CERN line goes only with the beta, the one thing on the page CAiMIRA still makes.
        showsBeta ? .beta : .none
    }

    private var modelFooter: some View {
        Text(CO2SessionText.airModelFooter)
    }

    /// Status on the screen's background, and three real buttons of one weight: none is the expected answer.
    private func fallQuestion(_ fall: CO2Fall) -> some View {
        Section {
            StatusLine(headline: CO2SessionText.fallQuestion(at: fall.startedAt, readingFrom: range.lowerBound, to: range.upperBound),
                          identifier: "co2.fall.question")
                .plainLine()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { fallButtons(fall) }
                VStack(alignment: .leading, spacing: 10) { fallButtons(fall) }
            }
            .plainLine()
        }
    }

    @ViewBuilder private func fallButtons(_ fall: CO2Fall) -> some View {
        fallButton(CO2SessionText.fallEveryoneLeft, .everyoneLeft, identifier: "co2.fall.everyoneLeft", fall)
        // Not where a row at that time couldn't get a number.
        if form.offersAirChangedAnswer(about: fall, minutes: minutes) {
            fallButton(CO2SessionText.fallAirChanged, .airChanged, identifier: "co2.fall.airChanged", fall)
        }
        fallButton(CO2SessionText.fallNeither, .neither, identifier: "co2.fall.neither", fall)
    }

    private func fallButton(_ title: String, _ answer: CO2SessionAir.FallQuestion.Answer, identifier: String, _ fall: CO2Fall) -> some View {
        Button(title) {
            form.answer(answer, about: fall, at: CO2Clock.now())
            model.saveFallAnswer(of: session.id, question: form.fallQuestion)
        }
        .buttonStyle(.bordered)
        .fixedSize()
        .accessibilityIdentifier(identifier)
    }

    /// When CO2 moved most, so a row left as it is still counts. Not on a row that's already there.
    private var newTime: Date {
        let taken = form.peopleRows.map(\.at) + form.airRows.map(\.at)
        return CO2AirRules.defaultChangeTime(minutes: minutes, avoiding: taken) ?? range.upperBound
    }

    private var newPeopleTime: Date {
        #if DEBUG
        // UI tests: the time, without the wheels, which a clock change or midnight can break.
        let minutesAgo = UserDefaults.standard.integer(forKey: "uiTestingPeopleLeftMinutesAgo")
        if minutesAgo > 0 { return range.upperBound.addingTimeInterval(-60 * Double(minutesAgo)) }
        #endif
        return newTime
    }

    private func peopleRow(_ row: Binding<CO2AirForm.PeopleRow>) -> some View {
        let id = row.wrappedValue.id
        let picker = DatePicker(CO2SessionText.peopleChange, selection: row.at, in: range, displayedComponents: pickerParts)
            .fixedSize()
        let stepper = Stepper(value: row.people, in: 0...200) {
            Text(CO2SessionText.peopleLabel(row.wrappedValue.people))
                .foregroundStyle(.primary)
                .monospacedDigit()
        }
        .fixedSize()
        .accessibilityIdentifier("co2.air.people")
        let remove = removeButton { form.peopleRows.removeAll { $0.id == id } }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                picker
                Spacer(minLength: 0)
                stepper
                remove
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    picker
                    Spacer(minLength: 0)
                    remove
                }
                stepper
            }
        }
    }

    private func airRow(_ row: Binding<CO2AirForm.TimeRow>) -> some View {
        let id = row.wrappedValue.id
        return HStack(spacing: 16) {
            DatePicker(selection: row.at, in: range, displayedComponents: pickerParts) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(CO2SessionText.airChangedAt)
                    if row.wrappedValue.isFromRoomLog {
                        Text(CO2SessionText.fromRoomLog)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("co2.air.fromLog")
                    }
                }
            }
            removeButton { form.airRows.removeAll { $0.id == id } }
        }
        .accessibilityIdentifier("co2.air.airRow")
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "minus.circle")
        }
        .buttonStyle(.borderless)
        .tint(Color.secondary)
        .accessibilityLabel(CO2SessionText.remove)
        .accessibilityIdentifier("co2.air.remove")
    }

    // MARK: The estimate, last

    /// It goes with a stale answer, until the number is worked out again.
    @ViewBuilder private var betaSection: some View {
        if let air = session.air, !isWorking, !isStale, let risk = CO2AirExchange.riskPercent(of: air) {
            Section {
                DisclosureGroup(isExpanded: $betaIsOpen) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(CO2SessionText.riskLine(percent: risk))
                            .frame(maxWidth: 720, alignment: .leading)
                            .accessibilityIdentifier("co2.air.risk")
                        ForEach(CO2SessionText.betaLines, id: \.self) { line in
                            Text(line)
                                .font(.footnote)
                                .frame(maxWidth: 720, alignment: .leading)
                        }
                        if model.roomVolumeIsRough {
                            Text(CO2SessionText.roughRoomSizeLine)
                                .font(.footnote)
                                .frame(maxWidth: 720, alignment: .leading)
                        }
                    }
                    Link(CO2SessionText.aboutCaimiraLink, destination: CO2SessionText.aboutCaimiraURL)
                    Link(CO2SessionText.paperLink, destination: CO2SessionText.paperURL)
                } label: {
                    // On the label: on the whole group it would replace the identifiers inside it.
                    Text(CO2SessionText.betaLabel)
                        .accessibilityIdentifier("co2.air.beta")
                }
            } footer: {
                if modelFooterPlace == .beta {
                    modelFooter
                }
            }
        }
    }
}
