import Foundation
import simd

// Seating, tables, beds, and storage. All sizes are fractions of the measured box with small
// absolute caps, so a part never leaves the box however odd its proportions.
extension FurnitureDesigner {
    struct Builder {
        let size: SIMD3<Float>
        let attributes: Set<String>

        var half: SIMD3<Float> { size / 2 }
        var bottom: Float { -half.y }
        var top: Float { half.y }
        var back: Float { -half.z }
        var front: Float { half.z }
        var left: Float { -half.x }
        var right: Float { half.x }

        func has(_ attribute: String) -> Bool { attributes.contains(attribute.lowercased()) }

        func generic() -> FurnitureModel {
            FurnitureModel(variant: "generic", parts: [part("body", from: -half, to: half, .painted, cornerRadius: min(0.03, size.min() / 4))])
        }

        /// Four legs at the corners of the footprint, from the floor to `height` above it.
        func legs(inset: Float, thickness: Float, height: Float, material: FurnitureMaterial) -> [FurniturePart] {
            let t = min(thickness, size.x / 3, size.z / 3)
            let i = min(inset, size.x / 3 - t, size.z / 3 - t)
            return [(-1, -1), (1, -1), (-1, 1), (1, 1)].enumerated().map { index, corner in
                let x = Float(corner.0) * (half.x - max(i, 0) - t / 2)
                let z = Float(corner.1) * (half.z - max(i, 0) - t / 2)
                return part("leg\(index)", from: SIMD3(x - t / 2, bottom, z - t / 2), to: SIMD3(x + t / 2, bottom + height, z + t / 2), material)
            }
        }

        func table() -> FurnitureModel {
            let slab = min(0.04, size.y * 0.15)
            let plan = min(size.x, size.z)
            let isRoundInPlan = abs(size.x - size.z) <= 0.1 * max(size.x, size.z)
            if has("TableShapeType.circularElliptic"), isRoundInPlan {
                let radius = plan / 2
                let postRadius = min(0.04, radius * 0.15)
                let baseHeight = min(0.02, size.y * 0.1)
                return FurnitureModel(variant: "roundTable", parts: [
                    cylinder("top", center: SIMD3(0, top - slab / 2, 0), radius: radius, height: slab, .tableTop),
                    cylinder("post", center: SIMD3(0, (bottom + baseHeight + top - slab) / 2, 0), radius: postRadius, height: size.y - slab - baseHeight, .darkWood),
                    cylinder("base", center: SIMD3(0, bottom + baseHeight / 2, 0), radius: radius * 0.5, height: baseHeight, .darkWood),
                ])
            }
            let isCoffee = has("TableType.coffee") || size.y < 0.55
            var parts = [part("top", from: SIMD3(left, top - slab, back), to: SIMD3(right, top, front), .tableTop, cornerRadius: 0.01)]
            parts += legs(inset: 0.03, thickness: min(0.05, plan * 0.08), height: size.y - slab, material: .darkWood)
            if isCoffee {
                let shelf = min(0.02, size.y * 0.08)
                let shelfY = bottom + size.y * 0.2
                parts.append(part("shelf", from: SIMD3(left + 0.05 * size.x, shelfY, back + 0.05 * size.z), to: SIMD3(right - 0.05 * size.x, shelfY + shelf, front - 0.05 * size.z), .wood))
            }
            return FurnitureModel(variant: isCoffee ? "coffeeTable" : "table", parts: parts)
        }

        func chair() -> FurnitureModel {
            let seatTop = bottom + min(0.47, size.y * 0.5)
            let seat = min(0.06, size.y * 0.08)
            let backDepth = min(0.06, size.z * 0.12)
            var parts = [part("seat", from: SIMD3(left, seatTop - seat, back), to: SIMD3(right, seatTop, front), .fabric, cornerRadius: 0.015)]
            if !has("ChairBackType.missing") {
                parts.append(part("back", from: SIMD3(left + size.x * 0.05, seatTop, back), to: SIMD3(right - size.x * 0.05, top, back + backDepth), .fabric, cornerRadius: 0.015))
            }
            if has("ChairArmType.existing") {
                let arm = min(0.06, size.x * 0.12)
                let armTop = min(top, seatTop + 0.22)
                parts.append(part("armLeft", from: SIMD3(left, seatTop, back + backDepth), to: SIMD3(left + arm, armTop, front), .fabric))
                parts.append(part("armRight", from: SIMD3(right - arm, seatTop, back + backDepth), to: SIMD3(right, armTop, front), .fabric))
            }
            let isSwivel = has("ChairLegType.star") || has("ChairType.swivel")
            if isSwivel {
                let postRadius = min(0.025, size.min() * 0.08)
                let baseHeight = min(0.03, (seatTop - seat - bottom) * 0.3)
                parts.append(cylinder("post", center: SIMD3(0, (bottom + seatTop - seat) / 2, 0), radius: postRadius, height: seatTop - seat - bottom, .metal))
                let reach = max(min(half.x, half.z) - 0.005, 0)
                let bar = min(0.03, reach * 0.3)
                for index in 0..<5 {
                    let angle = Float(index) * 2 * .pi / 5
                    // Kept inside the footprint whatever the angle: half length plus half width is under the reach.
                    let length = max(reach - bar, 0)
                    let center = SIMD3<Float>(sin(angle) * length / 2, bottom + baseHeight / 2, cos(angle) * length / 2)
                    parts.append(FurniturePart(name: "starLeg\(index)", shape: .box(size: SIMD3(bar, baseHeight, length), cornerRadius: 0), position: center,
                                               rotationAxis: SIMD3(0, 1, 0), rotationRadians: angle, material: .metal))
                }
            } else {
                parts += legs(inset: 0.02, thickness: min(0.035, size.min() * 0.1), height: seatTop - seat - bottom, material: .darkWood)
            }
            return FurnitureModel(variant: isSwivel ? "swivelChair" : (has("ChairBackType.missing") ? "stool" : "chair"), parts: parts)
        }

        func sofa() -> FurnitureModel {
            let seatTop = bottom + min(0.45, size.y * 0.5)
            let arm = min(0.15, size.x * 0.12)
            let backDepth = min(0.2, size.z * 0.22)
            let armTop = min(top, seatTop + (top - seatTop) * 0.5)
            let cushion = min(0.1, (seatTop - bottom) * 0.35)
            var parts = [
                part("base", from: SIMD3(left + arm, bottom, back + backDepth), to: SIMD3(right - arm, seatTop - cushion, front), .fabric),
                part("back", from: SIMD3(left + arm, bottom, back), to: SIMD3(right - arm, top, back + backDepth), .fabric, cornerRadius: 0.03),
                part("armLeft", from: SIMD3(left, bottom, back), to: SIMD3(left + arm, armTop, front), .fabric, cornerRadius: 0.03),
                part("armRight", from: SIMD3(right - arm, bottom, back), to: SIMD3(right, armTop, front), .fabric, cornerRadius: 0.03),
            ]
            let inner = size.x - 2 * arm
            let count = FurnitureDesigner.count((inner / 0.7).rounded(), within: 1...6)
            let gap: Float = 0.01
            let each = (inner - gap * Float(count - 1)) / Float(count)
            for index in 0..<count {
                let x0 = left + arm + Float(index) * (each + gap)
                parts.append(part("cushion\(index)", from: SIMD3(x0, seatTop - cushion, back + backDepth), to: SIMD3(x0 + each, seatTop, front), .cushion, cornerRadius: 0.03))
            }
            return FurnitureModel(variant: "sofa", parts: parts)
        }

        func bed() -> FurnitureModel {
            let frameTop = bottom + min(0.25, size.y * 0.35)
            let head = min(0.08, size.z * 0.1)
            let mattressTop = min(top, frameTop + 0.25)
            let inset = min(0.02, size.x * 0.05)
            var parts = [
                part("frame", from: SIMD3(left, bottom, back + head), to: SIMD3(right, frameTop, front), .darkWood),
                part("headboard", from: SIMD3(left, bottom, back), to: SIMD3(right, top, back + head), .darkWood, cornerRadius: 0.01),
                part("mattress", from: SIMD3(left + inset, frameTop, back + head), to: SIMD3(right - inset, mattressTop, front - inset), .ceramic, cornerRadius: 0.03),
            ]
            let pillowHeight = min(0.1, top - mattressTop)
            if pillowHeight > 0.01 {
                let pillowDepth = min(0.35, size.z * 0.2)
                let pillowGap = min(0.02, size.z * 0.05)
                let span = size.x - 2 * inset
                let pillow = span / 2 - 0.05
                for (index, x0) in [left + inset + 0.025, left + inset + span / 2 + 0.025].enumerated() where pillow > 0 {
                    parts.append(part("pillow\(index)", from: SIMD3(x0, mattressTop, back + head + pillowGap), to: SIMD3(x0 + pillow, mattressTop + pillowHeight, back + head + pillowGap + pillowDepth), .cushion, cornerRadius: 0.03))
                }
            }
            return FurnitureModel(variant: "bed", parts: parts)
        }

        func storage() -> FurnitureModel {
            let isShelf = has("StorageType.shelf") || (size.y > 1.2 && size.z < 0.45)
            let panel = min(0.02, size.min() * 0.1)
            if isShelf {
                var parts = [
                    part("sideLeft", from: SIMD3(left, bottom, back), to: SIMD3(left + panel, top, front), .wood),
                    part("sideRight", from: SIMD3(right - panel, bottom, back), to: SIMD3(right, top, front), .wood),
                    part("backPanel", from: SIMD3(left + panel, bottom, back), to: SIMD3(right - panel, top, back + panel), .darkWood),
                ]
                let count = FurnitureDesigner.count((size.y / 0.35).rounded(.towardZero), within: 3...5)
                for index in 0...count {
                    let y = bottom + (size.y - panel) * Float(index) / Float(count)
                    parts.append(part("shelf\(index)", from: SIMD3(left + panel, y, back + panel), to: SIMD3(right - panel, y + panel, front), .wood))
                }
                return FurnitureModel(variant: "shelf", parts: parts)
            }
            let doorFront = front - min(0.005, size.z * 0.02)
            let doorBack = doorFront - min(0.02, size.z * 0.05)
            var parts = [part("body", from: SIMD3(left, bottom, back), to: SIMD3(right, top, doorBack), .wood)]
            let doors = size.x > 0.6 ? 2 : 1
            let gap = min(0.006, size.x * 0.02)
            let doorWidth = (size.x - gap * Float(doors + 1)) / Float(doors)
            for index in 0..<doors {
                let x0 = left + gap + Float(index) * (doorWidth + gap)
                parts.append(part("door\(index)", from: SIMD3(x0, bottom + gap, doorBack), to: SIMD3(x0 + doorWidth, top - gap, doorFront), .painted))
                let handleX = index == 0 && doors == 2 ? x0 + doorWidth - min(0.04, doorWidth * 0.2) : x0 + min(0.04, doorWidth * 0.2)
                let handleHeight = min(0.1, size.y * 0.15)
                let handleHalf = min(0.006, doorWidth * 0.1)
                parts.append(part("handle\(index)", from: SIMD3(handleX - handleHalf, -handleHeight / 2, doorFront), to: SIMD3(handleX + handleHalf, handleHeight / 2, front), .metal))
            }
            return FurnitureModel(variant: "cabinet", parts: parts)
        }
    }
}
