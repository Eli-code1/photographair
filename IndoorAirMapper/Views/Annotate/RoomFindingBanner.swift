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
            .padding(14)
            .frame(maxWidth: 560)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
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
