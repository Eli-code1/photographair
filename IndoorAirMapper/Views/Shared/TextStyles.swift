import SwiftUI

extension View {
    /// Task b80 (design pass, item 1): the one look of a grey line under a title, a row's subtitle, a
    /// note or a detail. One size for the job (`.subheadline`, 15 pt), as Apple's lists have. Body lines
    /// need nothing (they are the default); headers and footers keep the system's own.
    func detailLine() -> some View {
        font(.subheadline)
            .foregroundStyle(Color.secondary)
    }
}

/// Task b80 (item 4): the label of a `Button` row in a List that opens something (a sampler, a vent, a
/// door). A Button gives its whole label the tint, and the `.primary` and `.secondary` styles then resolve
/// to the tint, so the colors themselves are used: a black title, a grey line under it, and a chevron
/// last, as Apple's lists that open something have. The tint stays on actions.
struct OpensRowLabel: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(Color.primary)
                if let detail {
                    Text(detail)
                        .detailLine()
                }
            }
            Spacer(minLength: 8)
            RowChevron()
        }
        .contentShape(Rectangle())
    }
}

/// The chevron at the end of a row that opens something, as a NavigationLink draws it.
struct RowChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(uiColor: .tertiaryLabel))
            .accessibilityHidden(true)
    }
}
