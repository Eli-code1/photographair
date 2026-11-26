import SwiftUI
import IndoorAirMapperCore

/// Task 88 (the owner, build 96: "before you click review pictures the tool should be READY!"): the small quiet line
/// beside a place that opens Review Pictures while its pictures are checked, or when some couldn't be. Nothing when
/// every picture has its answer. On the screen's background, never a row of its own, and no button: the checks run by
/// themselves.
struct PictureCheckReadinessLine: View {
    let state: PictureCheckReadiness.State?
    /// "room", "project", "sharePictures": the line is `<prefix>.picturesChecking` or `<prefix>.picturesNotChecked`.
    let prefix: String

    var body: some View {
        if let state, let line = state.line, let kind = state.kind {
            switch state {
            case .checking:
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text(line)
                }
                .font(Self.font(kind))
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("\(prefix).picturesChecking")
            case .couldNotCheck, .ready:
                Text(line)
                    .font(Self.font(kind))
                    .foregroundStyle(kind == .shouldKnow ? Color.primary : Color.secondary)
                    .accessibilityIdentifier("\(prefix).picturesNotChecked")
            }
        }
    }

    private static func font(_ kind: MessageKind) -> Font {
        switch kind.look {
        case .warning: return .subheadline.weight(.semibold)
        case .calmLine: return .subheadline
        case .plainDetail: return .subheadline
        }
    }
}

/// Task 88: keeps `state` up to date for the room at `directory`: when the place shows, after each picture the look ahead
/// checks, and when `refresh` changes (new pictures, a Done). The first count of a showing asks for a pass when a picture
/// still has no answer, so the checks never wait for a later moment while a person waits.
struct PictureCheckReadinessWatch: ViewModifier {
    let directory: URL?
    var refresh: Int = 0
    @Binding var state: PictureCheckReadiness.State?
    @Environment(AppEnvironment.self) private var environment
    @State private var askedFor: URL?

    private struct Key: Equatable {
        let directory: URL?
        let revision: Int
        let refresh: Int
    }

    func body(content: Content) -> some View {
        content
            .task(id: Key(directory: directory, revision: environment.picturePrecheck.revision, refresh: refresh)) {
                guard let directory else {
                    state = nil
                    return
                }
                #if DEBUG
                // UI tests only (`-seedPictureReviewOpensAtOnce`): the place opens before the checks finish, so the test
                // can see what Review Pictures does with a picture it hasn't finished checking.
                if ProcessInfo.processInfo.arguments.contains(PictureReviewSeeder.opensAtOnceArgument) {
                    state = .ready
                    return
                }
                #endif
                let asks = askedFor != directory
                askedFor = directory
                let found = await environment.picturePrecheck.readiness(ofRoomAt: directory, someoneWaits: asks)
                guard !Task.isCancelled else { return }
                state = found
            }
            .onDisappear { askedFor = nil }
    }
}

extension View {
    /// Task 88: see `PictureCheckReadinessWatch`.
    func watchesPictureChecks(ofRoomAt directory: URL?, refresh: Int = 0, state: Binding<PictureCheckReadiness.State?>) -> some View {
        modifier(PictureCheckReadinessWatch(directory: directory, refresh: refresh, state: state))
    }
}

extension View {
    /// Task 88, UI tests of `-seedPictureReview` only: a place that opens Review Pictures says "ready" or "checking" (a
    /// greyed button reads as enabled to the test runner of Xcode 27.1). Nothing everywhere else. Task 102: "checking"
    /// while the pictures are being checked (the button opens then too), "ready" otherwise.
    @ViewBuilder
    func pictureCheckTestValue(_ state: PictureCheckReadiness.State?) -> some View {
        #if DEBUG
        if PictureReviewSeeder.isRequested {
            accessibilityValue(Self.testValue(state))
        } else {
            self
        }
        #else
        self
        #endif
    }

    #if DEBUG
    private static func testValue(_ state: PictureCheckReadiness.State?) -> String {
        switch state {
        case .ready?, .couldNotCheck?: return "ready"
        case .checking?, nil: return "checking"
        }
    }
    #endif
}
