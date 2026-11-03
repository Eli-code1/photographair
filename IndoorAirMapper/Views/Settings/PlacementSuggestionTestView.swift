#if DEBUG
import IndoorAirMapperCore
import SwiftUI

/// Settings > Diagnostics > "Placement suggestion test" (DEBUG builds only). Runs the placement advisor with the
/// on-device model on a saved room and shows everything: the facts sent, the raw answer, the sanitized result,
/// what the sanitizer removed, and the time taken. This is how the owner judges the model's answers before any
/// placement screen is built.
struct PlacementSuggestionTestView: View {
    static let title = "Placement suggestion test"

    @Environment(AppEnvironment.self) private var environment
    @State private var projects: [ProjectSummary] = []
    @State private var rooms: [RoomSummary] = []
    @State private var projectID: UUID?
    @State private var roomID: UUID?
    @State private var samplerType = PlacementTestRun.samplerTypes.first ?? "AerosolSense"
    @State private var runs: [PlacementTestRun] = []
    @State private var isRunning = false
    @State private var message: String?

    var body: some View {
        List {
            Section("Model") {
                Group {
                    LabeledContent("Apple Intelligence", value: AppleIntelligencePlacementReasoner.currentAvailability().description)
                        .accessibilityIdentifier("placementTest.availability")
                    LabeledContent("Reasoner", value: environment.placementReasoner == nil ? "None on this iPad" : "On-device model")
                    Text("Options: \(PlacementModelSettings.description)").font(.caption).foregroundStyle(.secondary)
                }
                .plainLine()
            }
            Section {
                Picker("Project", selection: $projectID) {
                    Text("Choose").tag(UUID?.none)
                    ForEach(projects, id: \.project.id) { Text($0.project.name).tag(Optional($0.project.id)) }
                }
                .accessibilityIdentifier("placementTest.projectPicker")
                Picker("Room", selection: $roomID) {
                    Text("Choose").tag(UUID?.none)
                    ForEach(rooms, id: \.room.id) { Text($0.room.name).tag(Optional($0.room.id)) }
                }
                .accessibilityIdentifier("placementTest.roomPicker")
                Picker("Sampler type", selection: $samplerType) {
                    ForEach(PlacementTestRun.samplerTypes, id: \.self) { Text($0).tag($0) }
                }
                .accessibilityIdentifier("placementTest.samplerPicker")
                Button("Run") { Task { await run(times: 1) } }
                    .disabled(isRunning || roomID == nil)
                    .accessibilityIdentifier("placementTest.runButton")
                Button("Run 3 Times") { Task { await run(times: 3) } }
                    .disabled(isRunning || roomID == nil)
                    .accessibilityIdentifier("placementTest.runThreeButton")
            } header: {
                Text("Room")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if isRunning { ProgressView() }
                    if let message {
                        Text(message).accessibilityIdentifier("placementTest.message")
                    }
                }
            }
            if let first = runs.first {
                resultSections(first)
            }
        }
        .accessibilityIdentifier("placementTest.list")
        .navigationTitle(Self.title)
        .task { await loadProjects() }
        .onChange(of: projectID) { _, _ in Task { await loadRooms() } }
        .onChange(of: roomID) { _, _ in runs = [] }
        .onChange(of: samplerType) { _, _ in runs = [] }
    }

    @ViewBuilder
    private func resultSections(_ run: PlacementTestRun) -> some View {
        let result = run.result
        // A sampler that never stands on a tripod gives the same guidance twice: it is shown once.
        let guidances = run.guidance.standAvailable == run.guidanceWithoutTripod.standAvailable
            ? [run.guidance] : [run.guidance, run.guidanceWithoutTripod]
        ForEach(guidances, id: \.standAvailable) { guidance in
            Section("Guidance \(guidance.standAvailable ? "with a tripod" : "without a tripod") (\(guidance.guidanceName) \(guidance.guidanceVersion))") {
                Group {
                    Text(guidance.summary).accessibilityIdentifier("placementTest.guidanceSummary.\(guidance.standAvailable)")
                    ForEach(guidance.notKnown, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                    ForEach(guidance.suggestions) { suggestion in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(suggestion.label)\(suggestion.note.map { ", \($0)" } ?? ""): \(suggestion.surface), intake \(PlacementTestView.meters(suggestion.intakeHeightAboveFloorMeters)) m above the floor").font(.headline)
                            Text(suggestion.sentence)
                            ForEach(Array(suggestion.whyHere.enumerated()), id: \.offset) { _, check in
                                Text("\(check.mark.rawValue): \(check.sentence)").font(.caption)
                            }
                        }
                    }
                    Text(guidance.note).font(.caption).foregroundStyle(.secondary)
                }
                .plainLine()
            }
        }
        Section("On-device model result") {
            Group {
                LabeledContent("Status", value: result.status.rawValue)
                    .accessibilityIdentifier("placementTest.status")
                Text(result.summary)
                if let reason = result.failureReason {
                    LabeledContent("Why no suggestion", value: reason)
                }
                LabeledContent("Candidates", value: "\(result.facts.candidates.count)")
                    .accessibilityIdentifier("placementTest.candidateCount")
                LabeledContent("Counts tried", value: result.candidateCountsTried.isEmpty ? "Model not asked" : result.candidateCountsTried.map(String.init).joined(separator: ", "))
                LabeledContent("Time", value: "\(run.secondsText) s")
                if runs.count > 1 {
                    let stable = Set(runs.map(\.answerSignature)).count == 1
                    LabeledContent("Same answer every run", value: stable ? "Yes" : "No")
                        .accessibilityIdentifier("placementTest.stable")
                    ForEach(Array(runs.enumerated()), id: \.offset) { index, other in
                        Text("Run \(index + 1) (\(other.secondsText) s): \(other.answerSignature)").font(.caption)
                    }
                }
            }
            .plainLine()
        }
        Section("Sanitized suggestions") {
            Group {
                if result.suggestions.isEmpty {
                    Text("None")
                }
                ForEach(result.suggestions) { suggestion in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(suggestion.rankLabel): \(suggestion.candidateID), \(suggestion.surface), \(PlacementTestView.meters(suggestion.surfaceHeightAboveFloorMeters)) m above the floor").font(.headline)
                        Text(suggestion.reason ?? suggestion.reasonNote ?? "")
                    }
                }
            }
            .plainLine()
        }
        Section("Raw model answer") {
            Text(run.rawAnswerText).font(.caption.monospaced()).textSelection(.enabled)
                .accessibilityIdentifier("placementTest.rawAnswer")
                .plainLine()
        }
        Section("Removed by the sanitizer") {
            Group {
                if result.removed.isEmpty { Text("Nothing") }
                ForEach(Array(result.removed.enumerated()), id: \.offset) { Text($0.element).font(.caption) }
            }
            .plainLine()
        }
        Section("Facts sent to the model") {
            Text(result.facts.text).font(.caption.monospaced()).textSelection(.enabled)
                .accessibilityIdentifier("placementTest.facts")
                .plainLine()
        }
    }

    private func loadProjects() async {
        do {
            projects = try await environment.projectStore.listProjects()
            if projectID == nil { projectID = projects.first?.project.id }
        } catch {
            message = "The projects could not be read. Your projects are still saved."
        }
    }

    private func loadRooms() async {
        rooms = []
        roomID = nil
        guard let projectID else { return }
        do {
            rooms = try await environment.projectStore.roomSummaries(projectID: projectID)
            roomID = rooms.first?.room.id
        } catch {
            message = "The rooms of this project could not be read. Your projects are still saved."
        }
    }

    private func run(times: Int) async {
        guard let projectID, let roomID, !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        message = nil
        runs = []
        var collected: [PlacementTestRun] = []
        for _ in 0..<times {
            do {
                let run = try await PlacementTestRun.run(
                    store: environment.projectStore, projectID: projectID, roomID: roomID,
                    samplerType: samplerType, reasoner: environment.placementReasoner
                )
                // The screen may have closed while the model was answering.
                guard !Task.isCancelled else { return }
                collected.append(run)
                runs = collected
            } catch {
                message = "This room's files could not be read. Your projects are still saved."
                return
            }
        }
    }
}

private enum PlacementTestView {
    static func meters(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
#endif
