import SwiftUI
import IndoorAirMapperCore

@main
struct IndoorAirMapperApp: App {
    /// Task 90: registers the background tasks of the sync at launch and keeps the background
    /// upload session's completion.
    @UIApplicationDelegateAdaptor(SyncAppDelegate.self) private var appDelegate
    @State private var environment: AppEnvironment
    @State private var router = AppRouter()
    @Environment(\.scenePhase) private var scenePhase

    /// Task 90: the environment is made here, at launch, so a launch by iOS in the background (where
    /// no window may show) finds the sync engine for its task.
    init() {
        let environment = AppEnvironment.forLaunchArguments(ProcessInfo.processInfo.arguments)
        _environment = State(initialValue: environment)
        let engine = environment.syncEngine
        let tasks = SyncBackgroundTasks.shared
        tasks.engine = engine
        engine.askSystem = { tasks.apply($0) }
        engine.askRefresh = { tasks.scheduleRefresh() }
        // Task b94: after the engine is wired, so a switch changed in the Settings app (Pause Sync) holds
        // from this launch's first send on, also when iOS launches the app in the background.
        environment.settingsAppMirror?.start()
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .environment(environment)
                .environment(router)
                .onAppear {
                    keepScreenAwake()
                    environment.syncEngine.start()
                    // Task b110: pictures from before this launch get their look ahead of Check Pictures.
                    environment.picturePrecheck.nudge(.appOpened)
                    stopCO2ReadingsPastTheirLimit(when: "launch")
                    removeExportLeftovers()
                    // Task 81: the vent model loads in the background from launch (18 s the first time on an M1
                    // iPad Pro), so it is ready, or nearly, when a scan starts; nothing waits for it.
                    if environment.featureFlags.ventDetector { VentDetectorModel.shared.prepare() }
                    // Task 84: the people check's model loads in the background too, before Check Pictures needs it.
                    PersonDetectorModel.shared.prepare()
                }
                .preferredColorScheme(Self.uiTestColorScheme)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                keepScreenAwake()
                // Task b94: before the engine looks, so a switch changed in the Settings app counts.
                environment.settingsAppMirror?.appCameToTheFront()
                environment.syncEngine.appBecameActive()
                environment.picturePrecheck.nudge(.appCameBack)
                stopCO2ReadingsPastTheirLimit(when: "the app came to the front")
            }
        }
    }

    /// Audit STORE-10: an export cut short and finished exports older than a day, cleaned at launch, not only by the
    /// next export. Off the main thread: a staging copy can be the size of the whole project.
    private func removeExportLeftovers() {
        Task.detached(priority: .background) {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
            ExportLeftovers.sweep(temporaryDirectory: FileManager.default.temporaryDirectory,
                                  outputDirectories: [caches.appendingPathComponent("Exports", isDirectory: true),
                                                      caches.appendingPathComponent("ModelExports", isDirectory: true)],
                                  now: Date())
        }
    }

    /// Build 84: a CO2 reading that reached its last safe date while the app was closed stops at that date.
    private func stopCO2ReadingsPastTheirLimit(when: String) {
        let environment = environment
        Task {
            let engine = environment.syncEngine
            await CO2LimitSweep.run(store: environment.projectStore, when: when) { engine.roomChanged() }
        }
    }

    /// The iPad stays awake for as long as the app is in front. Nobody touches the screen while
    /// walking around a room, and a screen lock interrupts the AR session, after which the
    /// position in the room has to be confirmed again. It applies to this app only: the iPad
    /// follows its own Auto-Lock setting again as soon as the app is left.
    private func keepScreenAwake() {
        UIApplication.shared.isIdleTimerDisabled = true
        AppLog.record("app", "screen stays awake while the app is in front")
    }

    @ViewBuilder
    private var rootView: some View {
        let root = firstScreen
        #if DEBUG
        // Shows the device self test instead of the app when it was asked for (see DeviceSelfTest.swift),
        // or the annotation form harness for UI tests (see AnnotateFormHarness.swift).
        // Task 58: or the outlines of the scan with their badges (see ScanOverlayHarness.swift).
        // The iPad's self-driving mode (IPadDrive.swift), when it was asked for.
        // Task b109: or a scan of a new room with a simulated location (see RoomLocationHarness.swift).
        IPadDriveGate { ScanCompleteHarnessGate { ScanOverlayHarnessGate { AnnotateFormHarnessGate { DeviceSelfTestGate { RoomLocationHarnessGate { root } } } } } }
        #else
        root
        #endif
    }

    /// Build 84: a device without LiDAR opens to one calm screen (`LiDARGate`). The simulator always opens
    /// the app; `-uiTestingNoLiDAR` (debug builds) forces the screen there for its picture and test.
    @ViewBuilder
    private var firstScreen: some View {
        if Self.showsNeedsLiDAR {
            NeedsLiDARView()
        } else {
            #if DEBUG
            RootView(seedsDemoProject: ProcessInfo.processInfo.arguments.contains(LaunchArgument.seedDemoProject))
            #else
            RootView(seedsDemoProject: false)
            #endif
        }
    }

    private static let showsNeedsLiDAR: Bool = {
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        var forced = false
        #if DEBUG
        forced = ProcessInfo.processInfo.arguments.contains(LaunchArgument.uiTestingNoLiDAR)
        #endif
        return LiDARGate.firstScreen(hasLiDAR: DeviceCapability.isLiDARSupported, isSimulator: isSimulator,
                                     forcedNoLiDAR: forced) == .needsLiDAR
    }()

    /// UI tests only: `-uiTestingDarkMode` opens the app in dark mode, for the contrast test.
    private static var uiTestColorScheme: ColorScheme? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestingDarkMode") { return .dark }
        #endif
        return nil
    }
}
