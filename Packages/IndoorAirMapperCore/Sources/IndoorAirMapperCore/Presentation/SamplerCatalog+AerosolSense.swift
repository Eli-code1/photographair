import Foundation
import simd

// Thermo Fisher AerosolSense, rebuilt in task 148 from the owner's photos of the lab's unit (about 45, from every
// side; 2026-11-30), measured on a straight-on front photo where the listed width of 0.356 m is 653 px:
// - four dark rubber feet under a thin light grey plinth, a little inset from the body, about 16 mm together;
// - a box of a body 214 mm tall above the plinth and about 270 mm deep, painted very light grey on its sides and top;
// - the front has no square top and bottom edges: a 45 degree bevel along the whole top front edge and the whole bottom
//   front edge, each about 36 mm tall and deep, with the flat upright face between them. The front is brushed metal
//   (the door that hinges down onto the cartridge), split by a thin dark gap into a narrow strip on the left, with a
//   small green light near its top, and the main panel, with a black pull handle and a round key lock on its top bevel;
// - a smaller light grey block on the back, lower than the body, its top back edge bevelled, the power cable at its back;
// - the sampling head (the intake): an off-white stem standing on a thin metal ring held by six screws, under a wider
//   cap about as tall as the stem. The cap is an upside-down cup, open underneath (the air goes in under its rim), with
//   a slightly rounded top edge. It stands near the middle of the top, a little forward and about 3 cm right of centre.
// The drawing can't cut a corner off a box, so each bevel is a square bar turned 45 degrees about X filling the cut
// between a shorter main box and an upright front block; the metal front is thin plates laid on that grey shape, a
// little in from the sides, so the sides keep the bevelled profile in grey. No lettering or logo (the real unit says
// "thermo scientific" and "AerosolSense").
extension SamplerCatalog {
    /// Reseller listing, overall width, height, depth, read as including the feet and the head.
    static let aerosolSenseOverallSize = SIMD3<Float>(0.356, 0.368, 0.330)

    private enum SenseColor {
        static let painted = "#D7D8D8"
        static let plinth = "#CDCECE"
        static let brushed = "#A8AAAD"
        static let head = "#E3E2DE"
        static let dark = "#1C1C1E"
        static let flange = "#C9CBCC"
        static let screw = "#9A9C9F"
        static let rubber = "#2B2B2D"
        static let light = "#3BD16F"
        static let backBlock = "#C8C8C6"
    }

    static var aerosolSense: SamplerModelDescription {
        let overall = aerosolSenseOverallSize
        let width = overall.x
        let front = overall.z / 2
        let back = -overall.z / 2

        // Feet and plinth, body.
        let footHeight: Float = 0.010
        let bodyBottom: Float = 0.016
        let bodyTop: Float = 0.230
        let bodyHeight = bodyTop - bodyBottom
        let bodyBack = front - 0.270
        let bodyMiddleZ = (front + bodyBack) / 2
        // The metal plates on the front, how far they sit in from the sides, and each bevel's height and depth.
        let plate: Float = 0.003
        let sideInset: Float = 0.003
        let bevel: Float = 0.036
        let shapeFront = front - plate
        let bar = bevel * sqrt(2)
        let paint: Float = 0.85
        let metal: Float = 0.4
        // Brushed, not polished: more metallic than this drew the front a dark grey under the review's lights.
        let brushedMetallic: Float = 0.55
        // The plinth is a little in from the body's bottom face, which ends where the bottom bevel starts.
        let plinthInset: Float = 0.008
        let plinthFront = front - bevel - plinthInset
        let plinthBack = bodyBack + plinthInset

        // The sampling head.
        let headX: Float = 0.030
        let headZ = bodyMiddleZ + 0.005
        let flangeRadius: Float = 0.050
        let flangeHeight: Float = 0.0015
        let stemRadius: Float = 0.034
        let capRadius: Float = 0.057
        let capHeight: Float = 0.070
        let capBottom = overall.y - capHeight
        let stemTop = capBottom + 0.008

        // The back block.
        let blockWidth = width * 0.7
        let blockTop = bodyBottom + bodyHeight * 0.7
        let blockBevel: Float = 0.020

        let upFront = simd_quatf(angle: -.pi / 4, axis: SIMD3<Float>(1, 0, 0))
        let downFront = simd_quatf(angle: .pi / 4, axis: SIMD3<Float>(1, 0, 0))
        // A square bar turned this way stands on one edge (a diamond seen from the side); it also turns a cylinder's
        // +Y to face up and out of the top bevel.
        let diamond = simd_quatf(angle: .pi / 4, axis: SIMD3<Float>(1, 0, 0))
        let zUp = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
        let upTop = SIMD3<Float>(0, 1, 1) / sqrt(2)
        let downBottom = SIMD3<Float>(0, -1, 1) / sqrt(2)
        // The middle of each bevel's outer face, on the metal.
        let topBevelMiddle = SIMD3<Float>(0, bodyTop - bevel / 2, front - bevel / 2)
        let bottomBevelMiddle = SIMD3<Float>(0, bodyBottom + bevel / 2, front - bevel / 2)

        var parts: [SamplerPart] = [
            part("plinth", .box(size: SIMD3(width - 2 * plinthInset, bodyBottom - footHeight, plinthFront - plinthBack), cornerRadius: 0.002),
                 at: SIMD3(0, (footHeight + bodyBottom) / 2, (plinthFront + plinthBack) / 2), color: SenseColor.plinth, roughness: paint),
            // The painted shape: a main box that stops short of the front, an upright block between the bevels, and a
            // bar along each front edge whose outer face is the bevel.
            // Square edges: a rounded one showed as a line down the side where the body meets the front block.
            part("body", .box(size: SIMD3(width, bodyHeight, shapeFront - bevel - bodyBack), cornerRadius: 0),
                 at: SIMD3(0, bodyBottom + bodyHeight / 2, (shapeFront - bevel + bodyBack) / 2), color: SenseColor.painted, roughness: paint),
            part("frontBlock", .box(size: SIMD3(width, bodyHeight - 2 * bevel, bevel), cornerRadius: 0),
                 at: SIMD3(0, bodyBottom + bodyHeight / 2, shapeFront - bevel / 2), color: SenseColor.painted, roughness: paint),
            part("topBevelBlock", .box(size: SIMD3(width, bar, bar), cornerRadius: 0),
                 at: SIMD3(0, bodyTop - bevel, shapeFront - bevel), rotation: diamond, color: SenseColor.painted, roughness: paint),
            part("bottomBevelBlock", .box(size: SIMD3(width, bar, bar), cornerRadius: 0),
                 at: SIMD3(0, bodyBottom + bevel, shapeFront - bevel), rotation: diamond, color: SenseColor.painted, roughness: paint),
        ]

        // The brushed metal front: the narrow strip on the left as you face it, the dark gap, the main panel.
        let left = -width / 2
        let stripLeft = left + sideInset
        let stripRight = left + 0.052
        let gapRight = stripRight + 0.0025
        let panelRight = width / 2 - sideInset
        let uprightHeight = bodyHeight - 2 * bevel
        for (name, from, to, depth, color, rough, metallic) in [
            ("strip", stripLeft, stripRight, plate, SenseColor.brushed, metal, brushedMetallic),
            ("gap", stripRight, gapRight, plate / 2, SenseColor.dark, Float(0.6), Float(0)),
            ("panel", gapRight, panelRight, plate, SenseColor.brushed, metal, brushedMetallic),
        ] {
            let x = (from + to) / 2
            let across = to - from
            // The gap is a thinner, darker plate set back between the two, so it reads as a slot.
            let setBack = plate - depth
            parts.append(part("\(name)Front", .box(size: SIMD3(across, uprightHeight, depth), cornerRadius: 0),
                              at: SIMD3(x, bodyBottom + bodyHeight / 2, front - setBack - depth / 2), color: color, roughness: rough, metallic: metallic))
            parts.append(part("\(name)TopBevel", .box(size: SIMD3(across, bar, depth), cornerRadius: 0),
                              at: SIMD3(x, topBevelMiddle.y, topBevelMiddle.z) - upTop * (setBack + depth / 2), rotation: upFront,
                              color: color, roughness: rough, metallic: metallic))
            parts.append(part("\(name)BottomBevel", .box(size: SIMD3(across, bar, depth), cornerRadius: 0),
                              at: SIMD3(x, bottomBevelMiddle.y, bottomBevelMiddle.z) - downBottom * (setBack + depth / 2), rotation: downFront,
                              color: color, roughness: rough, metallic: metallic))
        }

        // The green light near the top of the strip, just below the top bevel.
        parts.append(part("statusLight", .cylinder(radius: 0.002, height: 0.0008),
                          at: SIMD3((stripLeft + stripRight) / 2, bodyTop - bevel - 0.008, front - 0.0001), rotation: facingFront,
                          color: SenseColor.light, roughness: 0.3))
        // The black pull handle on the top bevel of the main panel, a little right of centre, and its key lock.
        let handleX: Float = 0.025
        let handleWidth: Float = 0.116
        parts.append(part("handle", .roundedPrism(size: SIMD3(handleWidth, 0.030, 0.0012), cornerRadius: 0.010, edgeRadius: 0, frontHole: .zero),
                          at: SIMD3(handleX, topBevelMiddle.y, topBevelMiddle.z) + upTop * 0.0004, rotation: upFront,
                          color: SenseColor.dark, roughness: 0.5))
        parts.append(part("lock", .cylinder(radius: 0.0065, height: 0.002),
                          at: SIMD3(handleX - handleWidth / 2 + 0.0075, topBevelMiddle.y, topBevelMiddle.z) + upTop * 0.0010, rotation: diamond,
                          color: SenseColor.flange, roughness: 0.35, metallic: 0.9))

        // The sampling head: the ring with its six screws, the stem, the cap, and the dark gap under the cap's rim.
        parts.append(part("headFlange", .cylinder(radius: flangeRadius, height: flangeHeight),
                          at: SIMD3(headX, bodyTop + flangeHeight / 2, headZ), color: SenseColor.flange, roughness: 0.4, metallic: 0.9))
        for index in 0..<6 {
            let angle = (Float(index) + 0.5) * .pi / 3
            parts.append(part("flangeScrew\(index)", .cylinder(radius: 0.0022, height: 0.001),
                              at: SIMD3(headX + 0.043 * cos(angle), bodyTop + flangeHeight + 0.0005, headZ + 0.043 * sin(angle)),
                              color: SenseColor.screw, roughness: 0.4, metallic: 0.9))
        }
        parts.append(part("samplingHead", .cylinder(radius: stemRadius, height: stemTop - bodyTop),
                          at: SIMD3(headX, (bodyTop + stemTop) / 2, headZ), color: SenseColor.head, roughness: 0.8))
        // A round slab along its own Z, turned so that Z is up: a cylinder with a slightly rounded top (and rim) edge.
        // Its outline is a rounded square whose corners are a hair under half its side, so the outline is round.
        parts.append(part("headCap", .roundedPrism(size: SIMD3(2 * capRadius, 2 * capRadius, capHeight), cornerRadius: capRadius - 0.0005,
                                                   edgeRadius: 0.005, frontHole: .zero),
                          at: SIMD3(headX, capBottom + capHeight / 2, headZ), rotation: zUp,
                          color: SenseColor.head, roughness: 0.8, isIntake: true))
        parts.append(part("capUnderside", .cylinder(radius: capRadius - 0.007, height: 0.001),
                          at: SIMD3(headX, capBottom, headZ), color: SenseColor.dark, roughness: 0.9))

        // The back block, its top back edge bevelled the same way as the front, and the power cable's plug.
        let blockShapeBack = back + blockBevel
        parts.append(part("backBlock", .box(size: SIMD3(blockWidth, blockTop - bodyBottom, bodyBack + 0.002 - blockShapeBack), cornerRadius: 0),
                          at: SIMD3(0, (bodyBottom + blockTop) / 2, (bodyBack + 0.002 + blockShapeBack) / 2), color: SenseColor.backBlock, roughness: paint))
        parts.append(part("backLowerBlock", .box(size: SIMD3(blockWidth, blockTop - blockBevel - bodyBottom, blockBevel), cornerRadius: 0),
                          at: SIMD3(0, (bodyBottom + blockTop - blockBevel) / 2, back + blockBevel / 2), color: SenseColor.backBlock, roughness: paint))
        parts.append(part("backBevelBlock", .box(size: SIMD3(blockWidth, blockBevel * sqrt(2), blockBevel * sqrt(2)), cornerRadius: 0),
                          at: SIMD3(0, blockTop - blockBevel, back + blockBevel), rotation: diamond, color: SenseColor.backBlock, roughness: paint))
        parts.append(part("powerCable", .box(size: SIMD3(0.020, 0.014, 0.004), cornerRadius: 0.001),
                          at: SIMD3(0.060, bodyBottom + 0.040, back + 0.002), color: SenseColor.dark, roughness: 0.7))

        for (index, corner) in [SIMD2<Float>(-1, -1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(1, 1)].enumerated() {
            parts.append(part("foot\(index)", .cylinder(radius: 0.006, height: footHeight),
                              at: SIMD3(corner.x * 0.150, footHeight / 2, (plinthFront + plinthBack) / 2 + corner.y * 0.100), color: SenseColor.rubber, roughness: 0.9))
        }

        let bounds = boundingBox(of: parts)
        return SamplerModelDescription(
            kind: .aerosolSense,
            displayName: "Thermo Fisher AerosolSense",
            parts: parts,
            // A person aims at the cap from above (the iPad is held higher than a unit on a table or the floor), so the
            // aim lands on the middle of the cap's top, and the drawing puts that point on it.
            intakePoint: SIMD3(headX, overall.y, headZ),
            boundingSize: bounds.max - bounds.min,
            aimHint: "Aim at the round white cap on top. That's the air intake."
        )
    }
}
