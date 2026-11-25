import IndoorAirMapperCore
import SwiftUI

/// Settings, "What the app learned from your answers" (Task 33): the answers by kind, what each
/// kind of place, size, and grille pattern does to the offers (in words, never in points), the
/// vents added by hand that the app had seen but not offered, and "Forget What Was Learned".
struct HVACAnswersView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var summary: HVACAnswerSummary?
    @State private var loadFailed = false
    /// Audit REV-11: a Forget that wasn't saved stays said after the list is read again.
    @State private var forgetFailed = false
    @State private var isAskingToForget = false
    /// Audit TEST-11, UI tests only: what the answers file holds ("rejected=1 takenBack=1").
    @State private var debugFileLine = ""

    var body: some View {
        Form {
            // The sentences on the screen's background, in one block (build 79: neighbouring lines
            // don't each take a row's height). The counts are white label and value rows, as in
            // Settings' About; Forget is the one thing to tap.
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(HVACAnswerText.settingsIntro)
                    if let takenOver = summary?.takenOverCount, takenOver > 0 {
                        Text(HVACAnswerText.takenOver(takenOver))
                            .accessibilityIdentifier("hvacAnswers.takenOver")
                    }
                    if let countsFrom = summary?.countsFrom {
                        Text(HVACAnswerText.forgottenSince(countsFrom)).foregroundStyle(.secondary)
                    }
                    if loadFailed || forgetFailed {
                        // For information: the project is saved and nothing is to be done (task 39).
                        Text(HVACAnswerText.recordFailed).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .plainLine()
            }
            Section(HVACAnswerText.answersSection) {
                ForEach(summary?.counts ?? [], id: \.title) { count in
                    LabeledContent(count.title, value: "\(count.count)")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(count.title)
                        .accessibilityValue("\(count.count)")
                        .accessibilityIdentifier("hvacAnswers.count.\(count.title)")
                }
            }
            Section(HVACAnswerText.factorsSection) {
                Group {
                    if let rows = summary?.rows, !rows.isEmpty {
                        ForEach(rows, id: \.place) { row in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Things \(row.place)").font(.headline)
                                Text(row.answersText).foregroundStyle(.secondary)
                                Text(row.effect)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } else {
                        Text(HVACAnswerText.noAnswers).foregroundStyle(.secondary)
                    }
                }
                .plainLine()
            }
            // The counts in white rows; with none, the sentence on the background (a section never
            // mixes the two). With only the never-seen count, the sentence is the group's footer.
            let missed = summary?.missed ?? []
            let neverSeen = summary?.neverSeenCount ?? 0
            if missed.isEmpty && neverSeen == 0 {
                Section(HVACAnswerText.missedSection) {
                    Text(HVACAnswerText.noMissed)
                        .foregroundStyle(.secondary)
                        .plainLine()
                }
            } else {
                Section {
                    ForEach(missed, id: \.title) { count in
                        LabeledContent(count.title, value: "\(count.count)")
                    }
                    if neverSeen > 0 {
                        LabeledContent(HVACAnswerText.hiddenReason(.neverSeen), value: "\(neverSeen)")
                    }
                } header: {
                    Text(HVACAnswerText.missedSection)
                }
            }
            Section {
                Button(HVACAnswerText.forgetButton, role: .destructive) { isAskingToForget = true }
                    .disabled((summary?.counts.map(\.count).reduce(0, +) ?? 0) == 0)
                    .accessibilityIdentifier("hvacAnswers.forgetButton")
            }
        }
        .navigationTitle(HVACAnswerText.settingsTitle)
        .navigationBarTitleDisplayMode(.inline)
        #if DEBUG
        .overlay(alignment: .topLeading) {
            Color.clear
                .frame(width: 4, height: 4)
                .accessibilityElement()
                .accessibilityLabel("answers file")
                .accessibilityValue(debugFileLine)
                .accessibilityIdentifier("hvacAnswers.debug.file")
        }
        #endif
        .confirmationDialog(HVACAnswerText.forgetQuestion, isPresented: $isAskingToForget, titleVisibility: .visible) {
            Button(HVACAnswerText.forgetConfirm, role: .destructive) {
                Task { await forget() }
            }
        } message: {
            Text(HVACAnswerText.forgetMessage)
        }
        .task { await load() }
    }

    private var logStore: (any HVACAnswerLogStoring)? {
        HVACAnswerLogStorage.logStore(for: environment.projectStore)
    }

    private func load() async {
        guard let logStore else {
            summary = HVACAnswerSummary(log: HVACAnswerLog())
            return
        }
        do {
            let log = try await logStore.loadHVACAnswerLog()
            summary = HVACAnswerSummary(log: log)
            #if DEBUG
            debugFileLine = "rejected=\(log.entries.filter { $0.outcome == .rejected }.count) takenBack=\(log.takenBackCount)"
            #endif
            loadFailed = false
        } catch {
            AppLog.hvac.error("hvac-answers.json could not be read for Settings: \(String(describing: error), privacy: .public)")
            loadFailed = true
        }
    }

    /// Sets the date from which answers count. The entries stay in the file.
    private func forget() async {
        do {
            try await logStore?.setHVACAnswersCountFrom(Date())
            forgetFailed = false
        } catch {
            AppLog.hvac.error("The answers could not be set to count from now: \(String(describing: error), privacy: .public)")
            forgetFailed = true
        }
        await load()
    }
}
