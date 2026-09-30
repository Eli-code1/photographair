import UIKit
import IndoorAirMapperCore

/// Task 45: two fingers turned on the live view turn the selected sampler, as in the review, in
/// steps of 5 degrees. It is saved once, when the fingers lift, like one press of a turn button.
/// Its own recognizer, so the view's tap and everything else there stays as it was.
@MainActor
final class AnnotateHandTurn: NSObject {
    private let model: AnnotateModel
    private let recognizer = UIRotationGestureRecognizer()
    private weak var view: UIView?

    init(model: AnnotateModel) {
        self.model = model
        super.init()
        recognizer.addTarget(self, action: #selector(handleTurn(_:)))
    }

    func attach(to view: UIView) {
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
        guard radians != 0, case .sampler = model.selected else { return }
        Task { await model.rotate(radians: radians) }
    }
}
