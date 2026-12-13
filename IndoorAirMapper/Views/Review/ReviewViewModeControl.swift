import SwiftUI
import IndoorAirMapperCore

/// Task 151: Reset, "3D" and "Top" in one bar over the room, every part the same height and shape. Reset sat in its
/// own bordered button beside the other two and looked out of place (the owner's iPhone picture).
struct ReviewCameraBar: View {
    let model: RoomReviewModel

    var body: some View {
        HStack(spacing: 2) {
            Button {
                model.resetCamera()
            } label: {
                Label("Reset", systemImage: "arrow.counterclockwise")
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .contentShape(RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityIdentifier("review.resetButton")
            Divider()
                .frame(height: 18)
                .padding(.horizontal, 2)
            ReviewViewModeControl(model: model)
        }
        .padding(3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .fixedSize()
    }
}

/// One two-part control, "3D" and "Top", that always shows which view is active. Tapping the
/// active part does nothing; the other part switches with a short camera move.
struct ReviewViewModeControl: View {
    let model: RoomReviewModel

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ReviewViewMode.allCases, id: \.self) { mode in
                part(mode)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("review.viewMode")
    }

    private func part(_ mode: ReviewViewMode) -> some View {
        let isActive = model.viewMode == mode
        return Button {
            model.chooseViewMode(mode)
        } label: {
            Label(mode.title, systemImage: mode == .threeD ? "cube" : "square.grid.3x3")
                .font(.subheadline.weight(isActive ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background {
                    if isActive {
                        RoundedRectangle(cornerRadius: 7).fill(Color(.systemBackground)).shadow(radius: 1, y: 0.5)
                    }
                }
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                // A plain button only takes taps on what it draws. The inactive part draws no
                // background, so without this a tap between the symbol and "3D" did nothing.
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.2), value: isActive)
        .accessibilityLabel(mode.accessibilityLabel)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier(mode == .threeD ? "review.view.3d" : "review.view.top")
    }
}
