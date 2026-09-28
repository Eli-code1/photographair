import Foundation
import simd

// Thermo Fisher AerosolSense, as the owner's photos show the lab's units: a low, wide, brushed
// grey box with softly rounded edges (the owner confirmed the grey), read as a lower body and a slightly smaller lid with a
// seam at about 60 percent of the height; a wide shallow black slot centered on the front of the
// lid; and a white sampling head standing on top toward the back, a short cylinder with a wider
// thin cap like a mushroom. Small feet and the back power socket follow the maker's product photo
// (aerosolsense.png). Sources and estimates are listed in sampler-research.md. No lettering or logo.
extension SamplerCatalog {
    /// Reseller listing, overall width, height, depth, read as including the feet and the head.
    static let aerosolSenseOverallSize = SIMD3<Float>(0.356, 0.368, 0.330)

    private enum SenseColor {
        /// Brushed stainless grey with a slight metallic finish, the owner's correction.
        static let shell = "#B7B9BA"
        static let lid = "#BCBEBF"
        static let seam = "#7A7D80"
        static let head = "#F7F7F5"
        static let slot = "#141416"
        static let rubber = "#3A3A3C"
    }

    static var aerosolSense: SamplerModelDescription {
        let overall = aerosolSenseOverallSize
        let footHeight: Float = 0.008
        let headRadius = overall.x * 0.25 / 2
        let headHeight = overall.x * 0.20
        let capRadius = headRadius * 1.4
        let capHeight: Float = 0.008
        let boxHeight = overall.y - footHeight - headHeight - capHeight
        let seamY = footHeight + boxHeight * 0.6
        let lowerHeight = seamY - footHeight
        let lidHeight = boxHeight - lowerHeight
        let lidInset: Float = 0.006
        // Slightly shallower than the listing so the back socket brings the unit to the listed depth.
        let depth = overall.z - 0.001
        let front = depth / 2
        let headZ: Float = -0.070
        let steel: Float = 0.4
        let boxTop = footHeight + boxHeight

        var parts: [SamplerPart] = [
            part("body", .box(size: SIMD3(overall.x, lowerHeight, depth), cornerRadius: 0.012),
                 at: SIMD3(0, footHeight + lowerHeight / 2, 0), color: SenseColor.shell, roughness: steel, metallic: 0.9),
            part("lid", .box(size: SIMD3(overall.x - 2 * lidInset, lidHeight, depth - 2 * lidInset), cornerRadius: 0.012),
                 at: SIMD3(0, seamY + lidHeight / 2, 0), color: SenseColor.lid, roughness: steel, metallic: 0.9),
            part("seam", .box(size: SIMD3(overall.x - 2 * lidInset - 0.002, 0.002, depth - 2 * lidInset - 0.002), cornerRadius: 0),
                 at: SIMD3(0, seamY + 0.001, 0), color: SenseColor.seam, roughness: 0.6),
            part("frontSlot", .box(size: SIMD3(overall.x * 0.35, boxHeight * 0.08, 0.002), cornerRadius: 0),
                 at: SIMD3(0, seamY + lidHeight * 0.55, front - lidInset + 0.0004), color: SenseColor.slot, roughness: 0.4),
            part("samplingHead", .cylinder(radius: headRadius, height: headHeight),
                 at: SIMD3(0, boxTop + headHeight / 2, headZ), color: SenseColor.head, roughness: 0.6),
            part("headCap", .cylinder(radius: capRadius, height: capHeight),
                 at: SIMD3(0, boxTop + headHeight + capHeight / 2, headZ), color: SenseColor.head, roughness: 0.6, isIntake: true),
            part("powerSocket", .box(size: SIMD3(0.028, 0.022, 0.002), cornerRadius: 0),
                 at: SIMD3(0.110, footHeight + 0.045, -front), color: SenseColor.slot, roughness: 0.6),
        ]
        for (index, corner) in [SIMD2<Float>(-1, -1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(1, 1)].enumerated() {
            parts.append(part("foot\(index)", .cylinder(radius: 0.010, height: footHeight),
                              at: SIMD3(corner.x * 0.150, footHeight / 2, corner.y * 0.135), color: SenseColor.rubber, roughness: 0.9))
        }

        let bounds = boundingBox(of: parts)
        return SamplerModelDescription(
            kind: .aerosolSense,
            displayName: "Thermo Fisher AerosolSense",
            parts: parts,
            intakePoint: SIMD3(0, overall.y, headZ),
            boundingSize: bounds.max - bounds.min,
            aimHint: "Aim at the white stack on top. That is the air intake."
        )
    }
}
