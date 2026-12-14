#if DEBUG
import IndoorAirMapperCore
import SceneKit
import UIKit
import simd

/// The camera-only scan's furniture drawn as models (a bed with its headboard, a chair with legs and a back), from
/// the same designs Review in 3D draws RoomPlan's furniture with (FurnitureDesigner), in SceneKit for the test's
/// own views. Every part stays inside the measured box: the model only draws that box.
@MainActor
enum RGBFurnitureModels {
    private static var materials: [FurnitureMaterial: SCNMaterial] = [:]

    /// A model standing on `bottom` (ARKit's y) at `centre` (SceneKit x, z), its front facing `front` (SceneKit x, z).
    /// A kind the designs don't know (an unnamed box) is drawn as a plain rounded block.
    static func node(kind: String, width: Double, depth: Double, height: Double,
                     centre: SIMD2<Float>, bottom: Float, front: SIMD2<Float>) -> SCNNode {
        let size = SIMD3<Float>(Float(max(width, 0.05)), Float(max(height, 0.05)), Float(max(depth, 0.05)))
        let model = FurnitureDesigner.model(category: kind == "object" ? "" : kind, size: size, attributes: [])
        let group = SCNNode()
        group.name = "furniture.\(model.variant)"
        for part in model.parts {
            let geometry: SCNGeometry
            switch part.shape {
            case let .box(s, r):
                guard s.min() > 0.0005 else { continue }
                geometry = SCNBox(width: CGFloat(s.x), height: CGFloat(s.y), length: CGFloat(s.z),
                                  chamferRadius: CGFloat(min(r, s.min() / 2)))
            case let .cylinder(radius, h):
                guard radius > 0.0005, h > 0.0002 else { continue }
                geometry = SCNCylinder(radius: CGFloat(radius), height: CGFloat(h))
            }
            geometry.materials = [material(part.material)]
            let n = SCNNode(geometry: geometry)
            n.simdPosition = part.position
            if part.rotationRadians != 0, simd_length(part.rotationAxis) > 0 {
                n.simdOrientation = simd_quatf(angle: part.rotationRadians, axis: simd_normalize(part.rotationAxis))
            }
            group.addChildNode(n)
        }
        group.simdPosition = SIMD3(centre.x, bottom + size.y / 2, centre.y)
        // The designs face +z; turn that to `front`.
        group.simdEulerAngles = SIMD3(0, atan2(front.x, front.y), 0)
        return group
    }

    private static func material(_ kind: FurnitureMaterial) -> SCNMaterial {
        if let m = materials[kind] { return m }
        let m = SCNMaterial()
        m.diffuse.contents = color(kind.colorHex)
        m.lightingModel = .physicallyBased
        m.roughness.contents = kind.roughness
        m.transparency = CGFloat(kind.opacity)
        if kind.opacity < 1 { m.writesToDepthBuffer = false }
        materials[kind] = m
        return m
    }

    private static func color(_ hex: String) -> UIColor {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0xCCCCCC
        return UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}
#endif
