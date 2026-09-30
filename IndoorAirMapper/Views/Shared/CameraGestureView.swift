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
    /// Task 45: asked when one finger starts to move, with the point where it went down. True makes
    /// the move a drag of the ghost instead of an orbit. Nil: every one-finger move orbits.
    var shouldBeginDrag: (@MainActor (CGPoint, CGSize) -> Bool)?
    var onDrag: (@MainActor (CGPoint, CGSize) -> Void)?
    var onDragEnd: (@MainActor () -> Void)?
    /// Task 45: asked when two fingers start to turn. True makes the turn go to `onTurn` (the total
    /// turn so far, radians, clockwise on the screen positive) and holds pan and pinch until the
    /// fingers lift. Nil: turning does nothing, as before.
    var shouldBeginTurn: (@MainActor () -> Bool)?
    var onTurn: (@MainActor (CGFloat) -> Void)?
    var onTurnEnd: (@MainActor () -> Void)?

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
        view.shouldBeginDrag = shouldBeginDrag
        view.onDrag = onDrag
        view.onDragEnd = onDragEnd
        view.shouldBeginTurn = shouldBeginTurn
        view.onTurn = onTurn
        view.onTurnEnd = onTurnEnd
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
    var shouldBeginDrag: (@MainActor (CGPoint, CGSize) -> Bool)?
    var onDrag: (@MainActor (CGPoint, CGSize) -> Void)?
    var onDragEnd: (@MainActor () -> Void)?
    var shouldBeginTurn: (@MainActor () -> Bool)?
    var onTurn: (@MainActor (CGFloat) -> Void)?
    var onTurnEnd: (@MainActor () -> Void)?

    /// Where the one finger went down. The pan recognizer begins only after the finger has moved a
    /// little, so its own location is no longer the point that was touched.
    private var touchDownPoint: CGPoint?
    private var isDragging = false
    private var isTurning = false

    private let orbitRecognizer = UIPanGestureRecognizer()
    private let twoFingerRecognizer = UIPanGestureRecognizer()
    private let pinchRecognizer = UIPinchGestureRecognizer()
    private let tapRecognizer = UITapGestureRecognizer()
    private let turnRecognizer = UIRotationGestureRecognizer()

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
        turnRecognizer.addTarget(self, action: #selector(handleTurn(_:)))
        for recognizer in [orbitRecognizer, twoFingerRecognizer, pinchRecognizer, tapRecognizer, turnRecognizer] as [UIGestureRecognizer] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    @objc private func handleOrbit(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began, .changed:
            break
        case .ended, .cancelled, .failed:
            endDrag()
            return
        default:
            return
        }
        guard recognizer.numberOfTouches == 1 else {
            endDrag()
            // Toggling isEnabled is UIKit's way to cancel a recognizer that is already running.
            recognizer.isEnabled = false
            recognizer.isEnabled = true
            return
        }
        if recognizer.state == .began, let start = touchDownPoint, shouldBeginDrag?(start, bounds.size) == true {
            isDragging = true
        }
        if isDragging {
            // The ghost follows the finger's own point; the view does not orbit.
            onDrag?(recognizer.location(in: self), bounds.size)
            return
        }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        onOrbit?(translation)
    }

    private func endDrag() {
        guard isDragging else { return }
        isDragging = false
        onDragEnd?()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === orbitRecognizer, gestureRecognizer.numberOfTouches == 0 {
            touchDownPoint = touch.location(in: self)
        }
        return true
    }

    @objc private func handleTwoFingerPan(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        guard !isTurning else {
            recognizer.setTranslation(.zero, in: self)
            return
        }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        onPan?(translation)
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        guard !isTurning else {
            recognizer.scale = 1
            return
        }
        onPinch?(recognizer.scale)
        recognizer.scale = 1
    }

    @objc private func handleTurn(_ recognizer: UIRotationGestureRecognizer) {
        switch recognizer.state {
        case .began:
            isTurning = shouldBeginTurn?() == true
            if isTurning { onTurn?(recognizer.rotation) }
        case .changed:
            if isTurning { onTurn?(recognizer.rotation) }
        case .ended, .cancelled, .failed:
            if isTurning { onTurnEnd?() }
            isTurning = false
        default:
            break
        }
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        onTap?(recognizer.location(in: self), bounds.size)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let camera: [UIGestureRecognizer] = [orbitRecognizer, twoFingerRecognizer, pinchRecognizer, turnRecognizer]
        return camera.contains(gestureRecognizer) && camera.contains(other)
    }
}
