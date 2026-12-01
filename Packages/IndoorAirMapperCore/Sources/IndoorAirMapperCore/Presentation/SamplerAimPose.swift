import Foundation
import simd

/// Task 147: the pose stored for a sampler marked with the camera (Place Sampler, and Move).
///
/// The position is exactly the aimed point, the air intake; nothing moves it. The rotation is upright, turned about up
/// so its local +Z is the device's front, the way the drawing and the export read it (docs/EXPORT-FORMAT.md, `facing`).
/// Until task 147 the raycast's own rotation was stored: its local Y is the surface normal and its other two axes are
/// whatever ARKit chose, so the drawing could take an axis across an Apollo's grille for its front, and a turn spun the
/// device about the grille instead of about up.
/// - A steep surface (an Apollo's grille, an OOTA's filter, the front of anything): the intake faces the iPad it was
///   aimed from, along the surface normal.
/// - A level surface (the top of an AerosolSense's round white cap, a table top): the aim says nothing about which way the device
///   faces, so no facing is claimed (the drawing then faces the room), or a Move keeps the way it was drawn.
public enum SamplerAimPose {
    public static func transform(at position: SIMD3<Float>, surfaceNormal: SIMD3<Float>?) throws -> SpatialTransform {
        try upright(at: position, yaw: aimedYaw(surfaceNormal))
    }

    /// For Move. A facing the sampler keeps through the move (set by the person, or a suggested one while it stays at
    /// the suggested spot: `AnnotationEditor.leavingTheSuggestedSpot`) stays. Otherwise a steep surface gives the
    /// facing; on a level one the sampler keeps the way it is drawn when nobody chose it (the camera's own aim or a turn
    /// on the camera screen), and a suggested facing that goes with the spot leaves none.
    public static func transform(at position: SIMD3<Float>, surfaceNormal: SIMD3<Float>?, movingFrom sampler: SamplerAnnotation) throws -> SpatialTransform {
        let drawn = SamplerDrawingPlanner.facing(of: sampler, geometry: nil)
        let after = AnnotationEditor.leavingTheSuggestedSpot(sampler.provenance, from: sampler.transform.position, to: position)
        if after.facing != nil { return try upright(at: position, yaw: drawn.yaw) }
        if let aimed = aimedYaw(surfaceNormal) { return try upright(at: position, yaw: aimed) }
        let keepsTheDrawnFacing = sampler.provenance.facing == nil && drawn.isSet
        return try upright(at: position, yaw: keepsTheDrawnFacing ? drawn.yaw : nil)
    }

    /// The way an intake on a steep surface faces, nil on a level one or without a normal (`intakeFacingYaw`).
    static func aimedYaw(_ normal: SIMD3<Float>?) -> Float? {
        normal.flatMap { SamplerDrawingPlanner.intakeFacingYaw(surfaceNormal: $0) }
    }

    private static func upright(at position: SIMD3<Float>, yaw: Float?) throws -> SpatialTransform {
        var matrix = yaw.map { simd_float4x4(simd_quatf(angle: $0, axis: SIMD3<Float>(0, 1, 0))) } ?? matrix_identity_float4x4
        matrix.columns.3 = SIMD4(position, 1)
        return try SpatialTransform(validating: matrix)
    }
}
