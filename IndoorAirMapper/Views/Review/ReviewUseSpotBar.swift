import SwiftUI
import UIKit
import IndoorAirMapperCore

/// Every SF Symbol the suggestion screens use, in one place so they can be checked: a name that
/// does not exist on the iPad draws nothing and leaves a button looking broken.
enum ReviewSuggestionSymbols {
    static let suggest = "wand.and.stars"
    static let useSpot = "checkmark.circle.fill"
    static let placeByHand = "hand.point.up.left"
    static let notKnown = "questionmark.circle"
    static let markVent = "fan"
    static let row = "circle.dashed"
    static let selectedRow = "checkmark.circle.fill"
    static let whyHere = "info.circle"
    static let keepInMind = "exclamationmark.triangle"
    static let about = "book"
    static let facing = "location.north.line"

    static var all: [String] {
        [suggest, useSpot, placeByHand, notKnown, markVent, row, selectedRow, whyHere, keepInMind, about, facing]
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

/// "Use This Spot", the panel's main action: full width, at least 50 points high, pinned under the
/// list. Its text wraps instead of being cut at large text sizes. While the spots are worked out it
/// shows progress; once a spot is in use it says so and cannot be tapped again.
struct ReviewUseSpotBar: View {
    let model: RoomReviewModel
    private static let minimumHeight: CGFloat = 50

    var body: some View {
        if let state = model.suggestionState, model.placementSession != nil,
           state.isComputing || !(state.result?.suggestions.isEmpty ?? true) {
            VStack(spacing: 6) {
                Button {
                    model.useSelectedSuggestion()
                } label: {
                    HStack(spacing: 8) {
                        if state.isComputing {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: ReviewSuggestionSymbols.useSpot)
                        }
                        Text(title(state))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: Self.minimumHeight)
                }
                .buttonStyle(.borderedProminent)
                .disabled(state.isComputing || isInUse(state) || !model.canUseSelectedSuggestion)
                .accessibilityIdentifier("review.suggestion.use")
                hint(state)
                    .font(.callout)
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

    private func isInUse(_ state: ReviewSuggestionState) -> Bool {
        state.acceptedID != nil && state.acceptedID == state.selectedID
    }

    private func title(_ state: ReviewSuggestionState) -> String {
        if state.isComputing { return "Looking for good spots" }
        return isInUse(state) ? "Spot in Use" : "Use This Spot"
    }

    @ViewBuilder
    private func hint(_ state: ReviewSuggestionState) -> some View {
        if state.useFailed {
            Text("Nothing on the room model is below this spot, so it cannot be placed there. Tap a surface instead.")
                .foregroundStyle(.red)
                .accessibilityIdentifier("review.suggestion.useFailed")
        } else if isInUse(state) {
            Text("Adjust it with the arrows if needed, then press Place Here.")
                .foregroundStyle(.secondary)
        } else if state.selectedID == nil, !state.isComputing {
            Text("Pick a spot on the model or in the list first.")
                .foregroundStyle(.secondary)
        }
    }
}
