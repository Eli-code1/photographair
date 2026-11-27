import SwiftUI
import UIKit
import IndoorAirMapperCore

/// Every SF Symbol the suggestion screens use, in one place so they can be checked: a name that
/// does not exist on the iPad draws nothing and leaves a button looking broken.
enum ReviewSuggestionSymbols {
    static let suggest = "wand.and.stars"
    static let placeByHand = "hand.point.up.left"
    static let notKnown = "questionmark.circle"
    static let markVent = "fan"
    static let row = "circle.dashed"
    static let selectedRow = "checkmark.circle.fill"
    static let whyHere = "info.circle"
    static let keepInMind = "exclamationmark.triangle"
    static let facing = "arrow.up.circle"

    static var all: [String] {
        [suggest, placeByHand, notKnown, markVent, row, selectedRow, whyHere, keepInMind, facing]
            + [PlacementPrincipleMark.fits, .weak, .notSuggested, .notKnown].map(\.symbolName)
    }

    #if DEBUG
    /// "All present", or the names this OS does not have. Read by the UI test.
    static var check: String {
        let missing = all.filter { UIImage(systemName: $0) == nil }
        return missing.isEmpty ? "All present" : "Missing: \(missing.joined(separator: ", "))"
    }
    #endif
}

/// "Place Here", the panel's main action: full width, at least 50 points high, pinned under the
/// list, in words without an icon (design batch C, the owner asked to change the icon). It puts the
/// sampler at the picked spot and opens its form, as Place Here does after a tap. Its text wraps
/// instead of being cut at large text sizes. While the spots are worked out it shows progress.
struct ReviewUseSpotBar: View {
    let model: RoomReviewModel
    private static let minimumHeight: CGFloat = 50

    /// Task b80 (item 17): while the bar shows, it holds the one Place Here on screen; the placing
    /// banner leaves its own out.
    static func isShown(for model: RoomReviewModel) -> Bool {
        guard let state = model.suggestionState, model.placementSession != nil else { return false }
        return state.isComputing || !(state.result?.suggestions.isEmpty ?? true)
    }

    var body: some View {
        if let state = model.suggestionState, Self.isShown(for: model) {
            VStack(spacing: 6) {
                Button {
                    Task { await model.placeAtSelectedSuggestion() }
                } label: {
                    // Task 120 (audit m9): the button stays Place Here (greyed while the spots are worked out); what
                    // the search is doing is a line under it, not the button's title.
                    Text("Place Here")
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: Self.minimumHeight)
                }
                .buttonStyle(.borderedProminent)
                .disabled(state.isComputing || !model.canUseSelectedSuggestion)
                .accessibilityIdentifier("review.suggestion.use")
                hint(state)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                #if DEBUG
                Text(ReviewSuggestionSymbols.check)
                    .font(.caption2)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .accessibilityIdentifier("review.suggestion.symbolCheck")
                #endif
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            // Opaque, not a see-through bar: the button's contrast against it is measured in the
            // UI test (at least 3 to 1, light and dark), and a blurred background could lower it.
            .background(Color(uiColor: .systemBackground))
            .overlay(alignment: .top) { Divider() }
        }
    }

    @ViewBuilder
    private func hint(_ state: ReviewSuggestionState) -> some View {
        // Review m6 of task 120: after the panel's own short delay, so a quick search doesn't flash the line.
        if state.isComputing, state.showsProgress {
            HStack(spacing: 8) {
                ProgressView()
                Text(ReviewScreenText.lookingForGoodSpots)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("review.suggestion.computing")
        } else if state.useFailed {
            // Task b80 (item 17): a "tap elsewhere" hint, so calm, with a mark, not red.
            Label(ReviewScreenText.spotHasNothingBelow, systemImage: "info.circle")
                .foregroundStyle(Color.primary)
                .accessibilityIdentifier("review.suggestion.useFailed")
        } else if state.selectedID == nil, !state.isComputing {
            Text(ReviewScreenText.pickASpotFirst)
                .foregroundStyle(.secondary)
        }
    }
}
