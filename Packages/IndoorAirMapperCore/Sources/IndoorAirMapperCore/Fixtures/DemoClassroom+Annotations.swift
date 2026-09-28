import Foundation
import simd

// The 2 samplers and 3 HVAC features. See the coordinate convention documented on `DemoClassroom`.
extension DemoClassroom {
    /// Throws (rather than substituting a fallback position) if any literal below were ever bad; see
    /// the comment on `DemoClassroom.build(now:)`.
    static func makeAnnotations(roomID: UUID, now: Date) throws -> RoomAnnotations {
        let samplerProvenance = AnnotationProvenance(
            placementMethod: .fixture,
            classificationMethod: .userEntered,
            detectionMethod: .notApplicable,
            estimated: false
        )
        let hvacProvenance = AnnotationProvenance(
            placementMethod: .fixture,
            classificationMethod: .userConfirmed,
            detectionMethod: .notApplicable,
            estimated: false
        )

        let ae104 = SamplerAnnotation(
            id: try fixedUUID(FixedID.sampler104),
            samplerID: "AE-104",
            samplerType: "AerosolSense",
            // On the table top (0.75 m, 1.6 by 0.8 m, centered on the origin): an AerosolSense cannot go on
            // a tripod, so it stands on the top, its intake 0.368 m above it, inside the top's outline with
            // the placement margin at any turn of the device.
            transform: try transform(translation: SIMD3(0.5, 0.75 + 0.368, 0.1)),
            createdAt: now,
            updatedAt: now,
            provenance: samplerProvenance
        )
        let ae105 = SamplerAnnotation(
            id: try fixedUUID(FixedID.sampler105),
            samplerID: "AE-105",
            samplerType: "Apollo",
            transform: try transform(translation: SIMD3(-2.0, 1.2, -1.0)),
            createdAt: now,
            updatedAt: now,
            provenance: samplerProvenance
        )

        // Ceiling diffusers: rotating +90 degrees about X maps local Z to world -Y, facing down.
        let ceilingRotation = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        let supplyA = HVACAnnotation(
            id: try fixedUUID(FixedID.supplyA),
            type: .supply,
            transform: try transform(rotation: ceilingRotation, translation: SIMD3(-2.5, 3.0, 0)),
            widthMeters: 0.61,
            heightMeters: 0.61,
            surfaceNormal: CodableVector3(x: 0, y: -1, z: 0),
            dischargePattern: .fourWay,
            detectionMethod: .manual,
            userConfirmed: true,
            createdAt: now,
            updatedAt: now,
            provenance: hvacProvenance
        )
        let supplyB = HVACAnnotation(
            id: try fixedUUID(FixedID.supplyB),
            type: .supply,
            transform: try transform(rotation: ceilingRotation, translation: SIMD3(1.5, 3.0, 1.5)),
            widthMeters: 0.61,
            heightMeters: 0.61,
            surfaceNormal: CodableVector3(x: 0, y: -1, z: 0),
            direction: CodableVector3(x: 0, y: -1, z: 0),
            dischargePattern: .downward,
            detectionMethod: .manual,
            userConfirmed: true,
            createdAt: now,
            updatedAt: now,
            provenance: hvacProvenance
        )
        // Same rotation as the east wall, so its normal matches the wall it is set into.
        let returnVent = HVACAnnotation(
            id: try fixedUUID(FixedID.returnVent),
            type: .returnAir,
            transform: try transform(rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3(0, 1, 0)), translation: SIMD3(3.99, 2.4, -2.0)),
            widthMeters: 0.84,
            heightMeters: 0.25,
            surfaceNormal: CodableVector3(x: -1, y: 0, z: 0),
            detectionMethod: .manual,
            userConfirmed: true,
            createdAt: now,
            updatedAt: now,
            provenance: hvacProvenance
        )

        return RoomAnnotations(roomID: roomID, samplers: [ae104, ae105], hvac: [supplyA, supplyB, returnVent])
    }
}
