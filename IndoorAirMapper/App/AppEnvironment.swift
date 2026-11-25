import Foundation
import Observation
import IndoorAirMapperCore

enum LaunchArgument {
    #if DEBUG
    /// Starts with a fresh in-memory store so UI tests never see or change real projects.
    static let uiTestingInMemoryStore = "-uiTestingInMemoryStore"
    static let seedDemoProject = "-seedDemoProject"
    /// Task b110: Diagnostics opens with its Developer section shown, as after the 8 taps on the version line, for the
    /// UI tests of what is in it.
    static let uiTestingShowsDeveloper = "-uiTestingShowsDeveloper"
    /// Build 84: shows the "needs LiDAR" screen even in the simulator, for its picture and test.
    static let uiTestingNoLiDAR = "-uiTestingNoLiDAR"
    /// Builds the in-memory environment with `storageWarning` already set, so the ProjectsListView
    /// banner (spec §95 failure path) can be driven from a UI test without actually filling the disk.
    static let simulateStorageFailure = "-simulateStorageFailure"
    #endif
}

/// The services every screen reads from `@Environment(AppEnvironment.self)` (spec §85).
@MainActor @Observable final class AppEnvironment {
    /// Shown by the System Status screen and, when storage fails at launch, by the ProjectsListView
    /// banner. Kept in one place so the two never drift apart.
    static let diskUnavailableMessage = ProjectScreenText.storageNotOpened

    let projectStore: any ProjectStoring
    var featureFlags: FeatureFlags {
        didSet { featureFlagStorage?.save(featureFlags, developerDiagnostics: developerDiagnostics) }
    }
    let isLiDARSupported: Bool

    /// Set when the on-disk store could not be opened and the app fell back to memory only.
    /// Screens must show this to the user: work done in that state is lost when the app closes.
    let storageWarning: String?

    // MARK: - Task 15 additions
    /// Reaches Settings > Diagnostics outside DEBUG builds, for field debugging without a developer
    /// build (spec §91).
    var developerDiagnostics: Bool {
        didSet { featureFlagStorage?.save(featureFlags, developerDiagnostics: developerDiagnostics) }
    }
    /// Live app state for the Diagnostics screen. One instance per environment, so every screen that
    /// updates it and the Diagnostics screen that reads it agree on the same object.
    let diagnostics: DiagnosticsModel
    // MARK: - End Task 15 additions

    // MARK: - Task 11 additions
    /// A settable service rather than a hard-coded call, so a test or preview can swap the estimator (spec §85).
    @ObservationIgnored var airflowEstimator: any AirflowEstimating = AppEnvironment.makeAirflowEstimator(arguments: ProcessInfo.processInfo.arguments)

    /// `-forceAirflowFailure` (DEBUG builds only) swaps in an estimator that always throws, so UI
    /// tests can check that a failed estimate hides airflow and leaves the review working (spec §134).
    private static func makeAirflowEstimator(arguments: [String]) -> any AirflowEstimating {
        #if DEBUG
        if arguments.contains(FailingAirflowEstimator.launchArgument) { return FailingAirflowEstimator() }
        #endif
        return QualitativeAirflowEstimator()
    }
    // MARK: - End Task 11 additions

    /// Nil for test environments, so toggling a flag in a UI test never changes the real settings.
    @ObservationIgnored private var featureFlagStorage: FeatureFlagStorage?

    /// Task b94: the main switches on PhotographAir's page in the iPad's Settings app. Nil for test
    /// environments, like `featureFlagStorage`. Started by the app once the sync engine is wired.
    @ObservationIgnored private(set) var settingsAppMirror: SettingsAppMirrorLink?

    // MARK: - Task 14 additions
    let exportService: any ProjectExporting

    /// `<Caches>/Exports`, shared by `live()` and the in-memory UI-testing environment so a produced
    /// archive always lands in the same place regardless of which store backs the app.
    private static func exportsDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("Exports", isDirectory: true)
    }

    private static func currentAppVersion() -> String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    }
    // MARK: - End Task 14 additions

    // MARK: - Task 10 additions (properties)
    /// Owns the only ARSession in the app (spec §7).
    let arSessionManager: ARSessionManager
    let raycaster: any Raycasting
    /// For the HVAC detection pipeline only (see docs/AR-SESSION-RULES.md).
    let candidateRaycaster: any CandidateRaycasting
    let hvacPipeline: HVACDetectionPipeline
    // MARK: - End of Task 10 additions (properties)

    // MARK: - Task 22 additions
    /// Apple's on-device model for sampler placement suggestions. Nil where it can never run (iPadOS older than 26,
    /// or an iPad without Apple Intelligence); then placement shows the measured facts and no suggestion.
    @ObservationIgnored var placementReasoner: (any PlacementReasoner)? = AppleIntelligencePlacementReasoner.makeIfSupported()
    // MARK: - End Task 22 additions
    // MARK: - Task 19 additions
    /// Vent type suggestions for the candidate confirm sheet. Follows `featureFlags.ventTypeSuggestion`.
    let ventTypeSuggestions: VentTypeSuggestionService
    // MARK: - End Task 19 additions

    /// Task b110: Diagnostics' Developer section, shown after 8 taps on its version line. Never saved, so every launch
    /// starts with it hidden.
    var developerSection: DeveloperSectionUnlock = AppEnvironment.firstDeveloperSection()

    nonisolated private static func firstDeveloperSection() -> DeveloperSectionUnlock {
        var unlock = DeveloperSectionUnlock()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(LaunchArgument.uiTestingShowsDeveloper) {
            for _ in 0..<DiagnosticsText.tapsToShowDeveloper { unlock.tapVersionLine() }
        }
        #endif
        return unlock
    }

    /// Task b110: looks at new pictures in the background so Check Pictures opens with its marks on.
    @ObservationIgnored let picturePrecheck: PicturePrecheck
    /// Task b114: how many pictures of each room wait for a check, for the reminder on the project screen and the
    /// Settings status. It shares the look ahead's hashes, so a picture is hashed once a launch.
    @ObservationIgnored let picturesWaiting: PicturesWaiting

    /// Task 81: sends rooms and their pictures to the lab (docs/SYNC.md). Without a key in the build it
    /// does nothing and Settings says so.
    let syncEngine: SyncEngine

    /// Task 82: the CO2 sensors in range, over Bluetooth. The radio is first asked for when a room
    /// screen has a reason (its sheet was opened, or it has a chosen sensor). UI tests pass
    /// `-uiTestingAranetStub` and get two sensors that never touch the radio.
    let co2Sensors: any CO2SensorScanning

    init(
        projectStore: any ProjectStoring,
        featureFlags: FeatureFlags,
        isLiDARSupported: Bool,
        storageWarning: String? = nil,
        developerDiagnostics: Bool = false,
        diagnostics: DiagnosticsModel = DiagnosticsModel(),
        exportService: (any ProjectExporting)? = nil,
        ventTypeSuggestions: VentTypeSuggestionService? = nil,
        keepsSyncSettings: Bool = false
    ) {
        // Task 81: every write to the store tells the sync engine a room changed. The engine is made
        // after the store it reads, so a relay carries the call.
        let changes = SyncChangeRelay()
        // Task b85a: what the store saves while Send to the lab is off is marked to stay on the iPad;
        // the engine, which knows the answer, sets the switch.
        let offSwitch = SyncOffSwitch()
        let projectStore: any ProjectStoring = SyncWatchingStore(projectStore, offSwitch: offSwitch) { changes.fire() }
        self.projectStore = projectStore
        let syncEngine = SyncEngine.make(arguments: ProcessInfo.processInfo.arguments, store: projectStore, keepsSettings: keepsSyncSettings, offSwitch: offSwitch)
        self.syncEngine = syncEngine
        let pictureHashes = PictureHashCache()
        picturePrecheck = PicturePrecheck(store: projectStore, hashes: pictureHashes)
        picturesWaiting = PicturesWaiting(store: projectStore, hashes: pictureHashes)
        changes.set { Task { @MainActor in syncEngine.roomChanged() } }
        co2Sensors = Self.makeCO2Sensors(arguments: ProcessInfo.processInfo.arguments)
        self.featureFlags = featureFlags
        self.isLiDARSupported = isLiDARSupported
        self.storageWarning = storageWarning
        self.developerDiagnostics = developerDiagnostics
        self.diagnostics = diagnostics
        // The export service must read from the same store the screens write to. Building it here
        // by default makes it impossible to pair an environment with an exporter over another store.
        self.exportService = exportService ?? ExportService(
            store: projectStore,
            outputDirectory: Self.exportsDirectory(),
            appVersion: Self.currentAppVersion(),
            // Task b102: the lab's term map goes in every export ZIP.
            ontologyTerms: OntologyTermsResource.data
        )

        // MARK: - Task 19 additions (stored before any closure below captures self)
        self.ventTypeSuggestions = ventTypeSuggestions ?? VentTypeSuggestionService()
        // MARK: - End Task 19 additions

        // MARK: - Task 10 additions (initializer)
        // Creating the ARSession does not start the camera. It starts when a scan starts.
        let sessionManager = ARSessionManager()
        arSessionManager = sessionManager
        let raycastService = RaycastService(sessionManager: sessionManager)
        raycaster = raycastService
        candidateRaycaster = raycastService
        // MARK: - End of Task 10 additions (initializer)

        // MARK: - Task 13 additions
        // The pipeline reads the same session and store as every screen, so its candidates are in
        // the frame of the scan and its file lands next to the room's other files. It raycasts only
        // through `candidateRaycaster` (docs/AR-SESSION-RULES.md rule 7).
        hvacPipeline = HVACDetectionPipeline(sessionManager: sessionManager, raycaster: candidateRaycaster, store: projectStore)
        hvacPipeline.diagnostics = diagnostics
        // Observed: switching detection off stops a running pipeline, switching training data off drops crops.
        hvacPipeline.featureFlags = { [weak self] in self?.featureFlags ?? .defaults }
        hvacPipeline.observeFeatureFlags()
        // MARK: - End Task 13 additions

        // Task 81: nothing is sent while a camera screen shows.
        syncEngine.cameraRuns = { [weak self] in self?.arSessionManager.activeRoomID != nil }
        // Task b110: nor does the look ahead at the pictures look.
        picturePrecheck.cameraRuns = { [weak self] in self?.arSessionManager.activeRoomID != nil }
        // Task 88: once the people model is loaded (or couldn't load), the places that open Review Pictures look again.
        let precheck = picturePrecheck
        PersonDetectorModel.whenSettled = { [weak precheck] in precheck?.peopleModelSettled() }

        // MARK: - Task 19 additions
        self.ventTypeSuggestions.isEnabled = { [weak self] in self?.featureFlags.ventTypeSuggestion ?? false }
        // Task 61: while the session holds a room its camera runs, and the language model would
        // take the Neural Engine from ARKit's depth and mesh. The rules answer then.
        self.ventTypeSuggestions.cameraRunsInARoom = { [weak self] in self?.arSessionManager.activeRoomID != nil }
        // MARK: - End Task 19 additions
    }

    private static func makeCO2Sensors(arguments: [String]) -> any CO2SensorScanning {
        #if DEBUG
        if arguments.contains(AranetStubScanner.launchArgument) { return AranetStubScanner() }
        #endif
        return AranetScanner()
    }

    static func live() -> AppEnvironment {
        // Audit PRES-8: before anything below saves a switch, whether the app's stores hold any (an update) or none (a new install).
        let appHoldsChoices = SettingsAppMirror.appHoldsChoices(storedKeys: UserDefaults.standard.dictionaryRepresentation().keys)
        let storage = FeatureFlagStorage()
        // Exactly one ProjectStore may exist per root directory: a second instance would
        // clean up the first one's temporary files while it is still writing.
        let store: any ProjectStoring
        let storageWarning: String?
        do {
            store = ProjectStore(rootDirectory: try ProjectStore.defaultRootDirectory())
            storageWarning = nil
        } catch {
            AppLog.persistence.error("Project storage could not be opened. Falling back to memory only.")
            store = InMemoryProjectStore()
            storageWarning = diskUnavailableMessage
        }
        let loaded = storage.load()
        let environment = AppEnvironment(
            projectStore: store,
            featureFlags: loaded.flags,
            isLiDARSupported: DeviceCapability.isLiDARSupported,
            storageWarning: storageWarning,
            developerDiagnostics: loaded.developerDiagnostics,
            keepsSyncSettings: true
        )
        environment.featureFlagStorage = storage
        environment.settingsAppMirror = SettingsAppMirrorLink(environment: environment, appHoldsChoices: appHoldsChoices)
        return environment
    }

    static func forLaunchArguments(_ arguments: [String]) -> AppEnvironment {
        AppRecorder.startForThisLaunch(arguments: arguments)
        #if DEBUG
        if arguments.contains(LaunchArgument.simulateStorageFailure) {
            return AppEnvironment(
                projectStore: InMemoryProjectStore(),
                featureFlags: .defaults,
                isLiDARSupported: DeviceCapability.isLiDARSupported,
                storageWarning: diskUnavailableMessage
            )
        }
        // The iPad's self-driving mode: a store of its own, never the iPad's projects.
        if let store = IPadDrive.temporaryStore(for: arguments) {
            return AppEnvironment(projectStore: store, featureFlags: IPadDrive.flags, isLiDARSupported: DeviceCapability.isLiDARSupported)
        }
        // MARK: - Task 18 additions
        // A temporary on-disk store for UI tests that need files (candidate thumbnails), and for
        // opening a copied project folder in the simulator (`-importProjectFolder <path>`).
        if let store = HVACCandidateDebugStore.temporaryStore(for: arguments) {
            return AppEnvironment(projectStore: store, featureFlags: .defaults, isLiDARSupported: DeviceCapability.isLiDARSupported)
        }
        // MARK: - End Task 18 additions
        if arguments.contains(LaunchArgument.uiTestingInMemoryStore) {
            return AppEnvironment(
                projectStore: InMemoryProjectStore(),
                featureFlags: .defaults,
                isLiDARSupported: DeviceCapability.isLiDARSupported
            )
        }
        #endif
        return live()
    }
}
