import Foundation
import simd

// Thermo Fisher AerosolSense: a plain stainless box with no visible fan, topped by one white
// intake stack set toward the back. Sources and estimates are listed in the sampler research
// notes (sampler-research.md).
extension SamplerCatalog {
    /// Reseller listing, overall width, height, depth. The height is read as including the stack,
    /// because the maker's photos show a box clearly wider than it is tall.
    static let aerosolSenseOverallSize = SIMD3<Float>(0.356, 0.368, 0.330)
    static let aerosolSenseStackRadius: Float = 0.04
    static let aerosolSenseStackHeight: Float = 0.09

    static var aerosolSense: SamplerModelDescription {
        let overall = aerosolSenseOverallSize
        let bodyHeight = overall.y - aerosolSenseStackHeight
        let halfDepth = overall.z / 2
        let stackZ: Float = -0.06
        let panelY = bodyHeight - 0.058
        let body = SIMD3<Float>(overall.x, bodyHeight, overall.z)

        let parts = [
            SamplerPart(
                name: "body",
                shape: .box(size: body, cornerRadius: 0.015),
                position: SIMD3(0, bodyHeight / 2, 0),
                colorHex: "#B7B9BA",
                dimensionsAreEstimated: true
            ),
            SamplerPart(
                name: "stackCollar",
                shape: .cylinder(radius: 0.055, height: 0.012),
                position: SIMD3(0, bodyHeight + 0.006, stackZ),
                colorHex: "#B7B9BA",
                dimensionsAreEstimated: true
            ),
            SamplerPart(
                name: "stack",
                shape: .cylinder(radius: aerosolSenseStackRadius, height: aerosolSenseStackHeight),
                position: SIMD3(0, bodyHeight + aerosolSenseStackHeight / 2, stackZ),
                colorHex: "#F1F0EC",
                isIntake: true,
                dimensionsAreEstimated: true
            ),
            // Front details sit up to half a millimeter proud of the body so they never z-fight with it.
            SamplerPart(
                name: "controlPanel",
                shape: .box(size: SIMD3(0.10, 0.06, 0.005), cornerRadius: 0.004),
                position: SIMD3(0, panelY, halfDepth - 0.002),
                colorHex: "#2A2A2D",
                dimensionsAreEstimated: true
            ),
            SamplerPart(
                name: "statusLight",
                shape: .box(size: SIMD3(0.012, 0.012, 0.002), cornerRadius: 0.002),
                position: SIMD3(0.03, panelY, halfDepth - 0.0002),
                colorHex: "#3FA34D",
                dimensionsAreEstimated: true
            ),
            SamplerPart(
                name: "door",
                shape: .box(size: SIMD3(0.30, 0.15, 0.004), cornerRadius: 0.006),
                position: SIMD3(0, 0.095, halfDepth - 0.0015),
                colorHex: "#B7B9BA",
                dimensionsAreEstimated: true
            ),
            SamplerPart(
                name: "doorLock",
                shape: .cylinder(radius: 0.007, height: 0.002),
                position: SIMD3(0.12, 0.14, halfDepth - 0.0002),
                rotationAxis: facingFrontAxis,
                rotationRadians: facingFrontRadians,
                colorHex: "#2A2A2D",
                dimensionsAreEstimated: true
            ),
        ]

        return SamplerModelDescription(
            kind: .aerosolSense,
            displayName: "Thermo Fisher AerosolSense",
            parts: parts,
            intakePoint: SIMD3(0, overall.y, stackZ),
            boundingSize: overall,
            facts: [
                SamplerFact(label: "Maker", value: "Thermo Fisher Scientific", source: .manufacturer),
                SamplerFact(
                    label: "Overall size",
                    value: "\(centimeters(overall.x)) wide, \(centimeters(overall.y)) tall, \(centimeters(overall.z)) deep",
                    source: .resellerListing
                ),
                SamplerFact(
                    label: "Body height",
                    value: "About \(centimeters(bodyHeight)), the overall height less the intake stack",
                    source: .estimate
                ),
                SamplerFact(
                    label: "Intake stack",
                    value: "About \(centimeters(aerosolSenseStackRadius * 2)) across and \(centimeters(aerosolSenseStackHeight)) tall",
                    source: .estimate
                ),
                SamplerFact(label: "Air intake", value: "White stack on top, toward the back", source: .manufacturer),
                SamplerFact(label: "Weight", value: "About 11.8 kg", source: .resellerListing),
                SamplerFact(label: "Power", value: "Plugs into a wall outlet", source: .resellerListing),
                SamplerFact(label: "Status", value: "Discontinued by the maker", source: .manufacturer),
                SamplerFact(label: "Panel, door, and corners", value: "Sized by eye from photos", source: .estimate),
            ],
            aimHint: "Aim at the white stack on top. That is the air intake.",
            intakeDescription: "Room air enters through the white stack on top. The sample collects on a foam insert inside a slim cartridge, which is changed through the locked front door.",
            placementDescription: "It sits upright on a table and plugs into a wall outlet. The status light on the front shows green, yellow, or red."
        )
    }
}
