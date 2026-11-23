import IndoorAirMapperCore
import SwiftUI

/// Practice uses its own sample state. The room, vent choices and photo marks are reset every time it opens.
struct FirstRunTutorialView: View {
    static let title = "Practice with a Sample Room"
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
            case .scan: "Scan the whole room"
            case .vent: "Keep a vent when you're unsure"
            case .pictures: "Choose which pictures go"
            }
        }

        var nextButtonTitle: String {
            switch self {
            case .scan: "Finish Room"
            case .vent: "Continue"
            case .pictures: "Done"
            }
        }

        var prompt: String {
            switch self {
            case .scan: "Move slowly and point the iPad at the walls, floor and ceiling. In this practice, tap each surface to mark it covered."
            case .vent: "You found a vent and can't tell which way the air moves. Choose how to keep it in the room."
            case .pictures: "Tap the picture with a name badge to keep it on this iPad. Tap it again to change the mark."
            }
        }
    }

    private enum Surface: String, CaseIterable, Identifiable {
        case walls = "Walls", floor = "Floor", ceiling = "Ceiling"
        var id: Self { self }
        var icon: String {
            switch self {
            case .walls: "square.split.2x1"
            case .floor: "square.grid.3x3"
            case .ceiling: "lightbulb"
            }
        }
    }

    private enum VentAnswer: String, CaseIterable, Identifiable {
        case supply = "Air comes out", returnAir = "Air goes in", unknown = "Not Sure", rejected = "Not a Vent"
        var id: Self { self }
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
            case .supply: "Choose this when the vent blows air into the room."
            case .returnAir: "Choose this when the vent pulls air out of the room."
            case .unknown: "Vent kept. You can choose the airflow later in Review in 3D."
            case .rejected: "Not a Vent marks the suggestion with an X. Choose Not Sure when the vent is real."
            }
        }
    }

    private enum SamplePicture: String, CaseIterable, Identifiable {
        case empty = "Empty wall", badge = "Name badge"
        var id: Self { self }
        var icon: String { self == .empty ? "square.split.2x1" : "person.crop.rectangle" }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ProgressView(value: Double(lesson.rawValue + 1), total: Double(Lesson.allCases.count))
                        .accessibilityLabel("Practice progress")
                        .accessibilityValue("\(lesson.rawValue + 1) of \(Lesson.allCases.count)")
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
                    Button("Skip", action: onDone)
                        .accessibilityIdentifier("tutorial.skip")
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 16) {
                    if lesson != .scan {
                        Button("Back") {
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
                    row(surface.rawValue, icon: surface.icon, selected: covered.contains(surface)) {
                        if covered.contains(surface) { covered.remove(surface) } else { covered.insert(surface) }
                    }
                    .accessibilityIdentifier("tutorial.surface.\(surface.rawValue)")
                }
            }
            if lessonReady { feedback("All three surfaces covered. Tap Finish Room.") }
        case .vent:
            VStack(spacing: 8) {
                ForEach(VentAnswer.allCases) { answer in
                    row(answer.rawValue, icon: answer.icon,
                        selected: ventAnswer == answer) { ventAnswer = answer }
                        .accessibilityIdentifier("tutorial.vent.\(answer.rawValue)")
                }
            }
            if let ventAnswer { feedback(ventAnswer.feedback) }
        case .pictures:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { pictureCards }
                VStack(spacing: 12) { pictureCards }
            }
            if keptPictures.contains(.badge) {
                feedback("The badge stays on this iPad. Done saves your picture marks.")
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
                    Text(picture.rawValue).font(.headline)
                    Text(stays ? PictureReviewText.staysBadge : "Can go")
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
            .accessibilityIdentifier("tutorial.picture.\(picture.rawValue)")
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
        case .vent: ventAnswer == .unknown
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
