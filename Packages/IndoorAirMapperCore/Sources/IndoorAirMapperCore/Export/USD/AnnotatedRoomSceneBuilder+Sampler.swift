import Foundation
import simd

// How a sampler is drawn. Where it stands and which way it faces is decided by
// `SamplerDrawingPlanner`, the same rule the 3D review of the app uses, so the file and the app
// show a sampler in the same place. Nothing here decides that a second time.
extension AnnotatedRoomSceneBuilder {
    /// The node of a sampler is at the recorded position, upright. Under it:
    /// - "Position": a small ball exactly at the recorded position.
    /// - "Model": the true-scale model of the device where the planner puts it. A model that
    ///   would reach into the table or floor under it stands on that surface instead.
    /// - "Pole": under a model that stands on a tripod, down to what is under it.
    /// - "Marker": instead of a model, for a type of sampler the app has no model of.
    static func sampler(_ sampler: SamplerAnnotation, number: Int, geometry: RoomGeometry?) -> USDNode {
        let stored = sampler.transform.position
        var attributes = [USDAttribute(name: "samplerID", value: sampler.samplerID)]
        if let type = sampler.samplerType {
            attributes.append(USDAttribute(name: "samplerType", value: type))
        }
        attributes.append(USDAttribute(name: "positionIs", value: "recorded"))
        var children = [
            USDNode(name: "Position", displayName: "\(sampler.samplerID) position", shape: .sphere(radius: Drawing.samplerPositionRadius), material: Materials.samplerPosition),
        ]

        if let plan = SamplerDrawingPlanner.plan(for: sampler, geometry: geometry),
           let description = SamplerCatalog.description(for: plan, samplerType: sampler.samplerType) {
            let turn = simd_float4x4(simd_quatf(angle: plan.yawRadians, axis: SIMD3(0, 1, 0)))
            // As in the review: turned about the recorded position, then moved so that the air
            // intake of the model is at the recorded position, raised onto its surface if needed, or
            // stepped onto the wall it hangs on.
            let model = translation(plan.drawnOffset) * turn * translation(-description.intakePoint)
            children.append(USDNode(
                name: "Model",
                displayName: "\(sampler.samplerID) (\(description.displayName))",
                transform: model,
                children: description.parts.compactMap(node(for:))
            ))
            if plan.drawsStand, let support = plan.support, let pole = pole(fromBaseIn: model, stored: stored, baseY: plan.drawnBaseY, down: support.topY) {
                children.append(pole)
            }
            attributes += [
                // Task 105: a model whose size and intake are not confirmed yet (the OOTA) says so.
                USDAttribute(name: "modelIs", value: description.measurementsAreProvisional
                    ? "illustration, size provisional, shapes simplified, intake not confirmed"
                    : "illustration, true to scale, shapes simplified"),
                USDAttribute(name: "stance", value: stanceName(plan.stance)),
                USDAttribute(name: "facingIs", value: plan.facingIsSet ? "recorded" : "not set, drawn facing the room"),
            ]
            if let support = plan.support {
                attributes.append(USDAttribute(name: "standsOn", value: support.name))
            }
            if let height = plan.markedHeightMeters {
                attributes.append(USDAttribute(name: "markedHeightAboveFloorMeters", value: USDAWriter.number(height)))
            }
            if let height = plan.drawnIntakeHeightMeters {
                attributes.append(USDAttribute(name: "drawnIntakeHeightAboveFloorMeters", value: USDAWriter.number(height)))
            }
        } else {
            children.append(USDNode(name: "Marker", displayName: sampler.samplerID, shape: .sphere(radius: Drawing.samplerMarkerRadius), material: Materials.samplerMarker))
            attributes.append(USDAttribute(name: "modelIs", value: "none for this type, a plain marker at the recorded position"))
        }

        return USDNode(
            name: "Sampler_\(number)",
            displayName: sampler.samplerID,
            transform: translation(stored),
            attributes: attributes,
            children: children
        )
    }

    private static func stanceName(_ stance: SamplerDrawingPlan.Stance) -> String {
        switch stance {
        case .standingOnSurface: return "standingOnSurface"
        case .onStand: return "onStand"
        case .free: return "free"
        case .aboveSurface: return "aboveSurface"
        case .onWall: return "onWall"
        }
    }

    /// Samplers often stand on tripods, and the app does not record the tripod. The pole shows
    /// that the sampler stands on something. It is an illustration and says so.
    private static func pole(fromBaseIn model: simd_float4x4, stored: SIMD3<Float>, baseY: Float, down surfaceY: Float) -> USDNode? {
        let length = baseY - surfaceY
        guard length.isFinite, length > Drawing.smallestSize else { return nil }
        // The center of the base in the frame of the sampler, whose origin is the recorded position.
        let base = model * SIMD4<Float>(0, 0, 0, 1)
        return USDNode(
            name: "Pole",
            displayName: "Stand (illustration)",
            transform: translation(SIMD3(base.x, baseY - stored.y - length / 2, base.z)),
            shape: .cylinder(radius: Drawing.samplerPoleRadius, height: length),
            material: Materials.samplerPole,
            attributes: [USDAttribute(name: "poleIs", value: "illustration, not recorded")]
        )
    }
}
