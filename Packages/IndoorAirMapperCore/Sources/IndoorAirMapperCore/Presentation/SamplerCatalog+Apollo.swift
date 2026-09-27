import Foundation
import simd

// InBio Apollo, as the owner's photos and the Lungfish Air Sampling manual show it in use:
// - a plain matte white rounded-square shell standing on its flat bottom, two halves with a thin
//   seam around the middle of the depth (fan replacement SOP, step 15 photo);
// - a large round opening, a little above the middle, with the face dishing in toward it and a
//   one-piece navy swirl grille: a solid hub with a small blue light, about 28 curved slats
//   (manual kit overview and setup drawings, SOP step 2, 10, and 17 photos);
// - a small silver power jack centered below the opening (SOP step 2 photo);
// - a flat translucent collection strip standing up out of a slot on top (owner's photos);
// - two tall narrow slots and a plain label on the back (owner's photos).
// No lettering and no maker's logo.
extension SamplerCatalog {
    /// Owner's caliper measurements, width, height, depth. Change the size here only.
    static let apolloBodySize = SIMD3<Float>(0.1105, 0.119, 0.0635)
    static let apolloSlatCount = 28

    private enum ApolloColor {
        static let shell = "#EEECE7"
        static let seam = "#C9C5BD"
        static let navy = "#232C42"
        static let cavity = "#0E1119"
        static let hubLight = "#3B82F6"
        static let silver = "#D2D4D6"
        static let jackHole = "#1C1C1E"
        static let strip = "#F4F4F2"
        static let slot = "#2E2E30"
        static let label = "#F8F8F6"
    }

    static var apollo: SamplerModelDescription {
        let size = apolloBodySize
        let front = size.z / 2
        let matte: Float = 0.6
        let openingCenter = SIMD2<Float>(0, 0.064)
        let bevelOuter: Float = 0.0448
        let grilleRadius: Float = 0.0415
        let bevelDepth: Float = 0.004
        let grilleZ = front - bevelDepth - 0.00075
        let stripX: Float = -0.008
        let stripZ: Float = 0.006
        let stripRise: Float = 0.035

        let parts: [SamplerPart] = [
            // The face is open inside the bevel; the offset is from the body center, which sits at half height.
            part("body", .roundedPrism(size: size, cornerRadius: size.x / 5, edgeRadius: 0.010, frontHole: SIMD3(openingCenter.x, openingCenter.y - size.y / 2, bevelOuter)),
                 at: SIMD3(0, size.y / 2, 0), color: ApolloColor.shell, roughness: matte, estimated: false),
            // A hair larger than the shell, so only its outline shows: the seam between the halves.
            part("seam", .roundedPrism(size: SIMD3(size.x + 0.0006, size.y + 0.0006, 0.0008), cornerRadius: size.x / 5 + 0.0003, edgeRadius: 0, frontHole: .zero),
                 at: SIMD3(0, size.y / 2, -0.004), color: ApolloColor.seam, roughness: matte),
            part("faceBevel", .bevelRing(innerRadius: grilleRadius, outerRadius: bevelOuter, depth: bevelDepth),
                 at: SIMD3(openingCenter.x, openingCenter.y, front - bevelDepth / 2 + 0.0002), color: ApolloColor.shell, roughness: matte),
            part("cavity", .cylinder(radius: grilleRadius, height: 0.002),
                 at: SIMD3(openingCenter.x, openingCenter.y, grilleZ - 0.004), rotation: facingFront, color: ApolloColor.cavity, roughness: 0.9),
            part("grille", .swirlGrille(hubRadius: 0.0125, outerRadius: grilleRadius, slatCount: apolloSlatCount, sweepRadians: -0.9, thickness: 0.0015),
                 at: SIMD3(openingCenter.x, openingCenter.y, grilleZ), color: ApolloColor.navy, roughness: 0.5, isIntake: true),
            part("hubLight", .cylinder(radius: 0.002, height: 0.0006),
                 at: SIMD3(openingCenter.x, openingCenter.y, grilleZ + 0.001), rotation: facingFront, color: ApolloColor.hubLight, roughness: 0.2),
            part("powerJack", .cylinder(radius: 0.0035, height: 0.0012),
                 at: SIMD3(0, 0.014, front + 0.0003), rotation: facingFront, color: ApolloColor.silver, roughness: 0.3, metallic: 0.3),
            part("powerJackHole", .cylinder(radius: 0.0014, height: 0.0006),
                 at: SIMD3(0, 0.014, front + 0.0008), rotation: facingFront, color: ApolloColor.jackHole, roughness: 0.9),
            part("topSlot", .box(size: SIMD3(0.028, 0.0006, 0.0035), cornerRadius: 0),
                 at: SIMD3(stripX, size.y + 0.0001, stripZ), color: ApolloColor.slot, roughness: 0.9),
            // Reaches 5 mm into the slot, so it reads as seated rather than floating.
            part("collectionStrip", .box(size: SIMD3(0.020, stripRise + 0.005, 0.0012), cornerRadius: 0),
                 at: SIMD3(stripX, size.y + (stripRise - 0.005) / 2, stripZ), color: ApolloColor.strip, roughness: 0.3, opacity: 0.8),
            part("backSlotLeft", .box(size: SIMD3(0.004, 0.050, 0.0008), cornerRadius: 0),
                 at: SIMD3(-0.024, 0.062, -front - 0.0002), color: ApolloColor.slot, roughness: 0.9),
            part("backSlotRight", .box(size: SIMD3(0.004, 0.050, 0.0008), cornerRadius: 0),
                 at: SIMD3(0.024, 0.062, -front - 0.0002), color: ApolloColor.slot, roughness: 0.9),
            part("backLabel", .box(size: SIMD3(0.026, 0.034, 0.0006), cornerRadius: 0),
                 at: SIMD3(0, 0.062, -front - 0.0002), color: ApolloColor.label, roughness: 0.7),
        ]

        let bounds = boundingBox(of: parts)
        return SamplerModelDescription(
            kind: .apollo,
            displayName: "InBio Apollo",
            parts: parts,
            intakePoint: SIMD3(openingCenter.x, openingCenter.y, grilleZ),
            boundingSize: bounds.max - bounds.min,
            aimHint: "Aim at the round grille on the front. That is the air intake."
        )
    }
}
