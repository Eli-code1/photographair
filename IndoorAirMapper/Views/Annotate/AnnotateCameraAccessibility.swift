import IndoorAirMapperCore
import SwiftUI
import UIKit

/// Task 141: the camera picture as one element for VoiceOver and Switch Control, with the actions that need no tap on a
/// point (`CameraAccessibility`): the place button's step at the middle of the screen, where the aim already points (the
/// same `place()` the button runs), the corner at the middle while the room is lined up by its corners, and each placed
/// marker by its name. It takes no touches: a finger on the camera still reaches the camera view under it.
/// Review 1 of task 141: the actions are keyed by what they do (two vents of one type are two actions, numbered by the
/// package), a VoiceOver double tap on it does nothing (m1: it used to reach the camera view's middle and could clear
/// the selection just opened), it comes after the real controls in the swipe order (m2), and the screen's status line
/// is spoken from here, so only this small view redraws when the line changes (m7).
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
            .accessibilityAction {}
            .accessibilityActions {
                ForEach(choices, id: \.action) { choice in
                    Button(choice.name) { model.performCameraAccessibilityAction(choice.action, viewportSize: size) }
                }
            }
            // Build 104: no sort priority. On iOS 27 an element sorted after the buttons also answered touch over
            // them, so this full screen element covered Done, the tools and the panel for VoiceOver's touch and for
            // the screen tests. In its own place, first in the order, every button in front of it answers for itself.
            // Task 141: the line at the top is spoken when it shows, calmly, in the screen's one pacing. The panel's
            // note answers the person's own Place Here, so it is heard again when it comes back.
            .announcesStatusLine(model.spokenStatusLine, repeatsWhenBack: model.screenStatusLine == nil && model.co2PanelNote != nil,
                                 clock: model.spokenLines)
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
    /// Every placed marker a tap could select, in the order each kind was placed; the package names them (task 141,
    /// review 1, I1 and m3: Title Case, a shared name numbered).
    var selectableMarkers: [CameraAccessibility.Marker] {
        annotations.samplers.sorted { $0.createdAt < $1.createdAt }.map { .init(id: $0.id, kind: .sampler($0.samplerID)) }
            + annotations.hvac.sorted { $0.createdAt < $1.createdAt }.map { .init(id: $0.id, kind: .vent($0.type)) }
            + annotations.measurements.sorted { $0.createdAt < $1.createdAt }.map { .init(id: $0.id, kind: .measurement(meters: $0.distanceMeters)) }
            + annotations.referencePoints.sorted { $0.createdAt < $1.createdAt }.map { .init(id: $0.id, kind: .referencePoint($0.label)) }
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

    /// A form or an alert that opens says itself, as does the saved line (`showSaved`) and the panel's note (the status
    /// announcer says it: review 1, I3, never twice). Otherwise the next step's line, so a point set by the action is
    /// heard, after the gap to the line spoken last.
    private func announceAfterCenterPlacing() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            while let gap = self?.spokenLines.gapWait(), gap > 0 { try? await Task.sleep(for: .seconds(gap)) }
            guard let self, self.sheet == nil, self.message == nil, self.savedConfirmation == nil, self.co2PanelNote == nil,
                  let line = self.aimLine ?? self.hint else { return }
            self.spokenLines.speakNow(line)
        }
    }

    /// While the corners are asked for, the "+" shows for Switch Control and VoiceOver, so the middle can be aimed.
    /// `assistiveTechRuns` is the screen's watched state (review 1, m6: it follows VoiceOver turned on mid-screen).
    func showsCornerAim(assistiveTechRuns: Bool) -> Bool {
        cornerLineUp?.phase.takesATap == true && assistiveTechRuns
    }
}
