import IndoorAirMapperCore
import SwiftUI

/// Task 66, point 3: the type as one picture question, everywhere a type is asked. Design A
/// (review D, rank 2): three big tiles with a picture each, Air comes out, Air goes in, Not sure;
/// the suggested tile (from the place and the shape) is chosen until the person chooses; the
/// finer type is folded under "More" and never required. `onAnswer`, when given, is called on
/// every tap of a tile (the marked group saves at that tap).
struct VentAirQuestion: View {
    @Binding var choice: VentAirChoice
    let likely: VentAirAnswer?
    let identifierPrefix: String
    var showsMore = true
    /// False where a stored vent is edited: its answer is never replaced by a suggestion.
    var preselects = true
    /// Design A (review D, I14): a small spinner beside the question while the suggestion is
    /// worked out; no sentence about it.
    var isWorking = false
    var onAnswer: ((VentAirAnswer) -> Void)?
    @State private var showsMoreTypes = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Task 141: at the accessibility text sizes the three tiles stand one under the other, picture beside the
    /// words, so no word is cut in a narrow column.
    private var stacksTheTiles: Bool { typeSize.isAccessibilitySize }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: stacksTheTiles ? 1 : VentAirAnswer.asked.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(VentAirQuestionText.question)
                    .font(.headline)
                    .accessibilityIdentifier("\(identifierPrefix).airQuestion")
                if isWorking {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityIdentifier("\(identifierPrefix).working")
                }
            }
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(VentAirAnswer.asked, id: \.self) { answer in
                    answerButton(answer)
                }
            }
            if showsMore {
                // A plain button with its chevron beside the word: a tap on a DisclosureGroup's
                // label inside a Form does not always open it (task 56).
                Button {
                    showsMoreTypes.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(VentAirQuestionText.more)
                        Image(systemName: "chevron.right")
                            .imageScale(.small)
                            .rotationEffect(.degrees(showsMoreTypes ? 90 : 0))
                    }
                    .font(.subheadline)
                }
                .buttonStyle(.borderless)
                .accessibilityValue(showsMoreTypes ? "open" : "closed")
                .accessibilityIdentifier("\(identifierPrefix).more")
                if showsMoreTypes {
                    Picker(VentAirQuestionText.more, selection: moreSelection) {
                        ForEach(HVACCandidateText.typeChoices, id: \.value) { choice in
                            Text(choice.title).tag(Optional(choice.value))
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityIdentifier("\(identifierPrefix).moreTypes")
                }
            }
        }
        .padding(.vertical, 4)
        .onAppear { if preselects { choice.preselect(likely) } }
        .onChange(of: likely) { _, next in if preselects { choice.preselect(next) } }
    }

    private var moreSelection: Binding<HVACType?> {
        Binding(get: { choice.moreType ?? (choice.answer == nil ? nil : choice.storedType(shape: .rectangle)) }, set: { type in
            guard let type else { return }
            choice.chooseMore(type)
        })
    }

    private func answerButton(_ answer: VentAirAnswer) -> some View {
        let isChosen = choice.answer?.shown == answer
        let isLikely = likely == answer && !isChosen
        return Button {
            choice.choose(answer)
            onAnswer?(answer)
        } label: {
            let layout = stacksTheTiles ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 8))
            layout {
                VentAirPicture(answer: answer, isChosen: isChosen)
                    .frame(height: 64)
                    // Its own width beside the words, so the arrows never run into them.
                    .fixedSize(horizontal: stacksTheTiles, vertical: false)
                Text(VentAirQuestionText.title(answer))
                    .font(.headline)
                    .multilineTextAlignment(stacksTheTiles ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: stacksTheTiles ? .infinity : nil, alignment: .leading)
                    .foregroundStyle(isChosen ? Color.white : Color.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 116)
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(isChosen ? Color.accentColor : Color(.secondarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.accentColor, lineWidth: isLikely ? 3 : 0)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(VentAirQuestionText.title(answer))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityValue(isLikely ? "outlined" : "")
        .accessibilityIdentifier("\(identifierPrefix).answer.\(answer.rawValue)")
    }
}

/// A grille with the air drawn under it, as a ceiling vent seen from the side: arrows leaving it,
/// arrows going into it, or a question mark.
struct VentAirPicture: View {
    let answer: VentAirAnswer
    var isChosen = false

    var body: some View {
        let ink: Color = isChosen ? .white : .accentColor
        VStack(spacing: 6) {
            grille(ink: isChosen ? .white : .secondary)
            switch answer {
            case .airComesOut: arrows(systemName: "arrow.down", ink: ink)
            case .airGoesIn: arrows(systemName: "arrow.up", ink: ink)
            case .cannotTell, .systemOff: Image(systemName: "questionmark").font(.title2.weight(.bold)).foregroundStyle(ink)
            }
        }
        .accessibilityHidden(true)
    }

    private func arrows(systemName: String, ink: Color) -> some View {
        HStack(spacing: 12) {
            ForEach(0..<3, id: \.self) { _ in
                Image(systemName: systemName).font(.title3.weight(.bold)).foregroundStyle(ink)
            }
        }
    }

    private func grille(ink: Color) -> some View {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                Capsule().fill(ink).frame(width: 54, height: 3)
            }
        }
        .padding(5)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(ink, lineWidth: 2))
    }
}
