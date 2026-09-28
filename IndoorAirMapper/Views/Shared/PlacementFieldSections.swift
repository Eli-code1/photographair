import SwiftUI
import IndoorAirMapperCore

/// The HVAC fields shown right after a vent is placed: its type, the discharge pattern for
/// supplies (spec §41), and notes. Used by the live AR form and by placing on the room model in
/// the 3D review, so both ask the same questions.
struct HVACPlacementFieldsSection: View {
    let type: HVACType
    @Binding var dischargePattern: DischargePattern
    @Binding var notes: String
    let identifierPrefix: String
    /// Shown under the fields, for example when the surface direction could not be measured.
    var footerNote: String?

    var body: some View {
        Section {
            LabeledContent("Type", value: ReviewInspectorFormatter.title(for: type))
            if type == .supply {
                Picker("Approximate discharge pattern", selection: $dischargePattern) {
                    ForEach(DischargePattern.allCases, id: \.self) { Text(ReviewInspectorFormatter.title(for: $0)).tag($0) }
                }
                .accessibilityIdentifier("\(identifierPrefix).dischargePattern")
            }
            TextField("Notes", text: $notes, axis: .vertical)
                .lineLimit(2...6)
                .accessibilityIdentifier("\(identifierPrefix).notes")
        } header: {
            Text("HVAC feature")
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
            TextField("Label", text: $label, prompt: Text("Door frame, left corner"))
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

/// One button per HVAC type, for the "Add HVAC Feature" choice on both placing screens.
@MainActor
func hvacTypeButtons(choose: @escaping (HVACType) -> Void) -> some View {
    ForEach(HVACType.allCases, id: \.self) { type in
        Button(type == .unknown ? "Unknown HVAC" : ReviewInspectorFormatter.title(for: type)) { choose(type) }
    }
}
