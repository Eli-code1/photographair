import SwiftUI
import UIKit

/// Moved here from ReviewSceneView (Task 18) so the HVAC candidate room view uses the same one
/// owner of every touch on a 3D view, with the same gesture rules.
struct CameraGestureHost: UIViewRepresentable {
    let accessibilityIdentifier: String
    let accessibilityLabel: String
    let cameraDescription: String
    let onOrbit: @MainActor (CGPoint) -> Void
    let onPan: @MainActor (CGPoint) -> Void
    let onPinch: @MainActor (CGFloat) -> Void
    let onTap: @MainActor (CGPoint, CGSize) -> Void

    func makeUIView(context: Context) -> CameraGestureView {
        CameraGestureView()
    }

    func updateUIView(_ view: CameraGestureView, context: Context) {
        view.accessibilityIdentifier = accessibilityIdentifier
        view.accessibilityLabel = accessibilityLabel
        view.onOrbit = onOrbit
        view.onPan = onPan
        view.onPinch = onPinch
        view.onTap = onTap
        view.accessibilityValue = cameraDescription
    }
}

/// The one owner of every touch on the 3D view. Its delegate lets the three camera recognizers run
/// together, and the handlers keep them apart: the orbit only acts with exactly one finger and
/// cancels itself the moment a second finger lands, so a staggered two-finger touch hands over to
/// pan and pinch instead of blocking them.
final class CameraGestureView: UIView, UIGestureRecognizerDelegate {
    var onOrbit: (@MainActor (CGPoint) -> Void)?
    var onPan: (@MainActor (CGPoint) -> Void)?
    var onPinch: (@MainActor (CGFloat) -> Void)?
    var onTap: (@MainActor (CGPoint, CGSize) -> Void)?

    private let orbitRecognizer = UIPanGestureRecognizer()
    private let twoFingerRecognizer = UIPanGestureRecognizer()
    private let pinchRecognizer = UIPinchGestureRecognizer()
    private let tapRecognizer = UITapGestureRecognizer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = .allowsDirectInteraction

        orbitRecognizer.minimumNumberOfTouches = 1
        orbitRecognizer.addTarget(self, action: #selector(handleOrbit(_:)))
        twoFingerRecognizer.minimumNumberOfTouches = 2
        twoFingerRecognizer.maximumNumberOfTouches = 2
        twoFingerRecognizer.addTarget(self, action: #selector(handleTwoFingerPan(_:)))
        pinchRecognizer.addTarget(self, action: #selector(handlePinch(_:)))
        tapRecognizer.addTarget(self, action: #selector(handleTap(_:)))
        for recognizer in [orbitRecognizer, twoFingerRecognizer, pinchRecognizer, tapRecognizer] as [UIGestureRecognizer] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    @objc private func handleOrbit(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        guard recognizer.numberOfTouches == 1 else {
            // Toggling isEnabled is UIKit's way to cancel a recognizer that is already running.
            recognizer.isEnabled = false
            recognizer.isEnabled = true
            return
        }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        onOrbit?(translation)
    }

    @objc private func handleTwoFingerPan(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        onPan?(translation)
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        onPinch?(recognizer.scale)
        recognizer.scale = 1
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        onTap?(recognizer.location(in: self), bounds.size)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let camera: [UIGestureRecognizer] = [orbitRecognizer, twoFingerRecognizer, pinchRecognizer]
        return camera.contains(gestureRecognizer) && camera.contains(other)
    }
}
