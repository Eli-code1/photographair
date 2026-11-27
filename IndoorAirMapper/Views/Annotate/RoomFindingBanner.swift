import IndoorAirMapperCore
import SwiftUI

/// Task 53: what the annotation screen shows while ARKit looks for the room in the map saved
/// with its scan. One calm line over the camera picture, a small progress sign while it looks,
/// and the plain buttons of `RoomFinding` when it takes long. No warning look: nothing is wrong,
/// the user only has to look around.
struct RoomFindingBanner: View {
    let finding: RoomFinding
    /// Of the search as this screen words it (`AnnotateModel.findingLine`).
    let line: String?
    let buttons: [RoomFindingButton]
    let onKeepLooking: () -> Void
    let onOpenReview: () -> Void
    let onScanAgain: () -> Void
    var onBackToTheReading: () -> Void = {}
    /// Task 110: the quiet question with its button, from 15 s into a come back.
    var offersCorners = false
    var onLineUpByCorners: () -> Void = {}
    /// Task 120 (audit S7): the calm suggestion in a dim room, once a visit.
    var lightLine: String?

    var body: some View {
        if let line {
            VStack(spacing: 10) {
                if finding.showsProgress {
                    ProgressView()
                        .accessibilityIdentifier("annotate.findingRoomProgress")
                }
                Text(line)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("annotate.findingRoom")
                if let lightLine {
                    AnnotateLightLine(text: lightLine)
                }
                if let prominent = finding.prominentButton, buttons.contains(prominent) {
                    // Review m10 of task 120: at 180 s one line, Keep Looking the one prominent button, and the other
                    // ways out smaller below it, Line Up by Corners among them without its question.
                    Button(prominent.title) { action(for: prominent)() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("annotate.findingRoom.\(prominent.rawValue)")
                    HStack(spacing: 10) {
                        if offersCorners { cornersButton }
                        ForEach(RoomFinding.smallButtons(of: buttons), id: \.self) { button in
                            Button(button.title) { action(for: button)() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .accessibilityIdentifier("annotate.findingRoom.\(button.rawValue)")
                        }
                    }
                } else {
                    if offersCorners {
                        Text(CornerLineUpTexts.offer)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("annotate.cornerOffer")
                        cornersButton
                    }
                    buttonRow
                }
            }
            .padding(14)
            .frame(maxWidth: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var cornersButton: some View {
        Button(CornerLineUpTexts.offerButton, action: onLineUpByCorners)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("annotate.cornerOffer.lineUp")
    }

    @ViewBuilder
    private var buttonRow: some View {
        if !buttons.isEmpty {
            HStack(spacing: 12) {
                ForEach(buttons, id: \.self) { button in
                    Button(button.title) { action(for: button)() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("annotate.findingRoom.\(button.rawValue)")
                }
            }
        }
    }

    private func action(for button: RoomFindingButton) -> () -> Void {
        switch button {
        case .keepLooking: return onKeepLooking
        case .openReview: return onOpenReview
        case .scanAgain: return onScanAgain
        case .backToTheReading: return onBackToTheReading
        }
    }
}

/// Task 110: what the camera screen shows while the room is lined up by two corners: one calm
/// line that says what to tap, and Find the Room (or, after a check that didn't confirm the room,
/// Tap Corners Again too, and when the scan has too few corners, Open Review in 3D).
struct CornerLineUpBanner: View {
    let phase: CornerLineUpPhase
    let onTapCornersAgain: () -> Void
    let onFindTheRoom: () -> Void
    var onOpenReview: () -> Void = {}
    /// Task 120 (audit S4): while placing the CO2 sensor, Back to the Reading in place of Open Review in 3D.
    var placingCO2Sensor = false
    var onBackToTheReading: () -> Void = {}
    /// Review S2 of task 120: the dim room line here too, so lining up by corners in the dark still says it.
    var lightLine: String?

    var body: some View {
        let buttons = phase.buttons(placingCO2Sensor: placingCO2Sensor)
        VStack(spacing: 10) {
            if phase == .gettingReady || phase == .liningUp {
                ProgressView()
                    .accessibilityIdentifier("annotate.corners.progress")
            }
            Text(phase.line(placingCO2Sensor: placingCO2Sensor))
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("annotate.corners")
            if let lightLine {
                AnnotateLightLine(text: lightLine)
            }
            if !buttons.isEmpty {
                HStack(spacing: 12) {
                    ForEach(buttons, id: \.self) { button in
                        Button(button.title) {
                            switch button {
                            case .tapCornersAgain: onTapCornersAgain()
                            case .findTheRoom: onFindTheRoom()
                            case .openReview: onOpenReview()
                            case .backToTheReading: onBackToTheReading()
                            }
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("annotate.corners.\(button.rawValue)")
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}

/// Task 120 (audit S7): the suggestion in a dim room, a quiet footnote under the banner's line.
struct AnnotateLightLine: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .accessibilityIdentifier("annotate.lightLine")
    }
}
