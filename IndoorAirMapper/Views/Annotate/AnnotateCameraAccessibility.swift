import IndoorAirMapperCore
import SwiftUI
import UIKit

/// Task 141: the camera picture as one element for VoiceOver and Switch Control, with the actions that need no tap on a
/// point (`CameraAccessibility`): the place button's step at the middle of the screen, where the aim already points (the
/// same `place()` the button runs), the corner at the middle while the room is lined up by its corners, and each placed
/// marker by its name. It takes no touches: a finger on the camera still reaches the camera view under it.
struct AnnotateCameraAccessibilityLayer: View {
    let model: AnnotateModel
    @State private var size: CGSize = .zero

    var body: some View {
        let choices = model.cameraAccessibilityChoices
        Color.clear
            .ignoresSafeArea()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(CameraAccessibilityText.cameraLabel)
            .accessibilityValue(model.aimLine ?? model.hint ?? "")
            .accessibilityIdentifier("annotate.camera")
            .accessibilityActions {
                ForEach(choices, id: \.name) { choice in
                    Button(choice.name) { model.performCameraAccessibilityAction(choice.action, viewportSize: size) }
                }
            }
    }
}

extension AnnotateModel {
    /// What the camera offers VoiceOver and Switch Control now.
    var cameraAccessibilityChoices: [CameraAccessibility.Choice] {
        let placesNow = !isFindingRoom && mode != .reviewingOutline && mode != .findingOutline
        let picksMarkers = mode == .idle && sheet == nil && framePresentation.showsMarkers && !isFindingRoom
        return CameraAccessibility.actions(
            placeTitle: placesNow ? placeButtonTitle : nil,
            canPlace: canPlace,
            cornerTakesATap: cornerLineUp?.phase.takesATap == true,
            markers: picksMarkers ? selectableMarkers : []
        )
    }

    /// Every placed marker a tap could select, by the name its panel shows.
    var selectableMarkers: [CameraAccessibility.Marker] {
        annotations.samplers.map { .init(id: $0.id, name: AnnotateSelectionPanel.title(of: .sampler($0))) }
            + annotations.hvac.map { .init(id: $0.id, name: AnnotateSelectionPanel.title(of: .hvac($0))) }
            + annotations.measurements.map { .init(id: $0.id, name: AnnotateSelectionPanel.title(of: .measurement($0))) }
            + annotations.referencePoints.map { .init(id: $0.id, name: AnnotateSelectionPanel.title(of: .referencePoint($0))) }
    }

    /// The line VoiceOver hears when it shows at the top of the screen (paced, `StatusLineAnnouncer`).
    var spokenStatusLine: String? {
        screenStatusLine ?? co2PanelNote
    }

    func performCameraAccessibilityAction(_ action: CameraAccessibility.Action, viewportSize: CGSize) {
        switch action {
        case .placeAtTheCenter:
            AppLog.record("annotate", "accessibility: place at the center mode=\(String(describing: mode))")
            place()
            announceAfterCenterPlacing()
        case .markTheCornerAtTheCenter:
            guard viewportSize.width > 0, viewportSize.height > 0 else { return }
            AppLog.record("annotate", "accessibility: corner at the center")
            tapCorner(viewPoint: CGPoint(x: viewportSize.width / 2, y: viewportSize.height / 2), viewportSize: viewportSize, orientation: interfaceOrientation)
        case .select(let id):
            select(annotationID: id)
        }
    }

    /// A form or an alert that opens says itself, as does the saved line (`showSaved`). Otherwise the next step's line,
    /// so a point set by the action is heard.
    private func announceAfterCenterPlacing() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.sheet == nil, self.message == nil, self.savedConfirmation == nil,
                  let line = self.co2PanelNote ?? self.aimLine ?? self.hint else { return }
            UIAccessibility.post(notification: .announcement, argument: line)
        }
    }

    /// While the corners are asked for, the "+" shows for Switch Control and VoiceOver, so the middle can be aimed.
    var showsCornerAimForAssistiveTouch: Bool {
        cornerLineUp?.phase.takesATap == true && (UIAccessibility.isSwitchControlRunning || UIAccessibility.isVoiceOverRunning)
    }
}
