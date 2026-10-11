import UIKit
import IndoorAirMapperCore

/// Task 45: two fingers turned on the live view turn the selected sampler, as in the review, in
/// steps of 5 degrees. It is saved once, when the fingers lift, like one press of a turn button,
/// and only when it was clearly a turn (`SamplerTwoFingerTurnRule`, task 55).
/// Its own recognizer, so the view's tap and everything else there stays as it was.
@MainActor
final class AnnotateHandTurn: NSObject {
    /// The coordinator's model now: it can be handed a new one while the view stays.
    private let model: () -> AnnotateModel
    private let recognizer = UIRotationGestureRecognizer()
    private weak var view: UIView?
    /// The turn being saved. Each turn waits for the one before, so it starts from the transform
    /// that one stored and no turn is lost (review A, M5).
    private var savingTurn: Task<Void, Never>?

    init(model: @escaping () -> AnnotateModel) {
        self.model = model
        super.init()
        recognizer.addTarget(self, action: #selector(handleTurn(_:)))
    }

    /// The camera view is kept by the session manager and reused when the screen opens again
    /// (task 44), so the recognizer is taken off any view first and is never on one twice.
    func attach(to view: UIView) {
        detach()
        self.view = view
        view.addGestureRecognizer(recognizer)
    }

    func detach() {
        view?.removeGestureRecognizer(recognizer)
        view = nil
    }

    /// Task 55: the fingers' spread and middle when the turn began, and the decision so far. A
    /// pinch or a move of the two fingers turns them a little too, and that turns nothing.
    private var startSpread: CGFloat?
    private var startMiddle: CGPoint?
    private var turn = SamplerTwoFingerTurn()

    @objc private func handleTurn(_ recognizer: UIRotationGestureRecognizer) {
        switch recognizer.state {
        case .began:
            turn = SamplerTwoFingerTurn()
            let fingers = fingerPoints(of: recognizer)
            startSpread = fingers.map { hypot($0.1.x - $0.0.x, $0.1.y - $0.0.y) }
            startMiddle = fingers.map { CGPoint(x: ($0.0.x + $0.1.x) / 2, y: ($0.0.y + $0.1.y) / 2) }
            follow(recognizer)
        case .changed:
            follow(recognizer)
        case .ended:
            follow(recognizer)
            defer { turn = SamplerTwoFingerTurn() }
            guard turn.isApplied else { return }
            let radians = SamplerTurnGesture.turn(screenRotationRadians: Float(recognizer.rotation))
            let model = model()
            guard radians != 0, case .sampler = model.selected else { return }
            // Each turn waits for the one before, so no turn is lost (review A, M5).
            let previous = savingTurn
            savingTurn = Task {
                await previous?.value
                await model.rotate(radians: radians)
            }
        default:
            turn = SamplerTwoFingerTurn()
        }
    }

    private func follow(_ recognizer: UIRotationGestureRecognizer) {
        // At the lift the touches may be gone; the last reading then stands.
        guard let fingers = fingerPoints(of: recognizer), let startSpread, startSpread > 0, let startMiddle else { return }
        let spread = hypot(fingers.1.x - fingers.0.x, fingers.1.y - fingers.0.y)
        let middle = CGPoint(x: (fingers.0.x + fingers.1.x) / 2, y: (fingers.0.y + fingers.1.y) / 2)
        let pan = hypot(middle.x - startMiddle.x, middle.y - startMiddle.y)
        turn.update(rotationRadians: Float(recognizer.rotation), scale: Float(spread / startSpread), panPoints: Float(pan))
    }

    private func fingerPoints(of recognizer: UIRotationGestureRecognizer) -> (CGPoint, CGPoint)? {
        guard recognizer.numberOfTouches >= 2, let view else { return nil }
        return (recognizer.location(ofTouch: 0, in: view), recognizer.location(ofTouch: 1, in: view))
    }
}
