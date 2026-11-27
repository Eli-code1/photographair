import IndoorAirMapperCore
import RealityKit
import UIKit

/// Task 120 (audit S8): a small white ring on the floor at each corner the person tapped while lining the room up, so
/// a tap that landed on a skirting board or a chair leg shows at once (`CornerTapMarks`). In the numbers of the
/// session without the map, on an anchor of its own: the marker anchor is hidden while the room isn't set. Only a
/// drawing: nothing here runs, pauses or reconfigures the session.
@MainActor
final class CornerTapMarkDrawing {
    static let ringDiameterMeters: Float = 0.12
    static let ringWidthMeters: Float = 0.015

    private let anchor = AnchorEntity(world: matrix_identity_float4x4)
    private var shown: [SIMD3<Float>] = []
    private weak var arView: ARView?

    func show(_ marks: [SIMD3<Float>], in arView: ARView?) {
        guard marks != shown || self.arView !== arView else { return }
        if self.arView !== arView {
            self.arView?.scene.removeAnchor(anchor)
            self.arView = arView
            if !marks.isEmpty { arView?.scene.addAnchor(anchor) }
        }
        shown = marks
        anchor.children.removeAll()
        if marks.isEmpty {
            arView?.scene.removeAnchor(anchor)
            return
        }
        if anchor.scene == nil { arView?.scene.addAnchor(anchor) }
        for mark in marks {
            anchor.addChild(Self.ring(at: mark))
        }
        AppLog.record("annotate", "corner marks drawn count=\(marks.count)")
    }

    func remove() {
        arView?.scene.removeAnchor(anchor)
        anchor.children.removeAll()
        shown = []
    }

    /// Twelve short flat bars round a circle read as a ring at a glance, without a mesh of its own.
    private static func ring(at point: SIMD3<Float>) -> Entity {
        let ring = Entity()
        ring.position = point + SIMD3(0, 0.004, 0)
        let segments = 12
        let radius = ringDiameterMeters / 2
        let length = 2 * .pi * radius / Float(segments) * 1.05
        let mesh = MeshResource.generateBox(size: SIMD3(length, 0.002, ringWidthMeters))
        var material = UnlitMaterial(color: .white)
        material.blending = .transparent(opacity: 0.9)
        for index in 0..<segments {
            let angle = Float(index) / Float(segments) * 2 * .pi
            let bar = ModelEntity(mesh: mesh, materials: [material])
            bar.position = SIMD3(radius * cos(angle), 0, radius * sin(angle))
            bar.orientation = simd_quatf(angle: -angle + .pi / 2, axis: SIMD3(0, 1, 0))
            ring.addChild(bar)
        }
        return ring
    }
}
