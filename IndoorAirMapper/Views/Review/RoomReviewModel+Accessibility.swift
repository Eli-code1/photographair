import IndoorAirMapperCore
import UIKit

/// Task 141: Review in 3D without a tap on a point or a drag. Placing lands at the middle of the view, as a tap there
/// would (`placementTap`, the same path), and the view turns and zooms in steps.
extension RoomReviewModel {
    static let accessibilityTurnRadians: Float = .pi / 8
    static let accessibilityZoomScale: Float = 0.8

    func performReviewAccessibilityAction(_ name: String) {
        switch name {
        case CameraAccessibility.centerActionName(placeTitle: CameraAccessibilityText.reviewPlace):
            placementTap(normalized: .zero)
            if let line = placementSession?.missMessage ?? placementDescription {
                UIAccessibility.post(notification: .announcement, argument: line)
            }
        case CameraAccessibilityText.turnLeft:
            orbit(deltaAzimuth: Self.accessibilityTurnRadians, deltaElevation: 0)
        case CameraAccessibilityText.turnRight:
            orbit(deltaAzimuth: -Self.accessibilityTurnRadians, deltaElevation: 0)
        case CameraAccessibilityText.zoomIn:
            zoom(scale: Self.accessibilityZoomScale)
        case CameraAccessibilityText.zoomOut:
            zoom(scale: 1 / Self.accessibilityZoomScale)
        default:
            return
        }
    }
}
