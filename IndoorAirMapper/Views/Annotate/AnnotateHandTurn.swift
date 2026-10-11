import UIKit
import IndoorAirMapperCore

/// Task 45: two fingers turned on the live view turn the selected sampler, as in the review, in
/// steps of 5 degrees. It is saved once, when the fingers lift, like one press of a turn button.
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

    @objc private func handleTurn(_ recognizer: UIRotationGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        let radians = SamplerTurnGesture.turn(screenRotationRadians: Float(recognizer.rotation))
        let model = model()
        guard radians != 0, case .sampler = model.selected else { return }
        let previous = savingTurn
        savingTurn = Task {
            await previous?.value
            await model.rotate(radians: radians)
        }
    }
}
