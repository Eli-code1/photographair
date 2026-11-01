import IndoorAirMapperCore
import SwiftUI

/// Settings, "What the app learned from your answers" (Task 33): the answers by kind, what each
/// kind of place, size, and grille pattern does to the offers (in words, never in points), the
/// vents added by hand that the app had seen but not offered, and "Forget What Was Learned".
struct HVACAnswersView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var summary: HVACAnswerSummary?
    @State private var loadFailed = false
    @State private var isAskingToForget = false

    var body: some View {
        Form {
            // Everything here only says something, on the screen's background. Forget is the one row.
            Section {
                Group {
                    Text(HVACAnswerText.settingsIntro)
                    if let takenOver = summary?.takenOverCount, takenOver > 0 {
                        Text(HVACAnswerText.takenOver(takenOver))
                            .accessibilityIdentifier("hvacAnswers.takenOver")
                    }
                    if let countsFrom = summary?.countsFrom {
                        Text(HVACAnswerText.forgottenSince(countsFrom)).foregroundStyle(.secondary)
                    }
                    if loadFailed {
                        // For information: the project is saved and nothing is to be done (task 39).
                        Text(HVACAnswerText.recordFailed).foregroundStyle(.secondary)
                    }
                }
                .plainLine()
            }
            Section(HVACAnswerText.answersSection) {
                ForEach(summary?.counts ?? [], id: \.title) { count in
                    LabeledContent(count.title, value: "\(count.count)")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(count.title)
                        .accessibilityValue("\(count.count)")
                        .accessibilityIdentifier("hvacAnswers.count.\(count.title)")
                        .plainLine()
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
            Section(HVACAnswerText.missedSection) {
                Group {
                    if let missed = summary?.missed, !missed.isEmpty {
                        ForEach(missed, id: \.title) { count in
                            LabeledContent(count.title, value: "\(count.count)")
                        }
                    } else {
                        Text(HVACAnswerText.noMissed).foregroundStyle(.secondary)
                    }
                    if let neverSeen = summary?.neverSeenCount, neverSeen > 0 {
                        LabeledContent(HVACAnswerText.hiddenReason(.neverSeen), value: "\(neverSeen)")
                    }
                }
                .plainLine()
            }
            Section {
                Button(HVACAnswerText.forgetButton, role: .destructive) { isAskingToForget = true }
                    .disabled((summary?.counts.map(\.count).reduce(0, +) ?? 0) == 0)
                    .accessibilityIdentifier("hvacAnswers.forgetButton")
            }
        }
        .navigationTitle(HVACAnswerText.settingsTitle)
        .navigationBarTitleDisplayMode(.inline)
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
            summary = HVACAnswerSummary(log: try await logStore.loadHVACAnswerLog())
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
        } catch {
            AppLog.hvac.error("The answers could not be set to count from now: \(String(describing: error), privacy: .public)")
            loadFailed = true
        }
        await load()
    }
}
