import IndoorAirMapperCore
import SwiftUI
import UIKit

/// The first-launch ask. Shown instead of the app until the person answers the current version of
/// the policy (`ConsentRule`); nothing goes to the lab before that. The two answers are the same
/// size and the same style, so neither one is the easy way out.
struct ConsentView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showsPolicy = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(ConsentText.title)
                        .font(.largeTitle.bold())
                        .accessibilityIdentifier("consent.title")
                    Text(ConsentText.intro)
                        .font(.body)
                        .foregroundStyle(.secondary)
                    ForEach(Array(ConsentText.rows(device: ConsentText.deviceWord(model: UIDevice.current.model)).enumerated()), id: \.offset) { index, row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.title).font(.headline)
                            Text(row.text).font(.body).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("consent.row.\(index)")
                    }
                    Button(ConsentText.policyLink) { showsPolicy = true }
                        .accessibilityIdentifier("consent.policyLink")
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 32)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("consent.scroll")
            VStack(spacing: 12) {
                answer(ConsentText.agreeButton, choice: .agreed, identifier: "consent.agree")
                answer(ConsentText.declineButton, choice: .declined, identifier: "consent.decline")
            }
            .padding(.vertical, 16)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
        .sheet(isPresented: $showsPolicy) {
            NavigationStack {
                PrivacyPolicyView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(ConsentText.policyDone) { showsPolicy = false }
                                .accessibilityIdentifier("privacyPolicy.done")
                        }
                    }
            }
        }
    }

    private func answer(_ title: String, choice: ConsentChoice, identifier: String) -> some View {
        Button {
            environment.syncEngine.answerConsent(choice)
        } label: {
            Text(title)
                .font(.headline)
                .frame(maxWidth: 440)
                .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .accessibilityIdentifier(identifier)
    }
}
