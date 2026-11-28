import SwiftUI
import IndoorAirMapperCore

/// A room's actions and its metadata form (spec §48 to §52). Edits save on their own shortly
/// after the user stops typing (spec §94), so there is no Save button to forget.
struct RoomDetailView: View {
    let projectID: UUID
    let roomID: UUID

    private enum FullScreenFlow: String, Identifiable {
        case scan, annotate
        var id: String { rawValue }
    }

    /// Long enough to avoid a write per keystroke, short enough that a quick exit loses nothing.
    private static let saveDelay: Duration = .milliseconds(600)

    @Environment(AppEnvironment.self) private var environment
    /// Task 10: to tell "the room screen was left" from "another screen covers it".
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @State private var values: RoomMetadataFormValues?
    @State private var metadataSaves = RoomMetadataSaveQueue()
    @State private var fullScreenFlow: FullScreenFlow?
    @State private var errorMessage: String?
    /// Design batch E (review D, N1): the alert's title says what failed.
    @State private var errorTitle = AlertTitles.roomNotLoaded
    /// Task 10: true when the room was scanned but its room.usdz is not on disk.
    @State private var isModelFileMissing = false
    /// Task 10: what the verdict of today says about a scan of an older rule, nil for nothing.
    @State private var olderScanNote: String?
    /// Task 10: true while "Annotate in AR" gets the session ready, so a second tap does nothing.
    @State private var isPreparingToPlace = false
    /// Task 10: what the AR session note of the room screen needs from the room record.
    @State private var scanState: (status: ScanStatus, source: GeometrySource?) = (.notScanned, nil)
    /// IDs that more than one sampler of this room shares (older rooms may have them).
    @State private var duplicateSamplerLines: [String] = []
    /// Task 53: the room has the map of its scan (world-map.arworldmap).
    @State private var hasWorldMap = false
    /// Task 53: "Scan Again" on the annotation screen, when the room was not found.
    @State private var scansAfterAnnotation = false
    /// Task 139: the room the scan flow ended in; another room than this one after "Scan as New Room".
    @State private var scanLandedOn: UUID?
    /// Task 66: the room has a room model, so it counts as scanned.
    @State private var hasRoomModel = false
    /// Task 82: the room's CO2 sensor and its readings.
    @State private var sensors: RoomSensorModel?
    /// Task 89: the room's CO2 page shows.
    @State private var showsCO2Page = false
    /// 2026-10-27: the room's pictures nobody has checked yet; none of them goes to the lab before.
    @State private var picturesWaiting = 0
    @State private var roomDirectory: URL?
    @State private var showsPictureReview = false
    /// Task 88: where the room's pictures stand with their checks; Review Pictures opens only once each has its answer.
    @State private var pictureChecks: PictureCheckReadiness.State?
    /// Task 88: Review Pictures on the scan-finished screen asked for the check while the iPad was still checking, so it
    /// opens as soon as every picture has its answer, while this screen shows.
    @State private var opensCheckWhenReady = false

    /// Task b86a: "Send This Room to the Lab" in the room's menu asks the question again.
    @State private var asksAgain = false

    /// Task b86a, fix round 1: the answer couldn't be saved, so the screen says so where the question is.
    @State private var answerNotSaved = false
    /// Task b85a, b86a: what the marks of the off time say about this room, read from its folder when the
    /// screen loads and when `offMarksRevision` changes (a walk, an answer), not on every redraw (review note 7).
    @State private var offFacts = OffFacts()
    /// Task b109: where the iPad was when the room's last scan started; task 90: shown by its street and town only.
    @State private var location: RoomLocation?
    /// Task b116: the iPad's answer about location, read again whenever the app becomes active.
    @State private var locationPermission: LocationPermission = .notDetermined

    private struct OffFacts: Equatable {
        /// The room has the mark of the off time (`SyncOffMarks`): it stays on this iPad.
        var staysOnThisIPad = false
        var state: SyncOffRoomState = .notRecordedWhileOff
        var projectGoesToo = false
        var labHasAnEarlierVersion = false

        init() {}

        init(roomDirectory: URL) {
            staysOnThisIPad = SyncOffMarks.roomStays(roomDirectory: roomDirectory)
            state = SyncOffChoice.state(roomDirectory: roomDirectory)
            projectGoesToo = SyncOffChoice.projectGoesToo(roomDirectory: roomDirectory)
            labHasAnEarlierVersion = SyncOffChoice.labHasAnEarlierVersion(roomDirectory: roomDirectory)
        }
    }

    private var staysOnThisIPad: Bool { offFacts.staysOnThisIPad }

    private var walkPending: Bool {
        _ = environment.syncEngine.offMarksRevision
        return environment.syncEngine.offWalkPending
    }

    private var asksOnScreen: Bool {
        SyncOffChoice.asksOnScreen(offFacts.state, sendsToLab: environment.syncEngine.sendsToLab, walkPending: walkPending)
    }

    private var question: String {
        SyncOffChoice.question(labHasAnEarlierVersion: offFacts.labHasAnEarlierVersion)
    }

    /// Task b86a: the line under the question, only when the project goes with the room.
    private var questionDetail: String? {
        SyncOffChoice.questionDetail(projectGoesToo: offFacts.projectGoesToo)
    }

    private func refreshOffFacts() {
        guard let roomDirectory else { return }
        offFacts = OffFacts(roomDirectory: roomDirectory)
    }

    private func answerRoomQuestion(sends: Bool) {
        guard let roomDirectory else { return }
        flushPendingSave()
        // Fix round 1: an answer that couldn't be saved changed nothing; the screen says so, calmly.
        answerNotSaved = !environment.syncEngine.answerRoomQuestion(roomDirectory: roomDirectory, sends: sends)
        refreshOffFacts()
        Task { await countWaitingPictures() }
    }

    var body: some View {
        Form {
            actionsSection
            // Task b86a: a room recorded while Send to the lab was off asks once, where the screen talks
            // about sending, whether to send it. The question sits on the screen's background over its
            // two buttons, as the Check Pictures card does. Kept rooms ask no more (the menu row asks again).
            if asksOnScreen {
                Section {
                    Button(SyncText.sendRoomButton, systemImage: "arrow.up.circle") { answerRoomQuestion(sends: true) }
                        .accessibilityIdentifier("room.sendToLab")
                    Button(SyncText.keepRoomButton, systemImage: "ipad") { answerRoomQuestion(sends: false) }
                        .accessibilityIdentifier("room.keepOnThisIPad")
                } header: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(question)
                            .font(.headline)
                        if let questionDetail {
                            Text(questionDetail)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        if answerNotSaved {
                            Text(SyncText.roomAnswerNotSaved)
                                .font(.subheadline)
                                .accessibilityIdentifier("room.answerNotSaved")
                        }
                    }
                    // Color.primary: a header dims the style `.primary`, and this one is to be read.
                    .foregroundStyle(Color.primary)
                    .textCase(nil)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("room.notSentQuestion")
                }
            }
            // 2026-10-27: a picture goes to the lab only after someone checked it for people.
            // Nothing to check for someone who chose not to send.
            if tasks.showsPictureCheck, roomDirectory != nil, !environment.syncEngine.consentDeclined, !staysOnThisIPad {
                Section {
                    Button(PictureReviewText.cardButton, systemImage: "person.crop.rectangle.badge.xmark") {
                        flushPendingSave()
                        showsPictureReview = true
                    }
                    // Task 88: usable once the pictures are counted. Task 102: also while they're being checked; Review
                    // Pictures then gives the checks 5 more seconds.
                    .disabled(!(pictureChecks?.opens ?? false))
                    .pictureCheckTestValue(pictureChecks)
                    .accessibilityIdentifier("room.checkPictures")
                } header: {
                    // The message over its button, on the screen's background.
                    VStack(alignment: .leading, spacing: 4) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(PictureReviewText.cardTitle(sendingToLab: environment.syncEngine.sendsToLab))
                                .font(.headline)
                            Text(PictureReviewText.cardDetail(waiting: picturesWaiting))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        // Color.primary: a header dims the style `.primary`, and this one is to be read.
                        .foregroundStyle(Color.primary)
                        .accessibilityElement(children: .combine)
                        .accessibilityValue(lookAheadValue)
                        .accessibilityIdentifier("room.picturesWaiting")
                        // Task 88: while the iPad checks the pictures, a small line right over the button.
                        PictureCheckReadinessLine(state: pictureChecks, prefix: "room")
                    }
                    .textCase(nil)
                }
            }
            // Task 82, task 89: the room's CO2 row, under the actions; it opens the CO2 page. Task b110: after the scan,
            // or whenever the room already holds a reading.
            if let sensors, tasks.showsCO2Row {
                CO2RoomSection(model: sensors) {
                    flushPendingSave()
                    showsCO2Page = true
                }
            }
            // `Binding($values)` force unwraps on every read; `Binding.pending` never traps.
            if let current = values {
                RoomMetadataFields(projectID: projectID, roomID: roomID, values: Binding.pending($values, current: current), location: location,
                                   offersTurnOnLocation: TurnOnLocationRule.offers(savedLocation: location, permission: locationPermission, mode: RoomLocationRecorder.shared.launchMode))
            }
        }
        .navigationTitle(values?.name ?? "")
        .overlay(alignment: .topLeading) { pictureBookReadout }
        .watchesPictureChecks(ofRoomAt: tasks.showsPictureCheck ? roomDirectory : nil, refresh: picturesWaiting, state: $pictureChecks)
        .onChange(of: pictureChecks) { _, state in
            guard opensCheckWhenReady, state?.opens == true, fullScreenFlow == nil, !showsPictureReview else { return }
            opensCheckWhenReady = false
            if picturesWaiting > 0 { showsPictureReview = true }
        }
        .sheet(isPresented: $showsPictureReview) {
            if let roomDirectory {
                PictureReviewView(directory: roomDirectory, sendingToLab: environment.syncEngine.sendsToLab) {
                    environment.syncEngine.roomChanged()
                    Task { await countWaitingPictures() }
                }
                // Page size, so a hand or a foot at the edge of a picture is easy to see.
                .presentationSizing(.page)
            }
        }
        // Task 89: the page shares this screen's model, so the readings of a running session go on.
        .navigationDestination(isPresented: $showsCO2Page) {
            if let sensors {
                CO2PageView(projectID: projectID, roomID: roomID, model: sensors, canPlaceWithCamera: canPlaceCO2SensorWithCamera)
            }
        }
        .fullScreenCover(item: $fullScreenFlow, onDismiss: {
            // Task 139 (store recheck, pass 14): after "Scan as New Room" the new room's screen takes this one's place,
            // so the new scan shows where the user ends up and Back still leads to the project.
            if let landed = scanLandedOn {
                scanLandedOn = nil
                if showsRoom(landed) { return }
            }
            if scansAfterAnnotation {
                scansAfterAnnotation = false
                fullScreenFlow = .scan
            }
            Task {
                await load()
                // Review of task 111: the CO2 model was made before this scan; the spot placed at its end comes with it.
                await sensors?.reloadTheScan()
                await countWaitingPictures()
                openCheckAskedForByTheScan()
            }
        }) { flow in
            switch flow {
            case .scan: ScanFlowView(projectID: projectID, roomID: roomID, onLanding: { scanLandedOn = $0 })
            case .annotate: AnnotateView(projectID: projectID, roomID: roomID, onScanAgain: { scansAfterAnnotation = true })
            }
        }
        // Task b86a: the menu row asks the same question again.
        .alert(question, isPresented: $asksAgain) {
            Button(SyncText.sendRoomButton) { answerRoomQuestion(sends: true) }
            Button(SyncText.keepRoomButton, role: .cancel) {}
        } message: {
            if let questionDetail { Text(questionDetail) }
        }
        .alert(errorTitle, isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button(RoomScreenText.okButton, role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onChange(of: environment.syncEngine.offMarksRevision) { _, _ in
            refreshOffFacts()
        }
        .onChange(of: values) { _, newValue in
            guard let newValue else { return }
            metadataSaves.schedule(newValue, after: Self.saveDelay, write: save)
        }
        // Leaving the foreground flushes edits without waiting for the typing delay (spec §94).
        .onChange(of: scenePhase) { _, newPhase in
            // Build 75: a running reading went on while the app was away, so its chart catches up.
            guard newPhase != .active else {
                locationPermission = RoomLocationRecorder.shared.permission
                sensors?.catchUpRunningSession()
                return
            }
            flushPendingSave()
        }
        // Task 82: the iPad listens for the sensor on the room screen, and on a camera screen of a
        // room with a chosen sensor after the camera's first seconds (`AranetScanRules`).
        .onChange(of: environment.arSessionManager.activeRoomID) { _, active in
            sensors?.cameraRuns(active == roomID)
        }
        .onAppear {
            locationPermission = RoomLocationRecorder.shared.permission
            sensors?.roomScreenAppeared()
        }
        .onDisappear {
            opensCheckWhenReady = false
            flushPendingSave()
            sensors?.roomScreenDisappeared()
            // Task 10: leaving the room ends its AR session, covering the room screen does not.
            RoomSessionController(environment: environment).handle(
                .roomScreenDisappeared(roomIsStillOnNavigationPath: router.path.contains(.room(projectID: projectID, roomID: roomID))),
                roomID: roomID
            )
        }
        .task {
            environment.diagnostics.currentProjectID = projectID
            environment.diagnostics.currentRoomID = roomID
            guard values == nil else { return }
            await load()
            await countWaitingPictures()
            openCheckAskedForByTheScan()
            // Audit CO2UI-8: a screen left during its first load makes no sensor model: nothing would stop its
            // listening, and it would take the sensor's announcements from the next room's screen.
            if sensors == nil, !Task.isCancelled {
                let syncEngine = environment.syncEngine
                let model = RoomSensorModel(projectID: projectID, roomID: roomID, store: environment.projectStore, scanner: environment.co2Sensors) {
                    syncEngine.roomChanged()
                }
                await model.load(stillWanted: { !Task.isCancelled })
                guard !Task.isCancelled else { return }
                model.roomScreenAppeared()
                if environment.arSessionManager.activeRoomID == roomID { model.cameraRuns(true) }
                sensors = model
                OpenRoomSensors.hold(model, roomID: roomID)
            }
        }
    }

    /// Audit TEST-11, UI tests of `-seedPictureReview` only: what the room's picture book holds, so a test reads back
    /// what Done saved ("stays 2, send 1"). Nothing everywhere else.
    @ViewBuilder private var pictureBookReadout: some View {
        #if DEBUG
        if PictureReviewSeeder.isRequested, let roomDirectory {
            let decisions = SyncPeopleBook.load(fromDirectory: roomDirectory).decisions.values
            Color.clear
                .frame(width: 4, height: 4)
                .accessibilityElement()
                .accessibilityLabel("picture book")
                .accessibilityValue("stays \(decisions.filter { $0 == .stays }.count), send \(decisions.filter { $0 == .send }.count)")
                .accessibilityIdentifier("room.debug.pictureBook")
        }
        #endif
    }

    /// Task b110, UI tests of `-seedPictureReview` only: how many passes of the look ahead have ended ("passes: 1"), so
    /// the test opens Check Pictures after the first (fix round 1, review M6). Empty everywhere else.
    private var lookAheadValue: String {
        #if DEBUG
        if PictureReviewSeeder.isRequested { return "passes: \(environment.picturePrecheck.passesDone)" }
        #endif
        return ""
    }

    /// Task b114: Check Pictures on the scan-finished screen closed the scan, so the check opens here, once.
    /// Task 88: while the iPad still checks the pictures, it opens as soon as they all have their answers.
    private func openCheckAskedForByTheScan() {
        guard environment.picturesWaiting.takePendingCheck(roomID: roomID), roomDirectory != nil, picturesWaiting > 0 else { return }
        if pictureChecks?.opens == true {
            showsPictureReview = true
        } else {
            opensCheckWhenReady = true
        }
    }

    /// 2026-10-27: the pictures of the room that wait for a check before they can go to the lab.
    private func countWaitingPictures() async {
        #if DEBUG
        if let seeded = PictureReviewSeeder.directory {
            roomDirectory = seeded
            picturesWaiting = PictureReview.tiles(of: PictureReview.waiting(inRoomDirectory: seeded)).count
            return
        }
        #endif
        guard let directory = await environment.projectStore.roomDirectoryURL(projectID: projectID, roomID: roomID) else { return }
        roomDirectory = directory
        refreshOffFacts()
        picturesWaiting = await Task.detached { PictureReview.tiles(of: PictureReview.waiting(inRoomDirectory: directory)).count }.value
    }

    /// Task b110 (the owner, 2026-11-18: "scan a room first before they can do much else"): what the screen offers
    /// besides its actions and details, from the package's rule.
    private var tasks: RoomTasks {
        // A file that couldn't be read just now counts as readings too, so its line still shows on the CO2 row.
        let hasCO2Readings = sensors.map { !$0.sessions.isEmpty || !$0.readings.isEmpty || $0.sessionsFileIsHeld || $0.sessionsLine != nil } ?? false
        return RoomScreenRules.tasks(isScanned: isScanned, hasCO2Readings: hasCO2Readings, picturesWaiting: picturesWaiting)
    }

    private var isScanned: Bool {
        RoomFirstButtonRule.isScanned(scanStatus: scanState.status, hasRoomModel: hasRoomModel)
    }

    /// Task 66: which button is the big one and which rows follow, from the package's rule.
    private var layout: RoomActionsLayout {
        RoomFirstButtonRule.layout(
            isScanned: isScanned,
            offersAnnotateInAR: RoomActionsPolicy.showsAnnotateInAR(activeRoomID: environment.arSessionManager.activeRoomID, roomID: roomID, canComeBack: canComeBack),
            listsCandidates: environment.featureFlags.automaticHVACDetection
        )
    }

    @ViewBuilder
    private var actionsSection: some View {
        let layout = layout
        // Task 66: the step the room needs next, one big filled button at the top, alone.
        // Design batch B: the line that this iPad cannot scan, once, under it.
        Section {
            // Task b80 (item 7): inside the margins, on the white rows' text edge. Build 84: only a room not
            // scanned yet has a big button (Scan Room); a scanned room's actions are all rows.
            if let first = layout.first {
                firstButton(first)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            // Task b110: the one line under Scan Room until the room has a scan.
            if layout.first == .scanRoom, tasks.showsScanFirstLine {
                Text(RoomScreenText.scanFirstLine)
                    .detailLine()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("room.scanFirstLine")
            }
            // Polish pass 2026-11-16: under the big button when there is one. A scanned room has none, so the
            // line goes under its rows, next to Scan Again (it stood alone above them).
            if layout.first != nil, showsCannotScanLine {
                cannotScanLine
                    .listRowBackground(Color.clear)
            }
        }
        // An unscanned room has no rows under its big button: no empty section and its gap then (build 83).
        let offersSendRow = SyncOffChoice.offersMenuRow(offFacts.state, sendsToLab: environment.syncEngine.sendsToLab, walkPending: walkPending)
        if layout.first != .scanRoom || offersSendRow || !duplicateSamplerLines.isEmpty || (answerNotSaved && !asksOnScreen) || isModelFileMissing {
            Section {
                ForEach(RoomScreenRules.rows(of: layout), id: \.self) { row in
                    actionRow(row)
                }
                // Task b86a: the way back from Keep on This iPad, a plain row with the room's other actions.
                if SyncOffChoice.offersMenuRow(offFacts.state, sendsToLab: environment.syncEngine.sendsToLab, walkPending: walkPending) {
                    Button {
                        flushPendingSave()
                        asksAgain = true
                    } label: {
                        Label {
                            Text(SyncText.sendRoomRow)
                                .foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: "arrow.up.circle")
                        }
                    }
                    .accessibilityIdentifier("room.sendThisRoomToLab")
                }
                ForEach(duplicateSamplerLines, id: \.self) { line in
                    NavigationLink(value: AppRoute.review(projectID: projectID, roomID: roomID)) {
                        Text(line)
                            .detailLine()
                    }
                    .accessibilityIdentifier("room.duplicateSamplerID")
                }
            } footer: {
                // The notes about the room, under the white rows: they say something, they do nothing.
                VStack(alignment: .leading, spacing: 4) {
                    if layout.first == nil, showsCannotScanLine {
                        // The footer's own size and grey, like the notes under it.
                        Text(ScanError.unsupportedDevice.localizedDescription)
                            .accessibilityIdentifier("room.unsupportedDeviceMessage")
                    }
                    // Task b86a, fix round 1: the menu row's answer couldn't be saved (the question isn't
                    // on the screen then, so the line sits under the row that asked).
                    if answerNotSaved, !asksOnScreen {
                        Text(SyncText.roomAnswerNotSaved)
                            .foregroundStyle(Color.primary)
                            .accessibilityIdentifier("room.answerNotSaved")
                    }
                    if isModelFileMissing {
                        Text(ScanRules.modelFileMissingNote)
                            .accessibilityIdentifier("room.modelFileMissingNote")
                    }
                    // Task 10: whether samplers and vents can be placed with the camera. Task 73: nothing
                    // about the iPad's place; the camera runs only while a camera screen shows.
                    RoomSessionRows(
                        roomID: roomID,
                        scanStatus: scanState.status,
                        geometrySource: scanState.source,
                        sessionHoldsThisRoom: environment.arSessionManager.activeRoomID == roomID,
                        olderScanNote: environment.arSessionManager.hasPassedPositionCheck
                            && environment.arSessionManager.activeRoomID == roomID ? nil : olderScanNote,
                        canComeBack: canComeBack
                    )
                }
                // Build 79: the system grey of a footer, as Apple's footers are.
            }
        }
    }

    private var showsCannotScanLine: Bool {
        RoomScreenRules.showsCannotScanLine(isLiDARSupported: environment.isLiDARSupported, layout: layout)
    }

    /// Under the big button, in the grey of a detail line.
    private var cannotScanLine: some View {
        Text(ScanError.unsupportedDevice.localizedDescription)
            .detailLine()
            .accessibilityIdentifier("room.unsupportedDeviceMessage")
    }

    /// A plain row under the big button (`RoomScreenRules.rows`).
    @ViewBuilder
    private func actionRow(_ row: RoomScreenRow) -> some View {
        switch row {
        case .reviewIn3D:
            NavigationLink(value: AppRoute.review(projectID: projectID, roomID: roomID)) {
                Label(RoomFirstButtonRule.title(of: .reviewIn3D), systemImage: "cube")
            }
            .accessibilityIdentifier("room.reviewButton")
        case .vents:
            NavigationLink(value: AppRoute.hvacCandidates(projectID: projectID, roomID: roomID)) {
                Label(RoomFirstButtonRule.candidatesTitle, systemImage: "fan")
            }
            .accessibilityIdentifier("room.hvacCandidatesButton")
        case .placeSamplersAndVents:
            // Build 83 (the owner): placing is always a plain row in a scanned room, never the big button.
            // Build 84 (the owner): its words in the tint, like Scan Again, since both open the camera.
            Button(RoomScreenRules.title(of: .placeSamplersAndVents), systemImage: "mappin.and.ellipse") { open(.annotate) }
                .accessibilityIdentifier("room.annotateButton")
        case .scanAgain:
            Button(RoomFirstButtonRule.scanAgainTitle, systemImage: "camera.viewfinder") { open(.scan) }
                .disabled(!canScan)
                .accessibilityIdentifier("room.scanButton")
        }
    }

    /// Full width and filled, so it is the first thing the eye finds on the screen.
    private func firstButton(_ button: RoomFirstButton) -> some View {
        let title = RoomFirstButtonRule.title(of: button)
        let (systemImage, identifier, isDisabled): (String, String, Bool) = switch button {
        case .scanRoom: ("camera.viewfinder", "room.scanButton", !canScan)
        case .annotateInAR: ("mappin.and.ellipse", "room.annotateButton", false)
        case .reviewIn3D: ("cube", "room.reviewButton", false)
        }
        return Button {
            switch button {
            case .scanRoom: open(.scan)
            case .annotateInAR: open(.annotate)
            case .reviewIn3D: router.path.append(.review(projectID: projectID, roomID: roomID))
            }
        } label: {
            // Task b80 (item 7): the control's own font; `.controlSize(.large)` gives the height.
            Label(title, systemImage: systemImage)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(isDisabled)
        .accessibilityIdentifier(identifier)
    }

    /// Task 53: "Annotate in AR" can find this room again with the map of its scan.
    private var canComeBack: Bool {
        guard environment.arSessionManager.activeRoomID != roomID else { return false }
        #if DEBUG
        // UI tests only: the simulator has no LiDAR and the in-memory store keeps no files.
        if ProcessInfo.processInfo.arguments.contains(Self.uiTestRoomCanComeBackArgument) { return true }
        #endif
        return environment.featureFlags.worldMapPersistence && environment.isLiDARSupported
            && SessionLifetimeRules.canComeBack(scanStatus: scanState.status, geometrySource: scanState.source, hasWorldMap: hasWorldMap)
    }

    static let uiTestRoomCanComeBackArgument = "-uiTestingRoomCanComeBack"
    /// UI tests only: the simulator has no LiDAR, so Scan and Scan Again stay off there; with the stand-in capture
    /// (`-useMockRoomCapture`) this lets a test scan from the room screen.
    static let uiTestRoomScreenScansArgument = "-uiTestingRoomScreenScans"

    private var canScan: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(Self.uiTestRoomScreenScansArgument) { return true }
        #endif
        return environment.isLiDARSupported
    }

    private var canPlaceCO2SensorWithCamera: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(Self.uiTestRoomCanComeBackArgument) { return true }
        #endif
        return CO2PlacementRules.canPlaceWithCamera(activeRoomID: environment.arSessionManager.activeRoomID, roomID: roomID, canComeBack: canComeBack)
    }

    /// Task 139: this screen gives its place on the path to the screen of `room`. False when `room` is this room.
    private func showsRoom(_ room: UUID) -> Bool {
        let steps = router.path.map { route -> ScanFlowLanding.Step in
            switch route {
            case .project(let id): return .project(id)
            case .room(let project, let room): return .room(project, room)
            default: return .other
            }
        }
        let landed = ScanFlowLanding.path(steps, landingOn: room, from: roomID)
        guard landed != steps else { return false }
        AppLog.record("scan", "the room screen shows the room the scan went into")
        router.path = zip(router.path, landed).map { route, step in
            if case .room(let project, let room) = step { return .room(projectID: project, roomID: room) }
            return route
        }
        return true
    }

    private func open(_ flow: FullScreenFlow) {
        flushPendingSave()
        guard flow == .annotate else {
            fullScreenFlow = flow
            return
        }
        // Task 10: the alignment lock is set before the annotation screen opens. The position
        // in the room is confirmed on the annotation screen, where the user sees the camera.
        guard !isPreparingToPlace else { return }
        // Task 53: a room whose session has ended is found again on the annotation screen,
        // which shows the camera while the user looks around. Task 73: that is the ordinary
        // way, because closing a camera screen ends the session (`SessionLifetimeRules`). The
        // branch below is for a session that still holds the room (the device self test).
        guard environment.arSessionManager.activeRoomID == roomID else {
            fullScreenFlow = flow
            return
        }
        isPreparingToPlace = true
        Task {
            await RoomSessionController(environment: environment)
                .prepareForPlacing(projectID: projectID, roomID: roomID, confirmingPosition: false)
            isPreparingToPlace = false
            fullScreenFlow = flow
        }
    }

    private func load() async {
        await flushPendingSave()?.value
        let revision = metadataSaves.revision
        do {
            let room = try await environment.projectStore.loadRoom(projectID: projectID, roomID: roomID)
            let loaded = RoomMetadataFormValues(room: room)
            if metadataSaves.acceptReload(loaded, showing: values, startingAt: revision) {
                values = loaded
            }
            location = room.location
            nameThePlaceIfNeeded(room.location)
            scanState = (room.scanStatus, room.geometrySource)
            hasRoomModel = (try? await environment.projectStore.loadGeometry(projectID: projectID, roomID: roomID)) != nil
            let annotations = try? await environment.projectStore.loadAnnotations(projectID: projectID, roomID: roomID)
            if let annotations {
                let ids = annotations.samplers.map(\.samplerID)
                duplicateSamplerLines = SamplerFormValidator.duplicateIDs(in: ids).map {
                    SamplerFormValidator.duplicateLine(id: $0, count: SamplerFormValidator.count(of: $0, in: ids))
                }
            }
            let store = environment.projectStore
            isModelFileMissing = ScanRules.isModelFileMissing(
                geometrySource: room.geometrySource,
                hasModelFile: await store.artifactURL(.usdz, projectID: projectID, roomID: roomID) != nil,
                storeKeepsFiles: await store.roomDirectoryURL(projectID: projectID, roomID: roomID) != nil
            )
            olderScanNote = await RoomSessionController(environment: environment).olderScanNote(projectID: projectID, roomID: roomID)
            hasWorldMap = await WorldMapFiles.read(store: store, projectID: projectID, roomID: roomID) != nil
        } catch {
            errorTitle = AlertTitles.roomNotLoaded
            errorMessage = error.localizedDescription
        }
    }

    /// Task 90: a room with a location and no street and town yet asks Apple Maps once, while the screen shows.
    private func nameThePlaceIfNeeded(_ saved: RoomLocation?) {
        guard RoomPlaceName.needsLookup(saved) else { return }
        let store = environment.projectStore
        Task {
            if let named = await RoomPlaceNamer.shared.nameIfNeeded(store: store, projectID: projectID, roomID: roomID, location: saved) {
                location = named
            }
        }
    }

    @discardableResult
    private func flushPendingSave() -> Task<Void, Never>? {
        metadataSaves.flush(values, write: save)
    }

    /// Task b110 (task b109's review): one step of the store (`RoomMetadataSaving`) that applies only the fields the
    /// person edited to the freshest record, so a location, a scan or a door saved meanwhile is never undone.
    private func save(_ values: RoomMetadataFormValues, baseline: RoomMetadataFormValues) async -> Bool {
        let store = environment.projectStore
        do {
            guard let update = try await RoomMetadataSaving.save(values, baseline: baseline, store: store, projectID: projectID, roomID: roomID, now: Date()) else { return false }
            guard update.changed else { return true }
            environment.diagnostics.recordSave(succeeded: true, what: "room")
            // Task 103: every change is still written to the room's change file (the export and the lab get it); the
            // room screen just no longer lists them.
            _ = await RoomChangesRecorder.recordRoomWideChanges(store: store, projectID: projectID, previous: update.before, updated: update.after)
            return true
        } catch {
            AppLog.persistence.error("Room metadata save failed: \(error.localizedDescription, privacy: .public)")
            errorTitle = AlertTitles.roomNotSaved
            errorMessage = error.localizedDescription
            environment.diagnostics.recordSave(succeeded: false, what: "room")
            return false
        }
    }
}

private struct RoomMetadataFields: View {
    let projectID: UUID
    let roomID: UUID
    @Binding var values: RoomMetadataFormValues
    var location: RoomLocation?
    /// Task b116: the person said no to the location question and the room has none.
    var offersTurnOnLocation = false

    private var issues: [RoomMetadataIssue] { RoomMetadataForm.issues(for: values) }

    var body: some View {
        // Design batch B (E12): a value keeps its label once the placeholder is gone.
        Section {
            LabeledContent(RoomScreenText.nameLabel) {
                TextField(RoomScreenText.nameLabel, text: $values.name, prompt: Text(""))
                    .multilineTextAlignment(.trailing)
                    // Task 141: the empty prompt left an empty field without a name for VoiceOver.
                    .accessibilityLabel(RoomScreenText.nameLabel)
                    .accessibilityIdentifier("room.nameField")
            }
            LabeledContent(RoomScreenText.numberLabel) {
                TextField(RoomScreenText.numberLabel, text: $values.roomNumber, prompt: Text(""))
                    .multilineTextAlignment(.trailing)
                    // Task 141: the empty prompt left an empty field without a name for VoiceOver.
                    .accessibilityLabel(RoomScreenText.numberLabel)
                    .accessibilityIdentifier("room.roomNumberField")
            }
            // Task b109: saved on its own when a scan starts, so it's shown, never edited. Task 90: the row shows
            // the street and town from Apple Maps; no name (offline, or Apple had none), no row.
            if let place = RoomLocationText.value(location) {
                LabeledContent(RoomLocationText.label, value: place)
                    .accessibilityIdentifier("room.location")
            } else if offersTurnOnLocation {
                // Task b116 (the owner: "Turn on location should be added."): a small action in the tint, like Scan
                // Again, to this app's page in the iPad's Settings. Nothing is taken then; the next scan saves it.
                LabeledContent(RoomLocationText.label) {
                    Button(TurnOnLocationText.button) {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("room.turnOnLocationButton")
                }
            }
        } header: {
            Text(RoomScreenText.roomHeader)
        } footer: {
            // Task 141: no footer at all when it has nothing to say: an empty one was a nameless element for VoiceOver.
            if issues.contains(.nameRequired) || (location == nil && offersTurnOnLocation) {
                VStack(alignment: .leading, spacing: 4) {
                    if issues.contains(.nameRequired) {
                        Text(RoomMetadataForm.message(for: .nameRequired)).foregroundStyle(.red)
                    }
                    if location == nil, offersTurnOnLocation {
                        Text(TurnOnLocationText.line)
                            .accessibilityIdentifier("room.turnOnLocationLine")
                    }
                }
            }
        }

        Section {
            // Task 103 (the owner): no History row; the question about doors and windows with their own answer stays.
            // Review of task 103 (minor 5): each question is attached to its own answer row, so on an iPad it pops up
            // from the Doors or Windows answer just changed, not from the middle of the screen.
            statePicker(RoomMetadataForm.doorQuestion, identifier: "room.doorQuestion", selection: $values.doorState, options: RoomMetadataForm.openingChoices, title: RoomMetadataForm.title(for:))
                .modifier(RoomAnswerQuestions(projectID: projectID, roomID: roomID, doorState: values.doorState, windowState: nil) { target, value in
                    values.apply(roomWideValue: value, for: target)
                })
            statePicker(RoomMetadataForm.windowQuestion, identifier: "room.windowQuestion", selection: $values.windowState, options: RoomMetadataForm.openingChoices, title: RoomMetadataForm.title(for:))
                .modifier(RoomAnswerQuestions(projectID: projectID, roomID: roomID, doorState: nil, windowState: values.windowState) { target, value in
                    values.apply(roomWideValue: value, for: target)
                })
            statePicker(RoomMetadataForm.hvacQuestion, identifier: "room.hvacQuestion", selection: $values.hvacOperatingState, options: RoomMetadataForm.hvacChoices, title: RoomMetadataForm.title(for:))
        } header: {
            // Design batch B (E14): no footer; "Not sure" covers what the iPad cannot tell.
            Text(RoomScreenText.conditionsHeader)
        }

        Section {
            // Polish pass 2026-11-16: on an iPhone the label was cut off at the bottom of its row (LabeledContent
            // kept the row one line high). A plain row with a narrow number field gives the label the room it needs,
            // and a long Dynamic Type label wraps and the row grows.
            HStack(spacing: 12) {
                // The owner, 2026-11-18: "average occupants or something more tangible ... there's usually like 10
                // people in the room". The saved field stays approximateOccupancy.
                Text(RoomScreenText.occupancyLabel)
                    .frame(maxWidth: .infinity, alignment: .leading)
                TextField(RoomScreenText.occupancyLabel, text: $values.occupancyText, prompt: Text(RoomScreenText.occupancyPlaceholder))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
            }
            // Build 82 (the owner): the Activity field is out for now, since it confused more than it helped. A
            // room that has one keeps it: it stays in the record and the export.
        } header: {
            Text(RoomScreenText.occupancyHeader)
        } footer: {
            if issues.contains(.occupancyNotAWholeNumber) {
                Text(RoomMetadataForm.message(for: .occupancyNotAWholeNumber)).foregroundStyle(.red)
            }
        }

        Section(RoomScreenText.notesHeader) {
            TextField(RoomScreenText.notesHeader, text: $values.notes, axis: .vertical)
                .lineLimit(3...8)
        }
    }

    /// The full question above its plain choices, so it is clear what is being asked.
    private func statePicker<Option: Hashable>(_ question: String, identifier: String, selection: Binding<Option>, options: [Option], title: @escaping (Option) -> String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(question)
                .accessibilityIdentifier(identifier)
            Picker(question, selection: selection) {
                ForEach(options, id: \.self) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier(identifier + ".choices")
        }
        .padding(.vertical, 4)
    }
}
