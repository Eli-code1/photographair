import SwiftUI
import IndoorAirMapperCore

struct RootView: View {
    let seedsDemoProject: Bool

    @Environment(AppEnvironment.self) private var environment
    @Environment(AppRouter.self) private var router
    @State private var isReady = false
    @State private var offersTutorial = Self.shouldOfferTutorial

    var body: some View {
        @Bindable var router = router
        Group {
            // Until the person answers the current policy the app asks that, and nothing else.
            if environment.syncEngine.needsConsentAnswer {
                ConsentView()
            } else if offersTutorial {
                FirstRunTutorialView {
                    UserDefaults.standard.set(true, forKey: FirstRunTutorialView.completedKey)
                    offersTutorial = false
                }
            } else {
                NavigationStack(path: $router.path) {
                    Group {
                        if isReady {
                            ProjectsListView()
                        } else {
                            ProgressView()
                        }
                    }
                    .navigationDestination(for: AppRoute.self, destination: destination)
                }
            }
        }
        // Task b110: the scan and placing save their pictures while the camera runs; once it stops, the iPad looks at
        // them in the background, so Check Pictures opens with the marks on.
        .onChange(of: environment.arSessionManager.activeRoomID) { _, active in
            // Task 102: a people model load that runs now holds its next step until the camera stops.
            PersonDetectorModel.cameraGate.setCameraRuns(active != nil)
            if active == nil {
                // Task 88 (bughunt-scan-ar.md, bug 3): the people model's load waits for the camera to stop.
                if PicturePrecheckRule.startsThePeopleModelLoad(cameraRuns: false) { PersonDetectorModel.shared.prepare() }
                // Task 102: a load that failed is tried again now. Review must-fix 1: the time the camera ran didn't count
                // as waiting for the model.
                PersonDetectorModel.shared.cameraStopped()
                PersonDetectorModel.shared.tryAgain(at: .cameraStopped, cameraRuns: false)
                environment.picturePrecheck.nudge(.cameraStopped)
            }
        }
        .task {
            guard !isReady else { return }
            if seedsDemoProject {
                do {
                    try await DemoSeeder.seed(into: environment.projectStore)
                } catch {
                    AppLog.app.error("Demo project could not be seeded: \(error.localizedDescription, privacy: .public)")
                }
            }
            #if DEBUG
            // Task 13: demo HVAC candidates for UI tests of the review screen.
            await HVACCandidateSeeder.seedIfRequested(arguments: ProcessInfo.processInfo.arguments, environment: environment)
            await CO2SensorSpotSeeder.seedIfRequested(arguments: ProcessInfo.processInfo.arguments, store: environment.projectStore)
            await TiltedVentSeeder.seedIfRequested(arguments: ProcessInfo.processInfo.arguments, store: environment.projectStore)
            await WallFootFloorVentSeeder.seedIfRequested(arguments: ProcessInfo.processInfo.arguments, store: environment.projectStore)
            await ProjectDaysSeeder.seedIfRequested(arguments: ProcessInfo.processInfo.arguments, store: environment.projectStore)
            #endif
            // Task 33b: answers given before the answers file existed count. Runs once, in the background.
            let store = environment.projectStore
            Task { _ = await HVACAnswerTakeOver.runIfNeeded(store: store, now: Date()) }
            isReady = true
        }
    }

    private static var shouldOfferTutorial: Bool {
        let defaults = UserDefaults.standard
        let completed = defaults.bool(forKey: FirstRunTutorialView.completedKey)
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-uiTestingFirstRunTutorial") { return !completed }
        // Task 94 (TEST-2): the screen tests on the temporary disk store skip it too, as on the in-memory store.
        if arguments.contains(LaunchArgument.uiTestingInMemoryStore)
            || arguments.contains(HVACCandidateDebugStore.temporaryStoreArgument) { return false }
        #endif
        return !completed && ReleaseNotesRule.lastSeenBuild(in: defaults) == nil
    }

    @ViewBuilder
    private func destination(_ route: AppRoute) -> some View {
        switch route {
        case .project(let projectID):
            ProjectDetailView(projectID: projectID)
        case .room(let projectID, let roomID):
            // Task 139: a screen of its own per room, so swapping the room after "Scan as New Room" starts fresh.
            RoomDetailView(projectID: projectID, roomID: roomID)
                .id(roomID)
        case .review(let projectID, let roomID):
            RoomReviewView(projectID: projectID, roomID: roomID)
        case .reviewAddingVent(let projectID, let roomID):
            RoomReviewView(projectID: projectID, roomID: roomID, startsAddingVent: true)
        case .hvacCandidates(let projectID, let roomID):
            HVACCandidateReviewView(projectID: projectID, roomID: roomID)
        case .export(let projectID):
            ExportView(projectID: projectID)
        case .settings:
            SettingsView()
        }
    }
}
