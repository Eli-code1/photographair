import SwiftUI

/// Task b80 (design pass, item 3): the title of a Review in 3D side panel with its Done or Close.
/// A panel title is a heading, so black (`Color.primary`: a Section header dims the `.primary` style to
/// grey) in the headline size, smaller than the screen's own title. Goes in the first Section's header.
struct PanelHeader: View {
    let title: String
    let closeTitle: String
    var titleIdentifier: String?
    let closeIdentifier: String
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Task 141: at the largest text sizes the close button goes under the title, so the title keeps the panel's
        // width and no name is cut in two ("Sam-pler AE-10 4").
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        layout {
            titleText
            if !typeSize.isAccessibilitySize { Spacer() }
            Button(closeTitle, action: action)
                .textCase(nil)
                .accessibilityIdentifier(closeIdentifier)
        }
    }

    @ViewBuilder private var titleText: some View {
        let text = Text(title)
            .font(.headline)
            .foregroundStyle(Color.primary)
            .textCase(nil)
        if let titleIdentifier {
            text.accessibilityIdentifier(titleIdentifier)
        } else {
            text
        }
    }
}
