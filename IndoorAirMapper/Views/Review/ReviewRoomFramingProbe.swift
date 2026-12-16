import SwiftUI
import IndoorAirMapperCore

#if DEBUG
/// UI tests only: an invisible element over the room as the camera sees it. Its frame is the box
/// around the room's projected corners, and its value says how much of the view the room fills,
/// so a test can check the room is in view and then read the screenshot's pixels inside it to
/// check the room is really drawn there.
struct ReviewRoomFramingProbe: View {
    let model: RoomReviewModel

    var body: some View {
        GeometryReader { geometry in
            if model.isLoaded, let box = projectedBox(size: geometry.size) {
                Color.clear
                    .frame(width: box.width, height: box.height)
                    .position(x: box.midX, y: box.midY)
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityLabel("Room in view")
                    .accessibilityValue(String(format: "fill=%.3f", locale: Locale(identifier: "en_US_POSIX"), fill(box, size: geometry.size)))
                    .accessibilityIdentifier("review.debug.roomBox")
            }
        }
        .allowsHitTesting(false)
    }

    /// The share of the limiting side of the view that the room takes, as the framing sets it.
    private func fill(_ box: CGRect, size: CGSize) -> Double {
        Double(max(box.width / size.width, box.height / size.height))
    }

    private func projectedBox(size: CGSize) -> CGRect? {
        let points = ReviewSceneBounds.framingPoints(geometry: model.geometry, annotations: model.annotations)
        let projected = points.compactMap(model.project)
        guard !points.isEmpty, projected.count == points.count, size.width > 0, size.height > 0 else { return nil }
        let xs = projected.map { CGFloat($0.x + 1) / 2 * size.width }
        let ys = projected.map { CGFloat(1 - $0.y) / 2 * size.height }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// UI tests only: an invisible element at the middle of each suggestion's floor arrow, so a test
/// can read the arrow's pixels from the screenshot.
struct ReviewSuggestionArrowProbes: View {
    let model: RoomReviewModel

    var body: some View {
        GeometryReader { geometry in
            if let state = model.suggestionState, let suggestions = state.result?.suggestions {
                ZStack {
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                        if suggestion.id != state.acceptedID,
                           let middle = ReviewSuggestionGhosts.arrowMiddle(for: suggestion, isBest: index == 0, selected: suggestion.id == state.selectedID, samplerType: state.samplerType, geometry: model.geometry),
                           let point = model.project(middle) {
                            Color.clear
                                .frame(width: 2, height: 2)
                                .position(x: CGFloat(point.x + 1) / 2 * geometry.size.width, y: CGFloat(1 - point.y) / 2 * geometry.size.height)
                                .accessibilityElement()
                                .accessibilityLabel("Arrow \(index)")
                                .accessibilityIdentifier("review.debug.arrow.\(index)")
                        }
                    }
                    // The line review of 2026-12-16: the ring of the first spot whose ghost is drawn (the accepted one is
                    // the placement ghost, so its own ring isn't), so a test can see the ring is drawn from above.
                    if let index = suggestions.firstIndex(where: { $0.id != state.acceptedID }) {
                        let points = ReviewSuggestionGhosts.ringPoints(for: suggestions[index], isBest: index == 0, samplerType: state.samplerType, geometry: model.geometry)
                        ForEach(Array(points.enumerated()), id: \.offset) { side, world in
                            if let point = model.project(world) {
                                Color.clear
                                    .frame(width: 2, height: 2)
                                    .position(x: CGFloat(point.x + 1) / 2 * geometry.size.width, y: CGFloat(1 - point.y) / 2 * geometry.size.height)
                                    .accessibilityElement()
                                    .accessibilityLabel("Ring \(side)")
                                    .accessibilityIdentifier("review.debug.ring.\(side)")
                            }
                        }
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .allowsHitTesting(false)
    }
}
#endif
