import Foundation
import simd

// Thermo Fisher AerosolSense: a brushed stainless box on small feet, wider than tall, with no
// visible fan. One white inlet stack stands on top toward the back; its cap sits on a dark gap,
// the intake slot. The front has a narrow left panel, a dark control strip with one status light,
// and a lower compartment door with a round key lock (maker's photos and workflow figure, lab
// cartridge SOP). Sources and estimates are listed in sampler-research.md. No lettering or logo.
extension SamplerCatalog {
    /// Reseller listing, overall width, height, depth. The height is read as including the feet
    /// and the stack, because the maker's photos show a box clearly wider than it is tall.
    static let aerosolSenseOverallSize = SIMD3<Float>(0.356, 0.368, 0.330)

    private enum SenseColor {
        static let steel = "#B7B9BA"
        static let white = "#F1F0EC"
        static let panel = "#2A2A2D"
        static let seam = "#7A7D80"
        static let rubber = "#1C1C1E"
        static let statusLight = "#3FA34D"
    }

    private enum SenseStack {
        static let z: Float = -0.06
        static let collarHeight: Float = 0.010
        static let tubeHeight: Float = 0.060
        static let gapHeight: Float = 0.008
        static let capHeight: Float = 0.014
        static var total: Float { collarHeight + tubeHeight + gapHeight + capHeight }
    }

    static var aerosolSense: SamplerModelDescription {
        let overall = aerosolSenseOverallSize
        let footHeight: Float = 0.012
        let bodyHeight = overall.y - footHeight - SenseStack.total
        let bodyTop = footHeight + bodyHeight
        // The steel box is a little shallower than the listing so the lock and back socket,
        // which stand proud of it, bring the whole unit to the listed depth.
        let bodyDepth = overall.z - 0.0016
        let front = bodyDepth / 2
        let steel: Float = 0.4

        var parts: [SamplerPart] = [
            part("body", .box(size: SIMD3(overall.x, bodyHeight, bodyDepth), cornerRadius: 0.010),
                 at: SIMD3(0, footHeight + bodyHeight / 2, 0), color: SenseColor.steel, roughness: steel, metallic: 0.9),
        ]
        for (index, corner) in [SIMD2<Float>(-1, -1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(1, 1)].enumerated() {
            parts.append(part("foot\(index)", .cylinder(radius: 0.011, height: footHeight),
                              at: SIMD3(corner.x * 0.150, footHeight / 2, corner.y * 0.135), color: SenseColor.rubber, roughness: 0.9))
        }

        // Stack, bottom to top. The dark gap under the cap is the intake slot.
        var y = bodyTop
        parts.append(part("stackCollar", .cylinder(radius: 0.050, height: SenseStack.collarHeight),
                          at: SIMD3(0, y + SenseStack.collarHeight / 2, SenseStack.z), color: SenseColor.steel, roughness: steel, metallic: 0.9))
        y += SenseStack.collarHeight
        parts.append(part("stackTube", .cylinder(radius: 0.034, height: SenseStack.tubeHeight),
                          at: SIMD3(0, y + SenseStack.tubeHeight / 2, SenseStack.z), color: SenseColor.white, roughness: 0.5))
        y += SenseStack.tubeHeight
        let gapCenter = y + SenseStack.gapHeight / 2
        parts.append(part("intakeSlot", .cylinder(radius: 0.031, height: SenseStack.gapHeight),
                          at: SIMD3(0, gapCenter, SenseStack.z), color: SenseColor.panel, roughness: 0.9, isIntake: true))
        y += SenseStack.gapHeight
        parts.append(part("stackCap", .cylinder(radius: 0.042, height: SenseStack.capHeight),
                          at: SIMD3(0, y + SenseStack.capHeight / 2, SenseStack.z), color: SenseColor.white, roughness: 0.5))

        // Front details stand a fraction of a millimeter proud of the steel so they never z-fight.
        let leftPanelX = -overall.x / 2 + 0.048
        let panelY = bodyTop - 0.040
        parts += [
            seamBar("seamLeftPanel", center: SIMD2(leftPanelX, footHeight + bodyHeight / 2), size: SIMD2(0.0015, bodyHeight - 0.030), front: front),
            seamBar("seamTopEdge", center: SIMD2(0.024, bodyTop - 0.014), size: SIMD2(overall.x - 0.048 - 0.030, 0.0015), front: front),
            part("controlPanel", .box(size: SIMD3(0.100, 0.028, 0.002), cornerRadius: 0.003),
                 at: SIMD3(-0.070, panelY, front - 0.0006), color: SenseColor.panel, roughness: 0.3),
            part("statusLight", .box(size: SIMD3(0.008, 0.008, 0.002), cornerRadius: 0.002),
                 at: SIMD3(-0.107, panelY, front - 0.0003), color: SenseColor.statusLight, roughness: 0.2),
            part("displayWindow", .box(size: SIMD3(0.050, 0.014, 0.002), cornerRadius: 0.002),
                 at: SIMD3(-0.060, panelY, front - 0.0003), color: SenseColor.rubber, roughness: 0.1),
        ]
        // Lower compartment door outline, and its key lock near the right edge.
        let door = (minX: leftPanelX + 0.020, maxX: overall.x / 2 - 0.030, minY: footHeight + 0.030, maxY: footHeight + 0.175)
        let doorCenter = SIMD2((door.minX + door.maxX) / 2, (door.minY + door.maxY) / 2)
        let doorSize = SIMD2(door.maxX - door.minX, door.maxY - door.minY)
        parts += [
            seamBar("seamDoorTop", center: SIMD2(doorCenter.x, door.maxY), size: SIMD2(doorSize.x, 0.0015), front: front),
            seamBar("seamDoorBottom", center: SIMD2(doorCenter.x, door.minY), size: SIMD2(doorSize.x, 0.0015), front: front),
            seamBar("seamDoorLeft", center: SIMD2(door.minX, doorCenter.y), size: SIMD2(0.0015, doorSize.y), front: front),
            seamBar("seamDoorRight", center: SIMD2(door.maxX, doorCenter.y), size: SIMD2(0.0015, doorSize.y), front: front),
            part("doorLock", .cylinder(radius: 0.007, height: 0.002),
                 at: SIMD3(door.maxX - 0.020, door.maxY - 0.025, front - 0.0004), rotation: facingFront,
                 color: SenseColor.steel, roughness: 0.2, metallic: 1),
            part("doorKeyway", .box(size: SIMD3(0.0012, 0.007, 0.001), cornerRadius: 0),
                 at: SIMD3(door.maxX - 0.020, door.maxY - 0.025, front + 0.0006), color: SenseColor.rubber, roughness: 0.9),
            part("powerSocket", .box(size: SIMD3(0.028, 0.022, 0.002), cornerRadius: 0.002),
                 at: SIMD3(0.110, footHeight + 0.045, -front + 0.0006), color: SenseColor.rubber, roughness: 0.6),
        ]

        let bounds = boundingBox(of: parts)
        return SamplerModelDescription(
            kind: .aerosolSense,
            displayName: "Thermo Fisher AerosolSense",
            parts: parts,
            intakePoint: SIMD3(0, gapCenter, SenseStack.z),
            boundingSize: bounds.max - bounds.min,
            aimHint: "Aim at the white stack on top. That is the air intake."
        )
    }

    /// A thin dark line on the front face, for panel and door seams.
    private static func seamBar(_ name: String, center: SIMD2<Float>, size: SIMD2<Float>, front: Float) -> SamplerPart {
        part(name, .box(size: SIMD3(size.x, size.y, 0.001), cornerRadius: 0),
             at: SIMD3(center.x, center.y, front + 0.0001), color: SenseColor.seam, roughness: 0.6)
    }
}
