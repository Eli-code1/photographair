import Foundation
import simd

// InBio Apollo, as the owner's 43 second video of the lab's unit shows it (2026-11-02), sized from
// the caliper width of 110.5 mm, with the owner's answers of 2026-11-03: the air goes in through the
// face with the logo, and an Apollo stands on little rubber feet unless it is on a tripod, when it
// has a tripod mount instead. Frame numbers are of that video pulled at two a second.
// - a matte white rounded-square shell, corners rounding over about 19 mm (frame 46), its edges
//   about 10 mm (frames 13, 55), a seam around it 19 mm in from the front (frames 13, 16, 55);
// - the front (the logo face, the intake): a round opening 64 mm up the shell with the face dishing
//   in toward it and a near black grille with a hint of navy, 84.5 mm across: a hub 28 mm across with
//   a small dark dot in its middle and 25 slats that curve a little clockwise going outward, a grey
//   filter behind it (frames 46, 47, 61). No logo is drawn;
// - the back: the same opening and grille, slats curving the same way seen from outside, and a
//   silver power jack 10 mm up the shell, centered below it, its ring 8.4 mm across with a dark
//   middle 5.6 mm across (frames 45, 46, 11, 66);
// - on top, a slot across the width 19 mm in from the front, at the seam, with an opaque white
//   cartridge standing 27 mm out of it, about 68 mm wide and 4 mm thick, five pockets on its face
//   toward the back (frames 30, 45, 46, 47, 59, 61, 73), and three short marks behind the slot
//   (frames 16, 73);
// - under the shell, on a surface: two rubber strips in the two grooves on the bottom (the owner,
//   2026-11-05). The video shows the grooves empty, either side of the maker's label, running front
//   to back about 30 mm apart and 6 to 7 mm wide, mostly hidden by the tripod mount (frame 34 and the
//   frames at 16.3 to 19.9 s). The strips (6 mm wide, 40 mm long, 3 mm high) are estimates;
// - under the shell, on a tripod: a 5 mm tripod mount about 58 by 40 mm, its long side across the
//   width and its middle 4.5 mm toward the front, blue on its sides with a black pad over the whole
//   of its bottom, and a blue threaded insert 22 mm across under the middle of the base (frames 7,
//   13, 34, 36, 39 and the frames at 16.3 to 19.9 s, measured with the camera's nearness allowed for);
// - a plain label on the left side seen from the front, where the lab sticks its own (frames 4, 64).
// No lettering, no maker's logo, no QR code: the label is drawn blank.
extension SamplerCatalog {
    /// Owner's caliper measurements of the shell, width, height, depth. Change the size here only.
    static let apolloBodySize = SIMD3<Float>(0.1105, 0.119, 0.0635)
    /// The tripod mount under the shell of an Apollo on a tripod.
    static let apolloTripodMountThickness: Float = 0.005
    /// The two rubber strips under the shell of an Apollo on a surface. An estimate: the video shows
    /// only the empty grooves they go in.
    static let apolloFootHeight: Float = 0.003
    static let apolloSlatCount = 25

    private enum ApolloColor {
        static let shell = "#EEECE7"
        static let seam = "#C9C5BD"
        static let grille = "#1E2029"
        static let cavity = "#0E1119"
        static let hubDot = "#3A3D46"
        static let silver = "#D2D4D6"
        static let jackHole = "#1C1C1E"
        static let cartridge = "#F3F2EE"
        static let pocket = "#DEDCD5"
        static let slot = "#2E2E30"
        static let label = "#F8F8F6"
        static let mountBlue = "#2C3A9E"
        static let insertBlue = "#3445B8"
        static let pad = "#222224"
        static let thread = "#141416"
        static let rubber = "#2A2A2C"
    }

    static var apollo: SamplerModelDescription { apollo(onTripod: false) }

    static func apollo(onTripod: Bool) -> SamplerModelDescription {
        let size = apolloBodySize
        let lift = onTripod ? apolloTripodMountThickness : apolloFootHeight
        let shellTop = lift + size.y
        let bodyCenterY = lift + size.y / 2
        let front = size.z / 2
        let matte: Float = 0.6
        let openingY = lift + 0.064
        let bevelOuter: Float = 0.047
        let grilleRadius: Float = 0.04225
        let bevelDepth: Float = 0.004
        let grilleZ = front - bevelDepth - 0.00075
        let hole = SIMD3<Float>(0, openingY - bodyCenterY, bevelOuter)
        let grille = SamplerPartShape.swirlGrille(hubRadius: 0.014, outerRadius: grilleRadius, slatCount: apolloSlatCount, sweepRadians: -0.35, thickness: 0.0015)
        let slotZ = front - 0.019
        let cartridgeRise: Float = 0.027
        let cartridgeThickness: Float = 0.004
        let pocketPitch: Float = 0.0133
        let marksZ = front - 0.028

        var parts: [SamplerPart] = [
            // Open front and back inside the bevels; hole offsets are from the body center.
            part("body", .roundedPrism(size: size, cornerRadius: 0.019, edgeRadius: 0.010, frontHole: hole, backHole: hole),
                 at: SIMD3(0, bodyCenterY, 0), color: ApolloColor.shell, roughness: matte, estimated: false),
            // A hair larger than the shell, so only its outline shows: the seam between the halves.
            part("seam", .roundedPrism(size: SIMD3(size.x + 0.0006, size.y + 0.0006, 0.0008), cornerRadius: 0.0193, edgeRadius: 0, frontHole: .zero),
                 at: SIMD3(0, bodyCenterY, front - 0.019), color: ApolloColor.seam, roughness: matte),
        ]
        // The front (the intake) and the back carry the same opening; the back one is turned around.
        for (side, prefix) in [(Float(1), ""), (-1, "back")] {
            func name(_ base: String) -> String { prefix.isEmpty ? base : prefix + base.prefix(1).uppercased() + base.dropFirst() }
            let turn: simd_quatf? = side > 0 ? nil : facingBackFromZ
            parts += [
                part(name(side > 0 ? "faceBevel" : "bevel"), .bevelRing(innerRadius: grilleRadius, outerRadius: bevelOuter, depth: bevelDepth),
                     at: SIMD3(0, openingY, side * (front - bevelDepth / 2 + 0.0002)), rotation: turn, color: ApolloColor.shell, roughness: matte),
                // Wider than the opening and close behind the slats, so at an angle the gaps show only
                // this dark disc, never the inside of the shell.
                part(name("cavity"), .cylinder(radius: bevelOuter + 0.001, height: 0.002),
                     at: SIMD3(0, openingY, side * (grilleZ - 0.002)), rotation: facingFront, color: ApolloColor.cavity, roughness: 0.9),
                part(name("grille"), grille,
                     at: SIMD3(0, openingY, side * grilleZ), rotation: turn, color: ApolloColor.grille, roughness: 0.6, isIntake: side > 0),
                part(name("hubDot"), .cylinder(radius: 0.00225, height: 0.0006),
                     at: SIMD3(0, openingY, side * (grilleZ + 0.001)), rotation: facingFront, color: ApolloColor.hubDot, roughness: 0.6),
            ]
        }
        parts += [
            // On the back, below its grille.
            part("powerJack", .cylinder(radius: 0.0042, height: 0.0012),
                 at: SIMD3(0, lift + 0.010, -(front + 0.0003)), rotation: facingFront, color: ApolloColor.silver, roughness: 0.3, metallic: 0.3),
            part("powerJackHole", .cylinder(radius: 0.0028, height: 0.0006),
                 at: SIMD3(0, lift + 0.010, -(front + 0.0008)), rotation: facingFront, color: ApolloColor.jackHole, roughness: 0.9),
            // Across the flat of the top; the real slot runs on over the rounded corners.
            part("topSlot", .box(size: SIMD3(0.074, 0.0006, 0.006), cornerRadius: 0),
                 at: SIMD3(0, shellTop + 0.0001, slotZ), color: ApolloColor.slot, roughness: 0.9),
            // Reaches 5 mm into the slot, so it reads as seated rather than floating.
            part("cartridge", .box(size: SIMD3(0.068, cartridgeRise + 0.005, cartridgeThickness), cornerRadius: 0.0015),
                 at: SIMD3(0, shellTop + (cartridgeRise - 0.005) / 2, slotZ), color: ApolloColor.cartridge, roughness: 0.5),
        ]
        for index in 0..<5 {
            parts.append(part("cartridgePocket\(index)", .box(size: SIMD3(0.011, 0.019, 0.0004), cornerRadius: 0),
                              at: SIMD3(Float(index - 2) * pocketPitch, shellTop + 0.011, slotZ - cartridgeThickness / 2 - 0.0001),
                              color: ApolloColor.pocket, roughness: 0.6))
        }
        for index in 0..<3 {
            parts.append(part("topMark\(index)", .box(size: SIMD3(0.0105, 0.0004, 0.001), cornerRadius: 0),
                              at: SIMD3(0, shellTop + 0.0002, marksZ + Float(index - 1) * 0.0027), color: ApolloColor.slot, roughness: 0.9))
        }
        parts.append(part("sideLabel", .box(size: SIMD3(0.0006, 0.058, 0.038), cornerRadius: 0),
                          at: SIMD3(-(size.x / 2 + 0.0002), bodyCenterY, 0), color: ApolloColor.label, roughness: 0.7))
        if onTripod {
            let mountSize = SIMD2<Float>(0.058, 0.040)
            let mountZ: Float = 0.0045
            parts += [
                // From the top of the pad to the shell; the pad under it covers its whole bottom, and the
                // insert and its thread stand a hair proud of the pad. The mount sits toward the front,
                // its insert under the middle of the base.
                part("tripodMount", .box(size: SIMD3(mountSize.x, lift - 0.001, mountSize.y), cornerRadius: 0),
                     at: SIMD3(0, (lift + 0.001) / 2, mountZ), color: ApolloColor.mountBlue, roughness: 0.6),
                part("tripodPad", .box(size: SIMD3(mountSize.x, 0.0006, mountSize.y), cornerRadius: 0),
                     at: SIMD3(0, 0.0007, mountZ), color: ApolloColor.pad, roughness: 0.95),
                // The stand screws in here, under the middle of the base.
                part("tripodInsert", .cylinder(radius: 0.011, height: 0.0008),
                     at: SIMD3(0, 0.0006, 0), color: ApolloColor.insertBlue, roughness: 0.5),
                part("tripodThread", .cylinder(radius: 0.003, height: 0.0003),
                     at: SIMD3(0, 0.00015, 0), color: ApolloColor.thread, roughness: 0.9),
            ]
        } else {
            // In the grooves, 15 mm either side of the middle, front to back on the flat of the bottom
            // (it ends 21.75 mm from the middle, where the front and back edges round over). Plain
            // boxes: a rounded one costs about 600 triangles, these 12 each.
            for (index, side) in [Float(-1), 1].enumerated() {
                parts.append(part("rubberStrip\(index)", .box(size: SIMD3(0.006, lift, 0.040), cornerRadius: 0),
                                  at: SIMD3(side * 0.015, lift / 2, 0), color: ApolloColor.rubber, roughness: 0.95))
            }
        }

        let bounds = boundingBox(of: parts)
        return SamplerModelDescription(
            kind: .apollo,
            displayName: "InBio Apollo",
            parts: parts,
            intakePoint: SIMD3(0, openingY, grilleZ),
            boundingSize: bounds.max - bounds.min,
            aimHint: "Aim at the grille on the side with the logo, not the one above the power jack. That's the air intake.",
            isOnTripod: onTripod
        )
    }
}
