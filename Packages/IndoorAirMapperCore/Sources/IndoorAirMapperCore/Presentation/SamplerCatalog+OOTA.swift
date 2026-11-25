import Foundation
import simd

// The OOTA air sampler, designed by Ari Machtinger (task 105). A simplified drawing from the notes on
// the Onshape workspace OOTA V1.1 (codex-oota-sampler-handoff.md); nobody has measured an assembled unit.
// PROVISIONAL: every size here is an estimate, and docs/OOTA-SAMPLER.md lists what is not known yet.
// - The deeper back shell: its rim 126 by 126 mm and 104 mm deep (CAD reference edges), with a
//   recessed square mesh panel on its back face, drawn as a dark square with a grid of light wires.
// - The shallow front shell: 38 mm through its thickness (a CAD reference edge), the same 126 by 126 mm
//   face assumed, with a large round opening (about 72 mm across, a guess) whose face dishes in toward
//   it, three twist retainer cutouts on its edge, and the twist filter holder with a light filter
//   behind it; a smaller round hole off center on one narrow side (which side is a guess: the right one
//   seen from the front). No OOTA lettering: the models carry no lettering or logo.
// - The two halves slide together; the overlap at the joint is not known, so none is assumed and the
//   drawing is 142 mm deep, with a seam line where the halves meet.
// - Which opening takes in room air, which way it faces when installed, and what supports it are not
//   known. So the broad face with the round opening is drawn as the front (+Z), it stands on one of its
//   narrow sides, and no part is marked as the intake. The stored position is, provisionally, the
//   middle of the round opening on the front face (the likely intake, and where a person aims the
//   camera), the same point in `SamplerMount.body` (review of task 105). Facing advice and the
//   guidance's size stay generic: none in `PlacementFacing`, no entry in `SamplerDimensions`.
extension SamplerCatalog {
    /// The back shell's rim and depth, from the CAD reference edges. Provisional.
    static let ootaBackShellSize = SIMD3<Float>(0.126, 0.126, 0.104)
    /// The front shell through its thickness, from a CAD reference edge. Provisional.
    static let ootaFrontShellDepth: Float = 0.038
    /// The assembled body as drawn: the back shell with the front shell in front of it, no overlap
    /// assumed at the slide joint. Provisional until the assembled unit is measured.
    static let ootaProvisionalSize = SIMD3<Float>(0.126, 0.126, ootaBackShellSize.z + ootaFrontShellDepth)

    private enum OOTAColor {
        static let shell = "#E2E4E0"
        static let seam = "#B5B8B3"
        static let notch = "#3A3D40"
        static let holder = "#6B6F73"
        static let filter = "#F1F0EA"
        static let hole = "#2B2D30"
        static let meshBack = "#2A2C2F"
        static let meshWire = "#A3A7AA"
    }

    static var oota: SamplerModelDescription {
        let size = ootaProvisionalSize
        let centerY = size.y / 2
        let front = size.z / 2
        let back = -size.z / 2
        let matte: Float = 0.7
        // The round opening, centered on the front face, its face dishing in to it.
        let openingRadius: Float = 0.036
        let bevelOuter: Float = 0.041
        let bevelDepth: Float = 0.004
        let hole = SIMD3<Float>(0, 0, bevelOuter)

        var parts: [SamplerPart] = [
            part("body", .roundedPrism(size: size, cornerRadius: 0.008, edgeRadius: 0.004, frontHole: hole),
                 at: SIMD3(0, centerY, 0), color: OOTAColor.shell, roughness: matte),
            // A hair larger than the body, so only its outline shows: where the front shell meets the back shell.
            part("seam", .roundedPrism(size: SIMD3(size.x + 0.0006, size.y + 0.0006, 0.0008), cornerRadius: 0.0083, edgeRadius: 0, frontHole: .zero),
                 at: SIMD3(0, centerY, front - ootaFrontShellDepth), color: OOTAColor.seam, roughness: matte),
            part("openingBevel", .bevelRing(innerRadius: openingRadius, outerRadius: bevelOuter, depth: bevelDepth),
                 at: SIMD3(0, centerY, front - bevelDepth / 2 + 0.0002), color: OOTAColor.shell, roughness: matte),
            // Wider than the opening, so the inside of the shell never shows through it.
            part("filterHolder", .cylinder(radius: bevelOuter + 0.0015, height: 0.002),
                 at: SIMD3(0, centerY, front - 0.008), rotation: facingFront, color: OOTAColor.holder, roughness: 0.6),
            part("filter", .cylinder(radius: 0.030, height: 0.0006),
                 at: SIMD3(0, centerY, front - 0.0067), rotation: facingFront, color: OOTAColor.filter, roughness: 0.9),
            // Off center on the right narrow side of the front shell, facing +X.
            part("sideHole", .cylinder(radius: 0.005, height: 0.001),
                 at: SIMD3(size.x / 2 + 0.0003, centerY + 0.025, front - ootaFrontShellDepth / 2),
                 rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 0, 1)), color: OOTAColor.hole, roughness: 0.9),
        ]
        // The twist retainer's cutouts: three dark notches on the edge of the opening, a third of a turn
        // apart, standing a hair proud of the face so the 3D export (which draws the body as a block) shows them.
        let notchRadius = (openingRadius + bevelOuter) / 2
        for index in 0..<3 {
            let angle = Float.pi / 2 + Float(index) * 2 * .pi / 3
            parts.append(part("retainerNotch\(index)", .box(size: SIMD3(0.008, 0.005, 0.003), cornerRadius: 0),
                              at: SIMD3(notchRadius * cos(angle), centerY + notchRadius * sin(angle), front - 0.001),
                              rotation: simd_quatf(angle: angle - .pi / 2, axis: SIMD3(0, 0, 1)), color: OOTAColor.notch, roughness: 0.8))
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
            // PROVISIONAL: the middle of the round opening, until Ari confirms which opening takes in room air.
            intakePoint: SIMD3(0, centerY, front),
            boundingSize: bounds.max - bounds.min,
            aimHint: genericAimHint,
            measurementsAreProvisional: true
        )
    }
}
