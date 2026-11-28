import SwiftUI
import UIKit
import IndoorAirMapperCore

/// Task 71: Settings, Research pictures, "Share Pictures for Research". Lists the projects with their
/// saved pictures, packs the chosen ones into one zip in the temporary folder, and presents the
/// system share sheet. The zip stays available while the recipient reads it. The
/// rule and the zip are `PicturesForResearch` in the package. Only pictures someone let go are in
/// the file, and the room screen doesn't ask someone who said no to sending to check any, so this
/// sheet offers it to them, a room at a time.
struct SharePicturesView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var projects: [PictureShareProject] = []
    @State private var chosen: Set<UUID> = []
    @State private var loaded = false
    @State private var packing = false
    @State private var failed = false
    @State private var shared: SharedZip?
    @State private var waitingRooms: [PictureWaitingRoom] = []
    @State private var reviewing: PictureWaitingRoom?

    private struct SharedZip: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private var chosenProjects: [PictureShareProject] { projects.filter { chosen.contains($0.id) } }
    /// The rooms of the chosen projects with pictures waiting, for someone who said no to sending.
    /// Someone who sends has the card on the room screen.
    private var roomsToCheck: [PictureWaitingRoom] {
        guard environment.syncEngine.consentDeclined else { return [] }
        return waitingRooms.filter { chosen.contains($0.projectID) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if loaded && projects.isEmpty {
                        // A fact, not an option: on the screen's background, outside the white rows.
                        Text(PicturesForResearch.noProjectsLine)
                            .foregroundStyle(.secondary)
                            .listRowBackground(Color.clear)
                            .accessibilityIdentifier("sharePictures.noProjectsLine")
                    }
                    ForEach(projects) { project in
                        Toggle(isOn: binding(for: project)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(project.name)
                                Text(PicturesForResearch.countsLine(pictures: project.pictureCount, answered: project.answeredPictureCount))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("sharePictures.project.\(project.id.uuidString)")
                    }
                } header: {
                    // Task b110 (the owner, 2026-11-18): so a name like "OC house" reads as a project.
                    if !projects.isEmpty {
                        Text(PicturesForResearch.projectsHeader)
                            .accessibilityIdentifier("sharePictures.projectsHeader")
                    }
                } footer: {
                    if loaded {
                        Text(PicturesForResearch.footerLine(projects: projects, chosen: chosenProjects, waiting: waitingRooms))
                            .accessibilityIdentifier("sharePictures.sizeLine")
                    }
                }
                if !roomsToCheck.isEmpty {
                    Section(PicturesForResearch.checkSectionTitle) {
                        ForEach(roomsToCheck) { room in
                            RoomToCheckRow(room: room) { reviewing = room }
                        }
                    }
                }
                Section {
                    Button {
                        share()
                    } label: {
                        Text(PicturesForResearch.shareButtonTitle).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!PicturesForResearch.canShare(chosenProjects) || packing)
                    // Polish pass 2026-11-16: the filled button stands on the sheet's background, like Scan Room on
                    // the room screen, not inside a white row.
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("sharePictures.shareButton")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if failed {
                            Text(PicturesForResearch.couldNotMakeFileLine)
                                .accessibilityIdentifier("sharePictures.failedLine")
                        }
                        Text(PicturesForResearch.noteLine)
                            .accessibilityIdentifier("sharePictures.noteLine")
                    }
                }
            }
            .accessibilityIdentifier("sharePictures.list")
            .navigationTitle(PicturesForResearch.sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("sharePictures.done")
                }
            }
            .task { await load() }
            .sheet(item: $shared) { zip in
                ActivityView(url: zip.url)
            }
            .sheet(item: $reviewing, onDismiss: { Task { await load() } }) { room in
                PictureReviewView(directory: room.directory, sendingToLab: environment.syncEngine.sendsToLab, onDone: {})
            }
        }
    }

    /// Also after a Check pictures screen closes. Hashes the pictures, so not on the main thread;
    /// what the person turned on or off stays as it was.
    private func load() async {
        var listed = await PicturesForResearch.projects(in: environment.projectStore)
        #if DEBUG
        if let seeded = PictureReviewSeeder.directory {
            listed.append(await Task.detached {
                PictureShareProject(id: Self.seededProjectID, name: "Seeded pictures", rooms: [PictureShareRoom(id: Self.seededRoomID, name: "Seeded room", directory: seeded)])
            }.value)
        }
        #endif
        let found = listed
        let waiting = await Task.detached { PicturesForResearch.waitingRooms(in: found) }.value
        projects = listed
        waitingRooms = waiting
        if loaded {
            chosen.formIntersection(listed.map(\.id))
        } else {
            let withPictures = listed.filter { $0.pictureCount + $0.answeredPictureCount > 0 }.map(\.id)
            chosen = Set(withPictures + waiting.map(\.projectID))
        }
        loaded = true
    }

    #if DEBUG
    private static let seededProjectID = UUID()
    private static let seededRoomID = UUID()
    #endif

    private func binding(for project: PictureShareProject) -> Binding<Bool> {
        Binding(
            get: { chosen.contains(project.id) },
            set: { isOn in
                if isOn { chosen.insert(project.id) } else { chosen.remove(project.id) }
            }
        )
    }

    private func share() {
        let picked = chosenProjects
        packing = true
        failed = false
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String ?? "unknown"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PicturesToShare", isDirectory: true)
        // Fix round 1 of task 138 (review M7): Share Pictures for Research writes the last export status too.
        let diagnostics = environment.diagnostics
        Task.detached {
            do {
                let result = try PicturesForResearch.makeArchive(projects: picked, appVersion: version, build: build, date: Date(), in: folder)
                await MainActor.run {
                    packing = false
                    shared = SharedZip(url: result)
                    diagnostics.recordExport(succeeded: true)
                }
            } catch PicturesForResearch.ShareError.nothingToShare {
                // A picture was marked or removed since the list was read: read it again, and the
                // line under the list says so.
                await load()
                await MainActor.run { packing = false }
            } catch {
                await MainActor.run {
                    packing = false
                    failed = true
                    diagnostics.recordExport(succeeded: false)
                }
            }
        }
    }

}

/// A room whose pictures wait, opening its Review Pictures. Task 88: while the iPad checks them, the small line stands in
/// for the count. Task 102: the row can be tapped then too; Review Pictures gives the checks 5 more seconds.
private struct RoomToCheckRow: View {
    let room: PictureWaitingRoom
    let open: () -> Void
    @State private var checks: PictureCheckReadiness.State?

    var body: some View {
        Button(action: open) {
            LabeledContent(room.name) {
                if case .checking = checks {
                    PictureCheckReadinessLine(state: checks, prefix: "sharePictures")
                } else {
                    Text(PicturesForResearch.waitingLine(count: room.count))
                }
            }
        }
        .disabled(!(checks?.opens ?? false))
        .pictureCheckTestValue(checks)
        .accessibilityIdentifier("sharePictures.check.\(room.id.uuidString)")
        .watchesPictureChecks(ofRoomAt: room.directory, refresh: room.count, state: $checks)
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
