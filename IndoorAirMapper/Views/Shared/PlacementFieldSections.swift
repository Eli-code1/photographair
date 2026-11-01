import SwiftUI
import IndoorAirMapperCore

/// The fields of a new vent, asked by the camera screen's form and by placing on the room model in
/// the 3D review, so both ask the same questions. Design D (review D, rank 8, H5 to H7): the type
/// question with its three tiles (More folded), the size as a value with "Change", which unfolds
/// the sliders, the direction as one folded row (for supplies), and the notes. Short enough that
/// the notes are on the first view of the sheet.
struct HVACPlacementFieldsSection<SizeExtras: View>: View {
    @Binding var airChoice: VentAirChoice
    var likely: VentAirAnswer?
    @Binding var size: VentFormSize
    @Binding var direction: VentDirectionForm
    /// Walls of the room model for the side dial; empty where no room model is at hand.
    var landmarks: [VentDialLandmark] = []
    @Binding var notes: String
    let identifierPrefix: String
    /// Shown under the fields, for example when the surface direction could not be measured.
    var footerNote: String?
    /// "The edges couldn't be found", in the footer while the sliders are open: it says something, it does nothing.
    var outlineNote: String?
    /// More ways to set the size, shown with the sliders (the camera screen's Measure by corners).
    @ViewBuilder var sizeExtras: () -> SizeExtras
    @State private var showsDirection = false

    private var type: HVACType { airChoice.storedType(shape: .rectangle) }

    var body: some View {
        Section {
            VentAirQuestion(choice: $airChoice, likely: likely, identifierPrefix: identifierPrefix)
            sizeRow
            if size.isOpen {
                VentSizeFields(size: $size.entered, identifierPrefix: identifierPrefix)
                sizeExtras()
            }
            if HVACCandidateText.asksDischargePattern(for: type) {
                directionRow
                if showsDirection {
                    VentDirectionControl(form: $direction, landmarks: landmarks, identifierPrefix: identifierPrefix)
                }
            }
            TextField("Notes", text: $notes, axis: .vertical)
                .lineLimit(2...6)
                .accessibilityIdentifier("\(identifierPrefix).notes")
        } header: {
            Text(AppWords.ventSection)
        } footer: {
            if let outlineNote, size.isOpen {
                Text(outlineNote)
                    .foregroundStyle(Color.primary)
                    .accessibilityIdentifier("\(identifierPrefix).outlineNotFound")
            }
            if let footerNote {
                Text(footerNote)
            }
        }
    }

    private var sizeRow: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(VentFormText.sizeTitle)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(size.value)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("\(identifierPrefix).measuredSize")
                if let note = size.note {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier(size.measured?.source == .measuredByApp ? "\(identifierPrefix).sizeMeasured" : "\(identifierPrefix).sizeSetByYou")
                }
            }
            Button(size.linkTitle) { size.toggle() }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("\(identifierPrefix).size.change")
        }
    }

    private var directionRow: some View {
        Button {
            showsDirection.toggle()
        } label: {
            HStack {
                Text(VentFormText.directionTitle).foregroundStyle(.primary)
                Spacer()
                Text(VentFormText.directionValue(direction))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("\(identifierPrefix).direction.value")
                Image(systemName: "chevron.right")
                    .imageScale(.small)
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(showsDirection ? 90 : 0))
            }
            .contentShape(Rectangle())
        }
        .accessibilityValue(showsDirection ? "open" : "closed")
        .accessibilityIdentifier("\(identifierPrefix).direction.row")
    }
}

extension HVACPlacementFieldsSection where SizeExtras == EmptyView {
    init(airChoice: Binding<VentAirChoice>, likely: VentAirAnswer?, size: Binding<VentFormSize>, direction: Binding<VentDirectionForm>,
         landmarks: [VentDialLandmark] = [], notes: Binding<String>, identifierPrefix: String, footerNote: String? = nil) {
        self.init(airChoice: airChoice, likely: likely, size: size, direction: direction, landmarks: landmarks, notes: notes,
                  identifierPrefix: identifierPrefix, footerNote: footerNote, sizeExtras: { EmptyView() })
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

/// The "Add a Vent" choice of the camera screen and of the 3D review. Design A (review D, rank 2):
/// the same three answers as the question (Air comes out, Air goes in, Not sure); the form that
/// follows has the tiles again and the finer type under More (design D for the 3D review).
@MainActor
func ventAnswerButtons(choose: @escaping (HVACType) -> Void) -> some View {
    ForEach(VentAirAnswer.asked, id: \.self) { answer in
        Button(VentAirQuestionText.title(answer)) { choose(VentAirAnswerRule.typeBeforeAiming(answer)) }
            .accessibilityIdentifier("addVent.\(answer.rawValue)")
    }
}
