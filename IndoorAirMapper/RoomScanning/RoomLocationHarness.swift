import IndoorAirMapperCore
import SwiftUI

#if DEBUG
/// UI tests only (`-roomLocationScanHarness`, with `-uiTestingTemporaryDiskStore`, `-useMockRoomCapture` and
/// `-uiTestingRoomLocation <latitude>,<longitude>`): the simulator can't open a scan from the room screen (no LiDAR),
/// so this opens the real scan flow with the stand-in capture for a new room, and the room's screen once the flow
/// closes. Tests check that a finished scan saves its location and a cancelled scan leaves it out.
enum RoomLocationHarness {
    static let launchArgument = "-roomLocationScanHarness"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) }
}

struct RoomLocationHarnessGate<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        if RoomLocationHarness.isRequested {
            RoomLocationHarnessView()
        } else {
            content()
        }
    }
}

private struct RoomLocationHarnessView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var room: RoomRecord?
    /// The room the scan flow shows; the cover takes it as its item, so it never shows before the room is there.
    @State private var scanned: RoomRecord?
    @State private var scanClosed = false
    /// Audit TEST-11: whether the store holds a location for the room, read again every half second, so a test sees a
    /// save that lands after the room screen loaded.
    @State private var storedLocation = "none"

    var body: some View {
        NavigationStack {
            if scanClosed, let room {
                RoomDetailView(projectID: room.projectID, roomID: room.id)
            } else {
                ProgressView()
            }
        }
        .overlay(alignment: .topLeading) {
            Color.clear
                .frame(width: 4, height: 4)
                .accessibilityElement()
                .accessibilityLabel("stored location")
                .accessibilityValue(storedLocation)
                .accessibilityIdentifier("roomLocationHarness.storedLocation")
        }
        .task(id: room?.id) {
            guard let room else { return }
            while !Task.isCancelled {
                let saved = try? await environment.projectStore.loadRoom(projectID: room.projectID, roomID: room.id)
                storedLocation = saved?.location == nil ? "none" : "saved"
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        .fullScreenCover(item: $scanned, onDismiss: { scanClosed = true }) { room in
            ScanFlowView(projectID: room.projectID, roomID: room.id)
        }
        .task {
            guard room == nil else { return }
            let store = environment.projectStore
            guard let project = try? await store.createProject(ProjectDraft(name: "Location Check", date: Date())),
                  let made = try? await store.createRoom(projectID: project.id, name: "Room 102") else { return }
            room = made
            scanned = made
        }
    }
}
#endif
