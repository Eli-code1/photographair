import IndoorAirMapperCore
import SwiftUI

/// Task 66, point 3: the type as one picture question, everywhere a type is asked. Four big
/// choices with a picture each; the likely one is outlined, never chosen for the person; the finer
/// type is folded under "More" and never required. `onAnswer`, when given, is called on every tap
/// of an answer (the marked group saves at that tap).
struct VentAirQuestion: View {
    @Binding var choice: VentAirChoice
    let likely: VentAirAnswer?
    let identifierPrefix: String
    var showsMore = true
    var onAnswer: ((VentAirAnswer) -> Void)?
    @State private var showsMoreTypes = false

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(VentAirQuestionText.question)
                .font(.headline)
                .accessibilityIdentifier("\(identifierPrefix).airQuestion")
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(VentAirAnswer.allCases, id: \.self) { answer in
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
    }

    private var moreSelection: Binding<HVACType?> {
        Binding(get: { choice.moreType ?? (choice.answer == nil ? nil : choice.storedType(shape: .rectangle)) }, set: { type in
            guard let type else { return }
            choice.chooseMore(type)
        })
    }

    private func answerButton(_ answer: VentAirAnswer) -> some View {
        let isChosen = choice.answer == answer
        let isLikely = likely == answer && !isChosen
        return Button {
            choice.choose(answer)
            onAnswer?(answer)
        } label: {
            VStack(spacing: 8) {
                VentAirPicture(answer: answer, isChosen: isChosen)
                    .frame(height: 64)
                Text(VentAirQuestionText.title(answer))
                    .font(.headline)
                    .multilineTextAlignment(.center)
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
/// arrows going into it, a question mark, or the power sign of a system that is off.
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
            case .cannotTell: Image(systemName: "questionmark").font(.title2.weight(.bold)).foregroundStyle(ink)
            case .systemOff: Image(systemName: "power").font(.title2.weight(.bold)).foregroundStyle(ink)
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
