import IndoorAirMapperCore
import SwiftUI

/// Task 131: the test walk's small card on the CO2 sensor's camera screen of a dev copy: the step line, Mark Corner
/// from the spot on, then the two questions, each a question with its buttons. The chosen answer is the filled button
/// and may be changed until the screen closes. Used by the camera screen and the CO2 guide harness alike.
struct TestWalkCard: View {
    let walk: TestWalk
    let canMarkCorner: Bool
    let onMarkCorner: () -> Void
    let onGreen: (TestWalkGreenAnswer) -> Void
    let onSensor: (TestWalkSensorAnswer) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let line = walk.line {
                // One row: a long line wraps beside Mark Corner. (A stacked form with the row's spacer once stretched
                // the card down the screen.)
                HStack(spacing: 12) {
                    lineText(line)
                    Spacer(minLength: 0)
                    markCornerButton
                }
            }
            if walk.asksTheQuestions {
                question(TestWalkText.greenQuestion, identifier: "annotate.testWalk.greenQuestion") {
                    ForEach(TestWalkGreenAnswer.allCases, id: \.self) { answer in
                        answerButton(answer.title, isChosen: walk.green == answer, identifier: "annotate.testWalk.green.\(answer.rawValue)") {
                            onGreen(answer)
                        }
                    }
                }
                question(TestWalkText.sensorQuestion, identifier: "annotate.testWalk.sensorQuestion") {
                    ForEach(TestWalkSensorAnswer.allCases, id: \.self) { answer in
                        answerButton(answer.title, isChosen: walk.sensor == answer, identifier: "annotate.testWalk.sensor.\(answer.rawValue)") {
                            onSensor(answer)
                        }
                    }
                }
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 560, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("annotate.testWalk")
    }

    private func lineText(_ line: String) -> some View {
        Text(line)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("annotate.testWalk.line")
    }

    @ViewBuilder
    private var markCornerButton: some View {
        if walk.showsMarkCorner {
            Button(TestWalkText.markCorner, action: onMarkCorner)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!canMarkCorner)
                .accessibilityIdentifier("annotate.testWalk.markCorner")
        }
    }

    private func question<Buttons: View>(_ text: String, identifier: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        let buttons = buttons()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(text).accessibilityIdentifier(identifier)
                Spacer(minLength: 0)
                buttons
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(text).accessibilityIdentifier(identifier)
                HStack(spacing: 8) { buttons }
            }
        }
    }

    @ViewBuilder
    private func answerButton(_ title: String, isChosen: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        if isChosen {
            Button(title, action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityAddTraits(.isSelected)
                .accessibilityIdentifier(identifier)
        } else {
            Button(title, action: action)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier(identifier)
        }
    }
}
