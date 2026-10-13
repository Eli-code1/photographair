import SwiftUI
import IndoorAirMapperCore

/// The HVAC fields shown right after a vent is placed: its type, the way the air blows for
/// supplies (spec §41), and notes. Used by the live AR form and by placing on the room model in
/// the 3D review, so both ask the same questions.
struct HVACPlacementFieldsSection: View {
    let type: HVACType
    /// Task 66: when given, the type is asked as the one picture question instead of shown.
    var airChoice: Binding<VentAirChoice>?
    var likely: VentAirAnswer?
    @Binding var direction: VentDirectionForm
    /// Walls of the room model for the side dial; empty where no room model is at hand.
    var landmarks: [VentDialLandmark] = []
    @Binding var notes: String
    let identifierPrefix: String
    /// Shown under the fields, for example when the surface direction could not be measured.
    var footerNote: String?

    var body: some View {
        Section {
            if let airChoice {
                VentAirQuestion(choice: airChoice, likely: likely, identifierPrefix: identifierPrefix)
            } else {
                LabeledContent("Type", value: ReviewInspectorFormatter.title(for: type))
            }
            if HVACCandidateText.asksDischargePattern(for: type) {
                VentDirectionControl(form: $direction, landmarks: landmarks, identifierPrefix: identifierPrefix)
            }
            TextField("Notes", text: $notes, axis: .vertical)
                .lineLimit(2...6)
                .accessibilityIdentifier("\(identifierPrefix).notes")
        } header: {
            Text(AppWords.ventSection)
        } footer: {
            if let footerNote {
                Text(footerNote)
            }
        }
    }
}

/// The label of a reference point, shared by the live AR form and the 3D review.
struct ReferencePointFieldsSection: View {
    @Binding var label: String
    let identifierPrefix: String

    var body: some View {
        Section {
            TextField("Label", text: $label, prompt: Text("Door, left corner"))
                .accessibilityIdentifier("\(identifierPrefix).label")
        } footer: {
            Text("A fixed landmark that helps line the saved room up with the real room later.")
        }
    }
}

/// One button per sampler type, for "Air Sampler" and "Suggest a Spot" in the 3D review. The
/// type passed on is the stored one: nil for "Other", whose name is typed in the form.
@MainActor
func samplerTypeButtons(identifierPrefix: String, choose: @escaping (String?) -> Void) -> some View {
    ForEach(SamplerTypeChoice.allCases, id: \.self) { choice in
        Button(choice.rawValue) { choose(choice == .other ? nil : choice.rawValue) }
            .accessibilityIdentifier("\(identifierPrefix).\(choice.rawValue)")
    }
}

/// One button per HVAC type, for the "Add a Vent" choice of the 3D review, whose placing form
/// shows the type as a line and has no More.
@MainActor
func hvacTypeButtons(choose: @escaping (HVACType) -> Void) -> some View {
    ForEach(HVACType.allCases, id: \.self) { type in
        Button(type == .unknown ? AppWords.notSure : ReviewInspectorFormatter.title(for: type)) { choose(type) }
    }
}

/// The "Add a Vent" choice of the camera screen. Design A (review D, rank 2): the same three
/// answers as the question (Air comes out, Air goes in, Not sure); the form that follows has the
/// tiles again and the finer type under More.
@MainActor
func ventAnswerButtons(choose: @escaping (HVACType) -> Void) -> some View {
    ForEach(VentAirAnswer.asked, id: \.self) { answer in
        Button(VentAirQuestionText.title(answer)) { choose(VentAirAnswerRule.typeBeforeAiming(answer)) }
            .accessibilityIdentifier("addVent.\(answer.rawValue)")
    }
}
