// PROVISIONAL: replaced by Task 8's app entry at merge.
// The only part to carry over is the DEBUG self test hook in `body` (see DeviceSelfTest.swift).

import IndoorAirMapperCore
import SwiftUI

@main
struct IndoorAirMapperApp: App {
    @State private var environment: AppEnvironment
    #if DEBUG
    @State private var selfTest: DeviceSelfTest?
    #endif

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        #if DEBUG
        let requestedSelfTest = DeviceSelfTest.requested(in: arguments)
        _selfTest = State(initialValue: requestedSelfTest)
        _environment = State(initialValue: requestedSelfTest?.environment ?? AppEnvironment.forLaunchArguments(arguments))
        #else
        _environment = State(initialValue: AppEnvironment.forLaunchArguments(arguments))
        #endif
    }

    var body: some Scene {
        WindowGroup {
            rootView
                .environment(environment)
        }
    }

    @ViewBuilder
    private var rootView: some View {
        #if DEBUG
        if let selfTest {
            DeviceSelfTestView(selfTest: selfTest)
        } else {
            ProvisionalScanDebugView()
        }
        #else
        ProvisionalScanDebugView()
        #endif
    }
}

/// A single debug screen that stands in for the Projects and Room screens of Task 8.
struct ProvisionalScanDebugView: View {
    private struct ScanTarget: Identifiable {
        let projectID: UUID
        let roomID: UUID
        var id: UUID { roomID }
    }

    @Environment(AppEnvironment.self) private var environment
    @State private var target: ScanTarget?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Button("Scan Test Room") {
                    Task { await createRoomAndScan() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .accessibilityIdentifier("debug.scanTestRoomButton")
                if let message {
                    Text(message)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .navigationTitle("Projects")
        }
        .fullScreenCover(item: $target) { target in
            ScanFlowView(projectID: target.projectID, roomID: target.roomID)
        }
    }

    private func createRoomAndScan() async {
        do {
            let project = try await environment.projectStore.createProject(ProjectDraft(name: "Scan Test", date: Date()))
            let room = try await environment.projectStore.createRoom(projectID: project.id, name: "Test Room")
            target = ScanTarget(projectID: project.id, roomID: room.id)
        } catch {
            message = error.localizedDescription
        }
    }
}
