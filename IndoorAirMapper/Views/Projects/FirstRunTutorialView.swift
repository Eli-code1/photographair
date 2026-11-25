import IndoorAirMapperCore
import SwiftUI

/// Practice uses its own sample state. The room, vent choices and photo marks are reset every time it opens.
struct FirstRunTutorialView: View {
    static let title = FirstRunTutorialText.title
    static let completedKey = "firstRunTutorial.completed"
    let onDone: () -> Void
    @State private var lesson = Lesson.scan
    @State private var covered: Set<Surface> = []
    @State private var ventAnswer: VentAnswer?
    @State private var keptPictures: Set<SamplePicture> = []

    private enum Lesson: Int, CaseIterable {
        case scan, vent, pictures

        var title: String {
            switch self {
            case .scan: FirstRunTutorialText.scanTitle
            case .vent: FirstRunTutorialText.ventTitle
            case .pictures: FirstRunTutorialText.picturesTitle
            }
        }

        var nextButtonTitle: String {
            switch self {
            case .scan: FirstRunTutorialText.finishRoomButton
            case .vent: FirstRunTutorialText.continueButton
            case .pictures: FirstRunTutorialText.doneButton
            }
        }

        var prompt: String {
            switch self {
            case .scan: FirstRunTutorialText.scanPrompt
            case .vent: FirstRunTutorialText.ventPrompt
            case .pictures: FirstRunTutorialText.picturesPrompt
            }
        }
    }

    private enum Surface: CaseIterable, Identifiable {
        case walls, floor, ceiling
        var id: Self { self }
        /// Audit CO2UI-17: the words come from the package; the UI tests' identifiers end in them as before.
        var title: String {
            switch self {
            case .walls: FirstRunTutorialText.walls
            case .floor: FirstRunTutorialText.floor
            case .ceiling: FirstRunTutorialText.ceiling
            }
        }
        var icon: String {
            switch self {
            case .walls: "square.split.2x1"
            case .floor: "square.grid.3x3"
            case .ceiling: "lightbulb"
            }
        }
    }

    private enum VentAnswer: CaseIterable, Identifiable {
        case supply, returnAir, unknown, rejected
        var id: Self { self }
        var title: String {
            switch self {
            case .supply: FirstRunTutorialText.airComesOut
            case .returnAir: FirstRunTutorialText.airGoesIn
            case .unknown: FirstRunTutorialText.notSure
            case .rejected: FirstRunTutorialText.notAVent
            }
        }
        var icon: String {
            switch self {
            case .supply: "arrow.up.forward"
            case .returnAir: "arrow.down.backward"
            case .unknown: "questionmark.circle"
            case .rejected: "xmark.circle"
            }
        }

        var feedback: String {
            switch self {
            case .supply: FirstRunTutorialText.supplyFeedback
            case .returnAir: FirstRunTutorialText.returnFeedback
            case .unknown: FirstRunTutorialText.unknownFeedback
            case .rejected: FirstRunTutorialText.rejectedFeedback
            }
        }
    }

    private enum SamplePicture: CaseIterable, Identifiable {
        case empty, badge
        var id: Self { self }
        var title: String { self == .empty ? FirstRunTutorialText.emptyWall : FirstRunTutorialText.nameBadge }
        var icon: String { self == .empty ? "square.split.2x1" : "person.crop.rectangle" }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ProgressView(value: Double(lesson.rawValue + 1), total: Double(Lesson.allCases.count))
                        .accessibilityLabel(FirstRunTutorialText.progressLabel)
                        .accessibilityValue(FirstRunTutorialText.progressValue(step: lesson.rawValue + 1, of: Lesson.allCases.count))
                    Text(lesson.title)
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("tutorial.lesson")
                    Text(lesson.prompt)
                        .font(.body)
                        .foregroundStyle(.secondary)
                    practice
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(Self.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(FirstRunTutorialText.skipButton, action: onDone)
                        .accessibilityIdentifier("tutorial.skip")
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 16) {
                    if lesson != .scan {
                        Button(FirstRunTutorialText.backButton) {
                            if let previous = Lesson(rawValue: lesson.rawValue - 1) { lesson = previous }
                        }
                        .buttonStyle(.bordered)
                    }
                    Button(lesson.nextButtonTitle, action: moveForward)
                        .buttonStyle(.borderedProminent)
                        .disabled(!lessonReady)
                        .accessibilityIdentifier("tutorial.continue")
                }
                .controlSize(.large)
                .padding()
                .frame(maxWidth: .infinity)
                .background(.bar)
            }
        }
        .interactiveDismissDisabled()
    }

    @ViewBuilder private var practice: some View {
        switch lesson {
        case .scan:
            VStack(spacing: 8) {
                ForEach(Surface.allCases) { surface in
                    row(surface.title, icon: surface.icon, selected: covered.contains(surface)) {
                        if covered.contains(surface) { covered.remove(surface) } else { covered.insert(surface) }
                    }
                    .accessibilityIdentifier("tutorial.surface.\(surface.title)")
                }
            }
            if lessonReady { feedback(FirstRunTutorialText.scanComplete) }
        case .vent:
            VStack(spacing: 8) {
                ForEach(VentAnswer.allCases) { answer in
                    row(answer.title, icon: answer.icon,
                        selected: ventAnswer == answer) { ventAnswer = answer }
                        .accessibilityIdentifier("tutorial.vent.\(answer.title)")
                }
            }
            if let ventAnswer { feedback(ventAnswer.feedback) }
        case .pictures:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { pictureCards }
                VStack(spacing: 12) { pictureCards }
            }
            if keptPictures.contains(.badge) {
                feedback(FirstRunTutorialText.picturesComplete)
            }
        }
    }

    @ViewBuilder private var pictureCards: some View {
        ForEach(SamplePicture.allCases) { picture in
            let stays = keptPictures.contains(picture)
            Button {
                if stays { keptPictures.remove(picture) } else { keptPictures.insert(picture) }
            } label: {
                VStack(spacing: 8) {
                    Image(systemName: picture.icon)
                        .font(.largeTitle)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    Text(picture.title).font(.headline)
                    Text(stays ? PictureReviewText.staysBadge : PictureReviewText.uploadLabel)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 150, maxWidth: .infinity, minHeight: 120)
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(stays ? Color.accentColor : .clear, lineWidth: 2))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(stays ? .isSelected : [])
            .accessibilityIdentifier("tutorial.picture.\(picture.title)")
        }
    }

    private func row(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .frame(width: 28)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text(title).font(.headline)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .frame(minHeight: 52)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func feedback(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .accessibilityIdentifier("tutorial.feedback")
    }

    private var lessonReady: Bool {
        switch lesson {
        case .scan: covered.count == Surface.allCases.count
        case .vent: ventAnswer != nil
        case .pictures: keptPictures.contains(.badge)
        }
    }

    private func moveForward() {
        if let next = Lesson(rawValue: lesson.rawValue + 1) {
            lesson = next
        } else {
            onDone()
        }
    }
}
