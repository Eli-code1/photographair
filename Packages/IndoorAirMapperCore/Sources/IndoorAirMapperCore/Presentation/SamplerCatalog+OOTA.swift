import Foundation
import simd

// The OOTA air sampler, designed by Ari Machtinger (task 105). Reference: Ari's research day poster,
// 2026-10-22 ("Fourth draft.png", the newest found). The June 2026 first-test photo (2026-06-30, in
// #air-sampling-general) is an older version; where the two differ, the poster wins. The Onshape workspace
// OOTA V1.1 was seen only by another assistant (codex-oota-sampler-handoff.md), not by us. The design may
// keep changing, and nobody has measured an assembled unit, so the model is PROVISIONAL: every size but
// the filter's is an estimate. docs/OOTA-SAMPLER.md lists what is not known yet.
// - The body: 126 by 126 mm (the CAD rim edges) and about 70 mm deep, about 55 percent of the width,
//   estimated from the side views (not measured; the earlier 142 mm added both shells' CAD edges with no
//   overlap). The front shell, 38 mm through its thickness (a CAD edge), is navy blue; the back half is
//   white (red bodies exist too), with a recessed square mesh panel on its back, drawn as a dark square with
//   a grid of light wires.
// - In about the middle of the front face the bright blue twist ring with three tabs, and a small drip
//   shaped tab at its bottom, holds the filter, a light grey disc 39.5 mm across where it is exposed. The
//   power jack is a small black round connector low on the right of the front. The poster shows "OOTA" in
//   light grey letters at the top right; it is left out (no lettering on models). One hung on a door frame
//   has a cream ring; the blue one is drawn.
// - The air goes in through the filter (the poster), so the filter is the intake part and the stored
//   position is the middle of the filter on the front face, the same point in `SamplerMount.body`. It
//   stands upright on a table with the opening facing the room, or hangs on a bracket at the top of a door
//   frame (the drawing's wall rule covers that). Facing advice and the guidance's size stay generic: none
//   in `PlacementFacing`, no entry in `SamplerDimensions`.
extension SamplerCatalog {
    /// The front shell through its thickness, from a CAD reference edge. Provisional.
    static let ootaFrontShellDepth: Float = 0.038
    /// The assembled body as drawn: 126 by 126 mm from the CAD rim edges, 70 mm deep estimated from the
    /// poster's side views. Provisional until a unit is measured.
    static let ootaProvisionalSize = SIMD3<Float>(0.126, 0.126, 0.070)
    /// The filter's exposed diameter, from Ari's research day poster.
    static let ootaFilterDiameter: Float = 0.0395

    private enum OOTAColor {
        static let backShell = "#F4F4F1"
        static let frontShell = "#1F2B4A"
        static let ring = "#1E7FE0"
        static let filter = "#D6D8D9"
        static let jack = "#121315"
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
            // A small drip shaped tab at the bottom of the ring: a round drop just below it, joined by a short neck.
            part("dripTab", .cylinder(radius: 0.0045, height: 0.002),
                 at: SIMD3(0, centerY - ringRadius - 0.004, front), rotation: facingFront, color: OOTAColor.ring, roughness: 0.5),
            part("dripNeck", .box(size: SIMD3(0.004, 0.005, 0.002), cornerRadius: 0),
                 at: SIMD3(0, centerY - ringRadius - 0.0005, front), color: OOTAColor.ring, roughness: 0.5),
            // The power jack, low on the right of the front face.
            part("powerJack", .cylinder(radius: 0.0045, height: 0.001),
                 at: SIMD3(0.045, 0.016, front + 0.0008), rotation: facingFront, color: OOTAColor.jack, roughness: 0.6),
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
            // Task 147's review: each sampler's intake is named in its hint, the OOTA's too.
            aimHint: "Aim at the filter in the round opening on the front. That's the air intake.",
            // Provisional in code only: users see it like any other sampler (the owner, 2026-11-25).
            measurementsAreProvisional: true
        )
    }
}
