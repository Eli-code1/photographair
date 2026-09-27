import Foundation
import simd

// InBio Apollo: a rounded cube dominated by one round fan grille on the front, with a flat
// filter paddle slotted in from the top. Sources and estimates are listed in the sampler
// research notes (sampler-research.md).
extension SamplerCatalog {
    /// Owner's caliper measurements of the body: width, height, depth. Change the size here only.
    static let apolloBodySize = SIMD3<Float>(0.1105, 0.119, 0.0635)

    /// Owner's CAD part for the filter holder (98.4 x 130.4 x 4.76 mm). It is taller than the
    /// body, so it sticks up out of the top slot; how far is an estimate.
    static let apolloCartridgeSize = SIMD3<Float>(0.0984, 0.1304, 0.00476)
    static let apolloCartridgeProtrusion: Float = 0.012

    static var apollo: SamplerModelDescription {
        let body = apolloBodySize
        let halfDepth = body.z / 2
        let grilleCenterY = body.y / 2
        let grilleRadius: Float = 0.043
        let cartridgeTop = body.y + apolloCartridgeProtrusion
        // Just behind the grille, in front of the fan, as the manual shows the holder sitting.
        let cartridgeZ: Float = 0.02

        let parts = [
            SamplerPart(
                name: "body",
                shape: .box(size: body, cornerRadius: 0.012),
                position: SIMD3(0, body.y / 2, 0),
                colorHex: "#E7E4DD",
                dimensionsAreEstimated: false
            ),
            // Proud of the front face by half a millimeter so it never z-fights with the body.
            SamplerPart(
                name: "grille",
                shape: .cylinder(radius: grilleRadius, height: 0.006),
                position: SIMD3(0, grilleCenterY, halfDepth - 0.0025),
                rotationAxis: facingFrontAxis,
                rotationRadians: facingFrontRadians,
                colorHex: "#232C42",
                isIntake: true,
                dimensionsAreEstimated: true
            ),
            SamplerPart(
                name: "fanHub",
                shape: .cylinder(radius: 0.012, height: 0.003),
                position: SIMD3(0, grilleCenterY, halfDepth - 0.0008),
                rotationAxis: facingFrontAxis,
                rotationRadians: facingFrontRadians,
                colorHex: "#E7E4DD",
                dimensionsAreEstimated: true
            ),
            SamplerPart(
                name: "cartridge",
                shape: .box(size: apolloCartridgeSize, cornerRadius: 0.002),
                position: SIMD3(0, cartridgeTop - apolloCartridgeSize.y / 2, cartridgeZ),
                colorHex: "#D9D6CE",
                dimensionsAreEstimated: false
            ),
            // The dark top edge is what shows above the body, so the slotted holder reads at a glance.
            SamplerPart(
                name: "cartridgeRim",
                shape: .box(size: SIMD3(apolloCartridgeSize.x, 0.004, 0.006), cornerRadius: 0.001),
                position: SIMD3(0, cartridgeTop - 0.002, cartridgeZ),
                colorHex: "#232C42",
                dimensionsAreEstimated: true
            ),
            SamplerPart(
                name: "logo",
                shape: .cylinder(radius: 0.004, height: 0.001),
                position: SIMD3(0.035, 0.009, halfDepth + 0.0003),
                rotationAxis: facingFrontAxis,
                rotationRadians: facingFrontRadians,
                colorHex: "#E2542F",
                dimensionsAreEstimated: true
            ),
        ]

        return SamplerModelDescription(
            kind: .apollo,
            displayName: "InBio Apollo",
            parts: parts,
            intakePoint: SIMD3(0, grilleCenterY, halfDepth),
            boundingSize: SIMD3(body.x, cartridgeTop, body.z),
            facts: [
                SamplerFact(label: "Maker", value: "InBio", source: .manufacturer),
                SamplerFact(
                    label: "Body size",
                    value: "\(centimeters(body.x)) wide, \(centimeters(body.y)) tall, \(centimeters(body.z)) deep",
                    source: .ownerMeasurement
                ),
                SamplerFact(
                    label: "Height with cartridge",
                    value: "About \(centimeters(cartridgeTop)). The filter holder sticks up above the body.",
                    source: .estimate
                ),
                SamplerFact(
                    label: "Filter holder",
                    value: "Flat paddle, \(centimeters(apolloCartridgeSize.x)) by \(centimeters(apolloCartridgeSize.y))",
                    source: .ownerMeasurement
                ),
                SamplerFact(label: "Air intake", value: "Round fan grille on the front", source: .manufacturer),
                SamplerFact(label: "Noise", value: "Under 40 decibels", source: .manufacturer),
                SamplerFact(label: "Power", value: "Plugs into a wall outlet", source: .manufacturer),
                SamplerFact(label: "Grille, logo, and corners", value: "Sized by eye from photos", source: .estimate),
            ],
            aimHint: "Aim at the round grille on the front. That is the air intake.",
            intakeDescription: "A fan behind the round front grille pulls room air through a flat filter held just inside the front. The filter holder slides in from the top.",
            placementDescription: "Set it on a table, shelf, or stand near an outlet, with the grille facing the room or the area being sampled."
        )
    }
}
