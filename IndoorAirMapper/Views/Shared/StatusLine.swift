import SwiftUI

/// A status or an answer on the screen's background, never in a white row (the owner's rule, `plainLine`).
/// Modeled on Settings' sync line: its mark, what it is, the detail under it. Goes in a row of its own
/// with `.plainLine()`. A button that belongs to it goes on its own row beneath.
/// Task b80 (design pass, item 5): one look for "the app tells you something" everywhere, the CO2 lines and
/// the Sync line alike: a body headline, a grey `.subheadline` detail, a mark at the text's own size.
struct StatusLine: View {
    enum Mark {
        case none, info, working
        /// Any SF Symbol in a color that means something (green for done, orange for refused).
        case symbol(String, Color)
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
                .imageScale(.medium)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                headlineText
                if let detail {
                    Text(detail)
                        .detailLine()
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
        case .working:
            // A spinner has no text baseline, so in the first-baseline row it sat high (the owner, build 82:
            // "vertically misaligned"). An invisible line of the headline's font gives it one, and the
            // spinner sits centered on that line.
            ZStack {
                Text(verbatim: "A").font(.body).hidden()
                ProgressView()
            }
        case .symbol(let name, let color): Image(systemName: name).foregroundStyle(color)
        }
    }
}
