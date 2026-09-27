import Foundation
import simd

// InBio Apollo: a small, heavily rounded off-white cube. The front is one big round opening with a
// thin ring-and-spoke grille over a dark navy fan, and a flat filter cassette hangs from a slot on
// top in front of it. The back has a smaller round exhaust with the DC jack below it, and two long
// rubber feet run front to back underneath (owner's fan replacement photos). Sources and estimates
// are listed in the sampler research notes (sampler-research.md). No lettering and no maker's logo.
extension SamplerCatalog {
    /// Owner's caliper measurements, width, height, depth. The height includes the rubber feet.
    /// Change the size here only.
    static let apolloBodySize = SIMD3<Float>(0.1105, 0.119, 0.0635)

    static let apolloFanBladeCount = 7
    static let apolloGrilleRingCount = 4
    static let apolloGrilleSpokeCount = 8
    static let apolloExhaustSpokeCount = 6

    /// Owner's CAD cassette is 98.4 x 130.4 x 4.76 mm, which does not fit this body; its
    /// proportions are kept and it is scaled to cover the fan opening.
    static let apolloCassetteSize = SIMD2<Float>(0.0755, 0.100)

    private enum ApolloColor {
        static let body = "#E7E4DD"
        static let navy = "#232C42"
        /// Darker than the fan so the blades read against the shadowed opening.
        static let opening = "#0E1119"
        static let cassetteRib = "#D9D6CE"
        static let rubber = "#1C1C1E"
        static let accent = "#E2542F"
        static let statusLight = "#3FA34D"
    }

    static var apollo: SamplerModelDescription {
        let size = apolloBodySize
        let front = size.z / 2
        let footHeight: Float = 0.003
        let bodyBottom: Float = 0.002
        let fanCenter = SIMD2<Float>(0, 0.062)
        let openingRadius: Float = 0.038
        let plastic: Float = 0.35

        var parts: [SamplerPart] = [
            part("body", .box(size: SIMD3(size.x, size.y - bodyBottom, size.z), cornerRadius: 0.018),
                 at: SIMD3(0, (size.y + bodyBottom) / 2, 0), color: ApolloColor.body, roughness: plastic, estimated: false),
            part("footLeft", .box(size: SIMD3(0.008, footHeight, 0.050), cornerRadius: 0.001),
                 at: SIMD3(-0.040, footHeight / 2, 0), color: ApolloColor.rubber, roughness: 0.9),
            part("footRight", .box(size: SIMD3(0.008, footHeight, 0.050), cornerRadius: 0.001),
                 at: SIMD3(0.040, footHeight / 2, 0), color: ApolloColor.rubber, roughness: 0.9),
            // Layers in front of the flat face step forward a fraction of a millimeter each, so
            // none of them z-fights with the one behind.
            part("fanOpening", .cylinder(radius: openingRadius, height: 0.002),
                 at: SIMD3(fanCenter.x, fanCenter.y, front - 0.0008), rotation: facingFront,
                 color: ApolloColor.opening, roughness: 0.9, isIntake: true),
            part("fanHub", .cylinder(radius: 0.011, height: 0.001),
                 at: SIMD3(fanCenter.x, fanCenter.y, front + 0.0004), rotation: facingFront,
                 color: ApolloColor.navy, roughness: 0.45),
        ]
        parts += apolloFanBlades(center: fanCenter, z: front + 0.0004)
        parts += apolloGrille(center: fanCenter, outerRadius: openingRadius, z: front + 0.0009)
        parts += apolloCassette(front: front)
        parts += [
            part("statusLight", .cylinder(radius: 0.0018, height: 0.0008),
                 at: SIMD3(-0.034, 0.022, front + 0.0002), rotation: facingFront,
                 color: ApolloColor.statusLight, roughness: 0.2),
            part("accentDot", .cylinder(radius: 0.0022, height: 0.0008),
                 at: SIMD3(0.034, 0.022, front + 0.0002), rotation: facingFront,
                 color: ApolloColor.accent, roughness: 0.4),
            part("exhaustOpening", .cylinder(radius: 0.034, height: 0.002),
                 at: SIMD3(fanCenter.x, fanCenter.y, -front + 0.0008), rotation: facingBackFromY,
                 color: ApolloColor.opening, roughness: 0.9),
            part("dcJack", .cylinder(radius: 0.0035, height: 0.001),
                 at: SIMD3(0, 0.022, -front - 0.0003), rotation: facingBackFromY,
                 color: ApolloColor.rubber, roughness: 0.5),
        ]
        for index in 0..<apolloExhaustSpokeCount {
            let angle = Float(index) * 2 * .pi / Float(apolloExhaustSpokeCount)
            parts.append(radialBar("exhaustSpoke\(index)", center: fanCenter, angle: angle, from: 0, to: 0.0335,
                                   width: 0.0016, thickness: 0.0006, z: -front - 0.0005, color: ApolloColor.body, roughness: plastic))
        }

        let bounds = boundingBox(of: parts)
        return SamplerModelDescription(
            kind: .apollo,
            displayName: "InBio Apollo",
            parts: parts,
            intakePoint: SIMD3(fanCenter.x, fanCenter.y, front),
            boundingSize: bounds.max - bounds.min,
            aimHint: "Aim at the round grille on the front. That is the air intake."
        )
    }

    /// Each blade is two flat segments, the outer one swept further round, so the set reads as a
    /// curved fan from the front.
    private static func apolloFanBlades(center: SIMD2<Float>, z: Float) -> [SamplerPart] {
        var blades: [SamplerPart] = []
        for index in 0..<apolloFanBladeCount {
            let angle = Float(index) * 2 * .pi / Float(apolloFanBladeCount)
            let segments: [(from: Float, to: Float, width: Float, sweep: Float, skew: Float)] = [
                (0.010, 0.024, 0.010, 0, 0.45),
                (0.023, 0.036, 0.012, 0.32, 0.75),
            ]
            for (segment, spec) in segments.enumerated() {
                let middle = (spec.from + spec.to) / 2
                let direction = angle + spec.sweep
                let position = center + middle * SIMD2(cos(direction), sin(direction))
                blades.append(part(
                    "fanBlade\(index)_\(segment)",
                    .box(size: SIMD3(spec.to - spec.from, spec.width, 0.0004), cornerRadius: 0),
                    at: SIMD3(position.x, position.y, z),
                    rotation: simd_quatf(angle: direction + spec.skew, axis: SIMD3(0, 0, 1)),
                    color: ApolloColor.navy, roughness: 0.45
                ))
            }
        }
        return blades
    }

    private static func apolloGrille(center: SIMD2<Float>, outerRadius: Float, z: Float) -> [SamplerPart] {
        var grille: [SamplerPart] = []
        let ringWidth: Float = 0.0014
        let innermost: Float = 0.014
        let step = (outerRadius - 0.003 - innermost) / Float(max(apolloGrilleRingCount - 1, 1))
        for index in 0..<apolloGrilleRingCount {
            let radius = innermost + Float(index) * step
            grille.append(part(
                "grilleRing\(index)", .ring(innerRadius: radius - ringWidth / 2, outerRadius: radius + ringWidth / 2, thickness: 0.0006),
                at: SIMD3(center.x, center.y, z), color: ApolloColor.body, roughness: 0.35
            ))
        }
        grille.append(part(
            "grilleRim", .ring(innerRadius: outerRadius - 0.0018, outerRadius: outerRadius + 0.0008, thickness: 0.0006),
            at: SIMD3(center.x, center.y, z), color: ApolloColor.body, roughness: 0.35
        ))
        for index in 0..<apolloGrilleSpokeCount {
            let angle = Float(index) * 2 * .pi / Float(apolloGrilleSpokeCount) + .pi / 8
            grille.append(radialBar("grilleSpoke\(index)", center: center, angle: angle, from: 0.011, to: outerRadius - 0.001,
                                    width: 0.0014, thickness: 0.0006, z: z, color: ApolloColor.body, roughness: 0.35))
        }
        return grille
    }

    /// The flat paddle: flat top with two tabs, a half-round bottom, an X rib, hanging just in
    /// front of the grille from a flap that goes back into a slot on top.
    private static func apolloCassette(front: Float) -> [SamplerPart] {
        let size = apolloCassetteSize
        let border: Float = 0.0045
        let thickness: Float = 0.0025
        let top: Float = 0.117
        let z = front + 0.0015 + thickness / 2
        let arcCenter = SIMD2<Float>(0, top - size.y + size.x / 2)
        let innerHalfWidth = size.x / 2 - border
        let innerTop = top - border

        var parts = [
            part("cassette", .paddle(width: size.x, height: size.y, thickness: thickness, border: border),
                 at: SIMD3(0, top - size.y / 2, z), color: ApolloColor.navy, roughness: 0.5),
            part("cassetteFlap", .box(size: SIMD3(0.050, 0.003, front + 0.004 - 0.008), cornerRadius: 0.001),
                 at: SIMD3(0, 0.1205, (front + 0.004 + 0.008) / 2), color: ApolloColor.navy, roughness: 0.5),
            part("topSlot", .box(size: SIMD3(0.080, 0.0006, 0.003), cornerRadius: 0),
                 at: SIMD3(0, 0.1192, 0.008), color: ApolloColor.opening, roughness: 0.9),
        ]
        for (index, side) in [Float(-1), 1].enumerated() {
            parts.append(part("cassetteTab\(index)", .box(size: SIMD3(0.010, 0.006, thickness), cornerRadius: 0.001),
                              at: SIMD3(side * 0.024, top + 0.003, z), color: ApolloColor.navy, roughness: 0.5))
            // From an inner top corner through the center of the round bottom, out to the band.
            let start = SIMD2<Float>(side * innerHalfWidth, innerTop)
            let direction = simd_normalize(arcCenter - start)
            let end = arcCenter + direction * (size.x / 2 - border)
            let middle = (start + end) / 2
            parts.append(part(
                "cassetteRib\(index)", .box(size: SIMD3(simd_length(end - start), 0.0028, 0.002), cornerRadius: 0),
                at: SIMD3(middle.x, middle.y, z), rotation: simd_quatf(angle: atan2(direction.y, direction.x), axis: SIMD3(0, 0, 1)),
                color: ApolloColor.cassetteRib, roughness: 0.5
            ))
        }
        return parts
    }

    /// A thin bar in the XY plane from radius `from` to `to` along `angle` around `center`.
    static func radialBar(_ name: String, center: SIMD2<Float>, angle: Float, from: Float, to: Float, width: Float, thickness: Float, z: Float, color: String, roughness: Float) -> SamplerPart {
        let middle = center + (from + to) / 2 * SIMD2(cos(angle), sin(angle))
        return part(name, .box(size: SIMD3(to - from, width, thickness), cornerRadius: 0),
                    at: SIMD3(middle.x, middle.y, z), rotation: simd_quatf(angle: angle, axis: SIMD3(0, 0, 1)),
                    color: color, roughness: roughness)
    }
}
