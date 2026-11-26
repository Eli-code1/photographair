import Foundation
import simd

// The OOTA air sampler, designed by Ari Machtinger (task 105). A simplified drawing from the notes on
// the Onshape workspace OOTA V1.1 (codex-oota-sampler-handoff.md), a photo of the lab's first OOTA test
// and Ari's research day poster (2026-11-25). Nobody has measured an assembled unit.
// PROVISIONAL: every size but the filter's is an estimate; docs/OOTA-SAMPLER.md lists what is not known yet.
// - The deeper back shell: its rim 126 by 126 mm and 104 mm deep (CAD reference edges), white, with a
//   recessed square mesh panel on its back face, drawn as a dark square with a grid of light wires.
// - The shallow front shell: 38 mm through its thickness (a CAD reference edge), the same 126 by 126 mm
//   face assumed, navy blue (the photo; red ones exist too). In about the middle of its face the bright
//   blue twist ring with three tabs holds the filter, a light grey disc 39.5 mm across where it is exposed
//   (the poster). A smaller round hole sits on the right narrow side, where the power cable comes out.
//   The photo shows "OOTA" in light grey letters at the top right; it is left out (no lettering on models).
// - The two halves slide together; the overlap at the joint is not known, so none is assumed and the
//   drawing is 142 mm deep. The photo suggests it is thinner, about 6 to 8 cm; not measured.
// - The air goes in through the filter in the round opening (the poster), so the filter is the intake
//   part and the stored position is the middle of the filter on the front face, the same point in
//   `SamplerMount.body`. Its height and depth follow the provisional size. It stands on a narrow edge
//   with the opening facing the room (the photo), or hangs on a wall or a door (the poster); facing
//   advice and the guidance's size stay generic: none in `PlacementFacing`, no entry in `SamplerDimensions`.
extension SamplerCatalog {
    /// The back shell's rim and depth, from the CAD reference edges. Provisional.
    static let ootaBackShellSize = SIMD3<Float>(0.126, 0.126, 0.104)
    /// The front shell through its thickness, from a CAD reference edge. Provisional.
    static let ootaFrontShellDepth: Float = 0.038
    /// The assembled body as drawn: the back shell with the front shell in front of it, no overlap
    /// assumed at the slide joint. Provisional until the assembled unit is measured.
    static let ootaProvisionalSize = SIMD3<Float>(0.126, 0.126, ootaBackShellSize.z + ootaFrontShellDepth)
    /// The filter's exposed diameter, from Ari's research day poster.
    static let ootaFilterDiameter: Float = 0.0395

    private enum OOTAColor {
        static let backShell = "#F4F4F1"
        static let frontShell = "#1F2B4A"
        static let ring = "#1E7FE0"
        static let filter = "#D6D8D9"
        static let hole = "#15171A"
        static let meshBack = "#2A2C2F"
        static let meshWire = "#A3A7AA"
    }

    static var oota: SamplerModelDescription {
        let size = ootaProvisionalSize
        let centerY = size.y / 2
        let front = size.z / 2
        let back = -size.z / 2
        let matte: Float = 0.7
        let ringRadius: Float = 0.034
        // A hair larger than the body, so the front 38 mm shows navy and its back edge reads as the joint.
        let shellGrow: Float = 0.0006
        let shellDepth = ootaFrontShellDepth + shellGrow / 2

        var parts: [SamplerPart] = [
            part("body", .roundedPrism(size: size, cornerRadius: 0.008, edgeRadius: 0.004, frontHole: .zero),
                 at: SIMD3(0, centerY, 0), color: OOTAColor.backShell, roughness: matte),
            part("frontShell", .roundedPrism(size: SIMD3(size.x + shellGrow, size.y + shellGrow, shellDepth), cornerRadius: 0.0083, edgeRadius: 0.004, frontHole: .zero),
                 at: SIMD3(0, centerY + shellGrow / 2, front + shellGrow / 2 - shellDepth / 2), color: OOTAColor.frontShell, roughness: matte),
            // The twist ring stands 1 mm proud of the face and the filter half a millimeter more, so both show
            // in the 3D export too (it draws the shells as blocks).
            part("twistRing", .cylinder(radius: ringRadius, height: 0.002),
                 at: SIMD3(0, centerY, front), rotation: facingFront, color: OOTAColor.ring, roughness: 0.5),
            part("filter", .cylinder(radius: ootaFilterDiameter / 2, height: 0.002),
                 at: SIMD3(0, centerY, front + 0.0005), rotation: facingFront, color: OOTAColor.filter, roughness: 0.9,
                 isIntake: true, estimated: false),
            // On the right narrow side of the front shell, facing +X, where the power cable comes out.
            part("sideHole", .cylinder(radius: 0.005, height: 0.001),
                 at: SIMD3(size.x / 2 + shellGrow, centerY + 0.025, front - ootaFrontShellDepth / 2),
                 rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 0, 1)), color: OOTAColor.hole, roughness: 0.9),
        ]
        // The ring's three tabs, a third of a turn apart, standing out from its edge.
        let tabRadius = ringRadius + 0.003
        for index in 0..<3 {
            let angle = Float.pi / 2 + Float(index) * 2 * .pi / 3
            parts.append(part("twistTab\(index)", .box(size: SIMD3(0.010, 0.008, 0.002), cornerRadius: 0),
                              at: SIMD3(tabRadius * cos(angle), centerY + tabRadius * sin(angle), front),
                              rotation: simd_quatf(angle: angle - .pi / 2, axis: SIMD3(0, 0, 1)), color: OOTAColor.ring, roughness: 0.5))
        }
        // The square mesh panel inside the back shell's rim: a dark square with a grid of wires on it.
        let panelSide: Float = 0.100
        let wireCount = 9
        let pitch: Float = 0.010
        parts.append(part("meshPanel", .box(size: SIMD3(panelSide, panelSide, 0.0006), cornerRadius: 0),
                          at: SIMD3(0, centerY, back - 0.0003), color: OOTAColor.meshBack, roughness: 0.9))
        for index in 0..<wireCount {
            let offset = Float(index - wireCount / 2) * pitch
            parts.append(part("meshWireUp\(index)", .box(size: SIMD3(0.0012, panelSide, 0.0006), cornerRadius: 0),
                              at: SIMD3(offset, centerY, back - 0.0009), color: OOTAColor.meshWire, roughness: 0.5, metallic: 0.3))
            parts.append(part("meshWireAcross\(index)", .box(size: SIMD3(panelSide, 0.0012, 0.0006), cornerRadius: 0),
                              at: SIMD3(0, centerY + offset, back - 0.0009), color: OOTAColor.meshWire, roughness: 0.5, metallic: 0.3))
        }

        let bounds = boundingBox(of: parts)
        return SamplerModelDescription(
            kind: .oota,
            displayName: "OOTA",
            parts: parts,
            // The middle of the filter on the front face. Where it is depends on the provisional size.
            intakePoint: SIMD3(0, centerY, front),
            boundingSize: bounds.max - bounds.min,
            aimHint: genericAimHint,
            measurementsAreProvisional: true
        )
    }
}
