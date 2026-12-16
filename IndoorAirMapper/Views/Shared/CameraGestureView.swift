import SwiftUI
import UIKit
import IndoorAirMapperCore

/// Moved here from ReviewSceneView (Task 18) so the HVAC candidate room view uses the same one
/// owner of every touch on a 3D view, with the same gesture rules.
struct CameraGestureHost: UIViewRepresentable {
    let accessibilityIdentifier: String
    let accessibilityLabel: String
    let cameraDescription: String
    let onOrbit: @MainActor (CGPoint) -> Void
    let onPan: @MainActor (CGPoint) -> Void
    let onPinch: @MainActor (CGFloat) -> Void
    /// Task 151: when set, a pinch comes here instead of `onPinch`, with the point between the fingers, so the view
    /// can zoom toward it.
    var onPinchAt: (@MainActor (CGFloat, CGPoint, CGSize) -> Void)?
    /// Task 151: two fingers took hold (the point between them, when the first of the pan, pinch and turn begins) and
    /// let go (when the last of them ends), so the spot under them can stay under them through the whole gesture.
    var onTwoFingerBegin: (@MainActor (CGPoint, CGSize) -> Void)?
    var onTwoFingerEnd: (@MainActor () -> Void)?
    let onTap: @MainActor (CGPoint, CGSize) -> Void
    /// Task 45: asked when one finger starts to move, with the point where it went down. True makes
    /// the move a drag of the ghost instead of an orbit. Nil: every one-finger move orbits.
    var shouldBeginDrag: (@MainActor (CGPoint, CGSize) -> Bool)?
    var onDrag: (@MainActor (CGPoint, CGSize) -> Void)?
    var onDragEnd: (@MainActor () -> Void)?
    /// Task 45: asked when two fingers start to turn. True lets the turn go to `onTurn` (the total
    /// turn so far, radians, clockwise on the screen positive) once it is clearly a turn
    /// (`SamplerTwoFingerTurnRule`, task 55); pan and pinch are never held. `onTurnEnd` comes when
    /// the fingers lift after a turn, `onTurnCancel` for every other end. Nil: turning does nothing.
    var shouldBeginTurn: (@MainActor () -> Bool)?
    var onTurn: (@MainActor (CGFloat) -> Void)?
    var onTurnEnd: (@MainActor () -> Void)?
    var onTurnCancel: (@MainActor () -> Void)?
    /// Task 141: what VoiceOver and Switch Control offer in place of the gestures (`CameraAccessibility.reviewActionNames`).
    var accessibilityActionNames: [String] = []
    var onAccessibilityAction: (@MainActor (String) -> Void)?

    func makeUIView(context: Context) -> CameraGestureView {
        CameraGestureView()
    }

    func updateUIView(_ view: CameraGestureView, context: Context) {
        view.accessibilityIdentifier = accessibilityIdentifier
        view.accessibilityLabel = accessibilityLabel
        view.onOrbit = onOrbit
        view.onPan = onPan
        view.onPinch = onPinch
        view.onPinchAt = onPinchAt
        view.onTwoFingerBegin = onTwoFingerBegin
        view.onTwoFingerEnd = onTwoFingerEnd
        view.onTap = onTap
        view.shouldBeginDrag = shouldBeginDrag
        view.onDrag = onDrag
        view.onDragEnd = onDragEnd
        view.shouldBeginTurn = shouldBeginTurn
        view.onTurn = onTurn
        view.onTurnEnd = onTurnEnd
        view.onTurnCancel = onTurnCancel
        // Task 141: the camera's numbers are for UI tests only (they read the view's value); VoiceOver never hears them.
        view.accessibilityValue = AppBuild.isDebug && !UIAccessibility.isVoiceOverRunning ? cameraDescription : nil
        view.onAccessibilityAction = onAccessibilityAction
        // Review 1 of task 141, m7: built again only when the names change, not at every orbit step, so a rotor open on
        // the view keeps its place.
        if view.accessibilityActionNames != accessibilityActionNames {
            view.accessibilityActionNames = accessibilityActionNames
            view.accessibilityCustomActions = accessibilityActionNames.map { name in
                UIAccessibilityCustomAction(name: name) { [weak view] _ in
                    MainActor.assumeIsolated {
                        guard let perform = view?.onAccessibilityAction else { return false }
                        perform(name)
                        return true
                    }
                }
            }
        }
    }
}

/// The one owner of every touch on the 3D view. Its delegate lets the three camera recognizers run
/// together, and the handlers keep them apart: the orbit only acts with exactly one finger and
/// cancels itself the moment a second finger lands, so a staggered two-finger touch hands over to
/// pan and pinch instead of blocking them.
final class CameraGestureView: UIView, UIGestureRecognizerDelegate {
    /// Task 141: the accessibility actions' names and what runs them (`CameraGestureHost`).
    var accessibilityActionNames: [String] = []
    var onAccessibilityAction: (@MainActor (String) -> Void)?
    var onOrbit: (@MainActor (CGPoint) -> Void)?
    var onPan: (@MainActor (CGPoint) -> Void)?
    var onPinch: (@MainActor (CGFloat) -> Void)?
    var onPinchAt: (@MainActor (CGFloat, CGPoint, CGSize) -> Void)?
    var onTwoFingerBegin: (@MainActor (CGPoint, CGSize) -> Void)?
    var onTwoFingerEnd: (@MainActor () -> Void)?
    var onTap: (@MainActor (CGPoint, CGSize) -> Void)?
    var shouldBeginDrag: (@MainActor (CGPoint, CGSize) -> Bool)?
    var onDrag: (@MainActor (CGPoint, CGSize) -> Void)?
    var onDragEnd: (@MainActor () -> Void)?
    var shouldBeginTurn: (@MainActor () -> Bool)?
    var onTurn: (@MainActor (CGFloat) -> Void)?
    var onTurnEnd: (@MainActor () -> Void)?
    var onTurnCancel: (@MainActor () -> Void)?

    /// Where the one finger went down. The pan recognizer begins only after the finger has moved a
    /// little, so its own location is no longer the point that was touched.
    private var touchDownPoint: CGPoint?
    private var isDragging = false
    /// Task 55: the turn was asked for (`shouldBeginTurn`), and how the two fingers moved since they
    /// landed: a pinch or a pan always turns them a little, and that is no turn of the sampler.
    private var wantsTurn = false
    private var twoFingerTurn = SamplerTwoFingerTurn()
    private var pinchScaleSinceStart: CGFloat = 1
    private var panSinceStart: CGPoint = .zero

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
        guard recognizer.state == .began || recognizer.state == .changed else { return endTwoFingerGestureIfLast(recognizer) }
        if recognizer.state == .began { startTwoFingerGestureIfFirst(recognizer) }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        panSinceStart.x += translation.x
        panSinceStart.y += translation.y
        onPan?(translation)
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return endTwoFingerGestureIfLast(recognizer) }
        if recognizer.state == .began { startTwoFingerGestureIfFirst(recognizer) }
        pinchScaleSinceStart *= recognizer.scale
        if let onPinchAt {
            onPinchAt(recognizer.scale, recognizer.location(in: self), bounds.size)
        } else {
            onPinch?(recognizer.scale)
        }
        recognizer.scale = 1
    }

    @objc private func handleTurn(_ recognizer: UIRotationGestureRecognizer) {
        switch recognizer.state {
        case .began:
            startTwoFingerGestureIfFirst(recognizer)
            wantsTurn = shouldBeginTurn?() == true
            twoFingerTurn = SamplerTwoFingerTurn()
            followTurn(recognizer.rotation)
        case .changed:
            followTurn(recognizer.rotation)
        case .ended, .cancelled, .failed:
            // Saved only when the fingers lifted after a real turn; a cancelled touch saves nothing.
            if wantsTurn {
                if recognizer.state == .ended, twoFingerTurn.isApplied { onTurnEnd?() } else { onTurnCancel?() }
            }
            wantsTurn = false
            twoFingerTurn = SamplerTwoFingerTurn()
            endTwoFingerGestureIfLast(recognizer)
        default:
            break
        }
    }

    private func followTurn(_ rotation: CGFloat) {
        guard wantsTurn else { return }
        let pan = Float(hypot(panSinceStart.x, panSinceStart.y))
        if twoFingerTurn.update(rotationRadians: Float(rotation), scale: Float(pinchScaleSinceStart), panPoints: pan) {
            onTurn?(rotation)
        }
    }

    /// The pinch and the pan are counted from the first of the two-finger recognizers to begin.
    private func startTwoFingerGestureIfFirst(_ recognizer: UIGestureRecognizer) {
        let others = ([twoFingerRecognizer, pinchRecognizer, turnRecognizer] as [UIGestureRecognizer]).filter { $0 !== recognizer }
        guard !others.contains(where: { $0.state == .began || $0.state == .changed }) else { return }
        pinchScaleSinceStart = 1
        panSinceStart = .zero
        onTwoFingerBegin?(recognizer.location(in: self), bounds.size)
    }

    /// Task 151: the fingers let go once none of the two-finger recognizers is still running.
    private func endTwoFingerGestureIfLast(_ recognizer: UIGestureRecognizer) {
        guard recognizer.state == .ended || recognizer.state == .cancelled || recognizer.state == .failed else { return }
        let others = ([twoFingerRecognizer, pinchRecognizer, turnRecognizer] as [UIGestureRecognizer]).filter { $0 !== recognizer }
        guard !others.contains(where: { $0.state == .began || $0.state == .changed }) else { return }
        onTwoFingerEnd?()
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
