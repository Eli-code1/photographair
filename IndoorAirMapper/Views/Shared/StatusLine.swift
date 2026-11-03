import SwiftUI

/// A status or an answer on the screen's background, never in a white row (the owner's rule, `plainLine`).
/// Modeled on Settings' sync line: its mark, what it is, the detail under it. Goes in a row of its own
/// with `.plainLine()`. A button that belongs to it goes on its own row beneath.
struct CO2StatusLine: View {
    enum Mark {
        case none, info, working
    }

    var mark: Mark = .none
    let headline: String
    var detail: String?
    /// The answer no longer matches the form.
    var isMuted = false
    var identifier: String?
    var detailIdentifier: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            markView
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                headlineText
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(detailIdentifier ?? "")
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var headlineText: some View {
        let text = Text(headline)
            // Body, like every other line on the screen: the owner found the larger, heavier answer and its
            // wind mark odd beside them (build 79).
            .font(.body)
            .foregroundStyle(isMuted ? Color.secondary : Color.primary)
            .fixedSize(horizontal: false, vertical: true)
        if let identifier {
            text.accessibilityIdentifier(identifier)
        } else {
            text
        }
    }

    @ViewBuilder private var markView: some View {
        switch mark {
        case .none: EmptyView()
        case .info: Image(systemName: "info.circle").foregroundStyle(.secondary)
        case .working: ProgressView()
        }
    }
}
