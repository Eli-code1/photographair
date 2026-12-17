import Foundation
import simd

// Kitchen and bath appliances, screens, fireplaces, and stairs. Front details sit in the front
// few centimeters of the box: the body is shortened there so they never stick out.
extension FurnitureDesigner.Builder {
    /// Depth of the front band that holds doors, handles, and panels.
    private var frontBand: Float { min(0.03, size.z * 0.1) }
    private var bodyFront: Float { front - frontBand }

    private func body(_ material: FurnitureMaterial, top bodyTop: Float? = nil) -> FurniturePart {
        FurnitureDesigner.part("body", from: SIMD3(left, bottom, back), to: SIMD3(right, bodyTop ?? top, bodyFront), material, cornerRadius: min(0.015, size.min() * 0.05))
    }

    /// A vertical or horizontal bar handle standing proud of a door face.
    private func handle(_ name: String, x: Float, y: Float, length: Float, vertical: Bool) -> FurniturePart {
        let thin = min(0.012, size.min() * 0.05)
        let extent = vertical ? SIMD3<Float>(thin, length, 0) : SIMD3<Float>(length, thin, 0)
        let from = SIMD3<Float>(x - extent.x / 2, y - extent.y / 2, bodyFront + frontBand * 0.5)
        let to = SIMD3<Float>(x + extent.x / 2, y + extent.y / 2, front)
        return FurnitureDesigner.part(name, from: simd_max(from, -half), to: simd_min(to, half), .metal)
    }

    private func frontPanel(_ name: String, x0: Float, x1: Float, y0: Float, y1: Float, _ material: FurnitureMaterial) -> FurniturePart {
        FurnitureDesigner.part(name, from: SIMD3(x0, y0, bodyFront), to: SIMD3(x1, y1, bodyFront + frontBand * 0.5), material)
    }

    func refrigerator() -> FurnitureModel {
        let split = bottom + size.y * 0.65
        let gap = min(0.008, size.y * 0.01)
        let handleX = right - min(0.06, size.x * 0.12)
        return FurnitureModel(variant: "refrigerator", parts: [
            body(.appliance),
            frontPanel("doorLower", x0: left, x1: right, y0: bottom, y1: split - gap / 2, .appliance),
            frontPanel("doorUpper", x0: left, x1: right, y0: split + gap / 2, y1: top, .appliance),
            handle("handleLower", x: handleX, y: bottom + (split - bottom) * 0.6, length: (split - bottom) * 0.5, vertical: true),
            handle("handleUpper", x: handleX, y: split + (top - split) * 0.35, length: (top - split) * 0.45, vertical: true),
        ])
    }

    func oven(burners: Bool) -> FurnitureModel {
        let burnerHeight = burners ? min(0.01, size.y * 0.02) : 0
        let bodyTop = top - burnerHeight
        let doorTop = bottom + size.y * 0.75
        let margin = min(0.04, size.x * 0.08)
        var parts = [
            body(.appliance, top: bodyTop),
            frontPanel("door", x0: left + margin, x1: right - margin, y0: bottom + size.y * 0.08, y1: doorTop, .appliance),
            FurnitureDesigner.part("window", from: SIMD3(left + margin * 2, bottom + size.y * 0.2, bodyFront + frontBand * 0.5),
                                   to: SIMD3(right - margin * 2, doorTop - size.y * 0.12, bodyFront + frontBand * 0.6), .screen),
            handle("handle", x: 0, y: doorTop - size.y * 0.05, length: size.x * 0.6, vertical: false),
        ]
        if burners {
            let radius = min(size.x, size.z) * 0.12
            for (index, offset) in [SIMD2<Float>(-1, -1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(1, 1)].enumerated() {
                let center = SIMD3<Float>(offset.x * size.x * 0.22, bodyTop + burnerHeight / 2, offset.y * size.z * 0.2 - frontBand / 2)
                parts.append(FurnitureDesigner.cylinder("burner\(index)", center: center, radius: radius, height: burnerHeight, .dark))
            }
        }
        return FurnitureModel(variant: burners ? "stove" : "oven", parts: parts)
    }

    func dishwasher() -> FurnitureModel {
        let margin = min(0.02, size.x * 0.05)
        return FurnitureModel(variant: "dishwasher", parts: [
            body(.appliance),
            frontPanel("panel", x0: left + margin, x1: right - margin, y0: bottom + margin, y1: top - size.y * 0.12, .metal),
            handle("handle", x: 0, y: top - size.y * 0.07, length: size.x * 0.5, vertical: false),
        ])
    }

    func washer() -> FurnitureModel {
        let radius = min(size.x, size.y) * 0.3
        let depth = frontBand * 0.6
        return FurnitureModel(variant: "washer", parts: [
            body(.appliance),
            FurnitureDesigner.cylinder("door", center: SIMD3(0, bottom + size.y * 0.45, bodyFront + depth / 2), radius: radius, height: depth, .metal, facingFront: true),
            FurnitureDesigner.cylinder("doorGlass", center: SIMD3(0, bottom + size.y * 0.45, bodyFront + depth), radius: radius * 0.7, height: min(depth * 0.5, front - bodyFront - depth), .screen, facingFront: true),
            frontPanel("controls", x0: left + size.x * 0.1, x1: right - size.x * 0.1, y0: top - size.y * 0.12, y1: top - size.y * 0.04, .dark),
        ])
    }

    func sink() -> FurnitureModel {
        let faucetHeight = min(0.15, size.y * 0.2)
        let counterTop = top - faucetHeight
        let slab = min(0.04, size.y * 0.08)
        let basin = SIMD2<Float>(size.x * 0.6, size.z * 0.5)
        let basinDepth = min(0.15, (counterTop - bottom) * 0.4)
        let x0 = -basin.x / 2, x1 = basin.x / 2
        let z0 = -basin.y / 2 + size.z * 0.05, z1 = basin.y / 2 + size.z * 0.05
        let faucetRadius = min(0.015, size.min() * 0.04)
        let faucetZ = z0 - min(0.05, (z0 - back) * 0.5)
        return FurnitureModel(variant: "sink", parts: [
            FurnitureDesigner.part("cabinet", from: SIMD3(left, bottom, back), to: SIMD3(right, counterTop - slab, front), .wood),
            FurnitureDesigner.part("counterBack", from: SIMD3(left, counterTop - slab, back), to: SIMD3(right, counterTop, z0), .painted),
            FurnitureDesigner.part("counterFront", from: SIMD3(left, counterTop - slab, z1), to: SIMD3(right, counterTop, front), .painted),
            FurnitureDesigner.part("counterLeft", from: SIMD3(left, counterTop - slab, z0), to: SIMD3(x0, counterTop, z1), .painted),
            FurnitureDesigner.part("counterRight", from: SIMD3(x1, counterTop - slab, z0), to: SIMD3(right, counterTop, z1), .painted),
            FurnitureDesigner.part("basin", from: SIMD3(x0, counterTop - basinDepth, z0), to: SIMD3(x1, counterTop - slab * 0.5, z1), .ceramic),
            FurnitureDesigner.cylinder("faucet", center: SIMD3(0, counterTop + faucetHeight / 2, faucetZ), radius: faucetRadius, height: faucetHeight, .metal),
        ])
    }

    func toilet() -> FurnitureModel {
        let tankDepth = size.z * 0.28
        let bowlTop = bottom + size.y * 0.5
        let seat = min(0.03, size.y * 0.05)
        return FurnitureModel(variant: "toilet", parts: [
            FurnitureDesigner.part("tank", from: SIMD3(left + size.x * 0.05, bottom + size.y * 0.45, back), to: SIMD3(right - size.x * 0.05, top, back + tankDepth), .ceramic, cornerRadius: 0.02),
            FurnitureDesigner.part("bowl", from: SIMD3(left + size.x * 0.15, bottom, back + tankDepth), to: SIMD3(right - size.x * 0.15, bowlTop - seat, front), .ceramic, cornerRadius: 0.05),
            FurnitureDesigner.part("seat", from: SIMD3(left + size.x * 0.1, bowlTop - seat, back + tankDepth), to: SIMD3(right - size.x * 0.1, bowlTop, front), .painted, cornerRadius: 0.01),
        ])
    }

    func bathtub() -> FurnitureModel {
        let faucetHeight = min(0.12, size.y * 0.2)
        let rim = top - faucetHeight
        let wall = min(0.07, size.min() * 0.15)
        let floor = min(0.06, (rim - bottom) * 0.3)
        return FurnitureModel(variant: "bathtub", parts: [
            FurnitureDesigner.part("floor", from: SIMD3(left, bottom, back), to: SIMD3(right, bottom + floor, front), .ceramic),
            FurnitureDesigner.part("wallBack", from: SIMD3(left, bottom, back), to: SIMD3(right, rim, back + wall), .ceramic),
            FurnitureDesigner.part("wallFront", from: SIMD3(left, bottom, front - wall), to: SIMD3(right, rim, front), .ceramic),
            FurnitureDesigner.part("wallLeft", from: SIMD3(left, bottom, back + wall), to: SIMD3(left + wall, rim, front - wall), .ceramic),
            FurnitureDesigner.part("wallRight", from: SIMD3(right - wall, bottom, back + wall), to: SIMD3(right, rim, front - wall), .ceramic),
            FurnitureDesigner.cylinder("faucet", center: SIMD3(left + wall / 2, rim + faucetHeight / 2, 0), radius: min(0.015, wall / 2), height: faucetHeight, .metal),
        ])
    }

    func television() -> FurnitureModel {
        let bezel = min(0.02, size.min() * 0.1)
        if size.z < 0.12 {
            return FurnitureModel(variant: "wallTelevision", parts: [
                FurnitureDesigner.part("panel", from: SIMD3(left, bottom, back), to: SIMD3(right, top, front - size.z * 0.2), .dark),
                FurnitureDesigner.part("screen", from: SIMD3(left + bezel, bottom + bezel, front - size.z * 0.2), to: SIMD3(right - bezel, top - bezel, front), .screen),
            ])
        }
        let panelDepth = min(0.05, size.z * 0.3)
        let footHeight = min(0.03, size.y * 0.05)
        let panelBottom = bottom + min(0.1, size.y * 0.15)
        return FurnitureModel(variant: "standTelevision", parts: [
            FurnitureDesigner.part("foot", from: SIMD3(-size.x * 0.15, bottom, back + size.z * 0.1), to: SIMD3(size.x * 0.15, bottom + footHeight, front - size.z * 0.1), .dark),
            FurnitureDesigner.part("neck", from: SIMD3(-size.x * 0.03, bottom + footHeight, -panelDepth / 2), to: SIMD3(size.x * 0.03, panelBottom, panelDepth / 2), .dark),
            FurnitureDesigner.part("panel", from: SIMD3(left, panelBottom, -panelDepth / 2), to: SIMD3(right, top, panelDepth * 0.3), .dark),
            FurnitureDesigner.part("screen", from: SIMD3(left + bezel, panelBottom + bezel, panelDepth * 0.3), to: SIMD3(right - bezel, top - bezel, panelDepth / 2), .screen),
        ])
    }

    func fireplace() -> FurnitureModel {
        let pillar = size.x * 0.2
        let mantel = min(0.06, size.y * 0.08)
        let openingTop = bottom + size.y * 0.6
        let hearth = min(0.05, size.y * 0.06)
        return FurnitureModel(variant: "fireplace", parts: [
            FurnitureDesigner.part("hearth", from: SIMD3(left, bottom, back), to: SIMD3(right, bottom + hearth, front), .painted),
            FurnitureDesigner.part("pillarLeft", from: SIMD3(left, bottom + hearth, back), to: SIMD3(left + pillar, top - mantel, bodyFront), .painted),
            FurnitureDesigner.part("pillarRight", from: SIMD3(right - pillar, bottom + hearth, back), to: SIMD3(right, top - mantel, bodyFront), .painted),
            FurnitureDesigner.part("lintel", from: SIMD3(left + pillar, openingTop, back), to: SIMD3(right - pillar, top - mantel, bodyFront), .painted),
            FurnitureDesigner.part("opening", from: SIMD3(left + pillar, bottom + hearth, back), to: SIMD3(right - pillar, openingTop, bodyFront - frontBand), .dark),
            FurnitureDesigner.part("mantel", from: SIMD3(left, top - mantel, back), to: SIMD3(right, top, front), .wood),
        ])
    }

    /// Solid steps rising from the front of the box to the back, each about 18 cm high.
    func stairs() -> FurnitureModel {
        let count = FurnitureDesigner.count((size.y / FurnitureDesigner.stepHeightMeters).rounded(), within: 1...40)
        let rise = size.y / Float(count)
        let run = size.z / Float(count)
        var parts: [FurniturePart] = []
        for index in 0..<count {
            let step = Float(index)
            let from = SIMD3<Float>(left, bottom, front - (step + 1) * run)
            let to = SIMD3<Float>(right, bottom + (step + 1) * rise, front - step * run)
            parts.append(FurnitureDesigner.part("step\(index)", from: from, to: to, .wood))
        }
        return FurnitureModel(variant: "stairs", parts: parts)
    }
}
