import simd

// Where the body of a sampler is drawn, the pole under a raised sampler, and what it stands on.
//
// The app gets a rule of its own for this (a sampler never sinks into what it stands on). When
// that rule is in the package, `bodyUnderside` is to call it, so the file and the app agree.
extension AnnotatedRoomSceneBuilder {
    /// How far below the recorded position the underside of the body is drawn, and whether the
    /// body was put onto a surface for that.
    ///
    /// The body hangs below the recorded position, which is its top. When it would reach into
    /// what is under it, a table top or the floor, it is drawn standing on that instead. This
    /// is the usual case for a position found by aiming, which lies on the surface. Without it
    /// the body would be inside the table or under the floor, where nobody can see it. Only
    /// the drawing of the body changes. The recorded position stays where it is.
    static func bodyUnderside(ofHeight bodyHeight: Float, at position: SIMD3<Float>, geometry: RoomGeometry?) -> (belowPosition: Float, standsOnSurface: Bool) {
        guard let geometry, SpatialMath.isFinite(position),
              let surface = heightOfSurface(at: position, geometry: geometry),
              position.y - bodyHeight < surface - Drawing.smallestSize
        else { return (bodyHeight, false) }
        return (position.y - surface, true)
    }

    /// The height of the highest surface that `position` lies on or over: the top of a piece of
    /// furniture, or the floor. A surface counts when it is under the position, or over it by no
    /// more than the tolerance. Nil when the room has neither there.
    static func heightOfSurface(at position: SIMD3<Float>, geometry: RoomGeometry) -> Float? {
        let limit = position.y + Drawing.onSurfaceToleranceMeters
        var heights: [Float] = []
        if let floor = geometry.floorY, floor.isFinite, floor <= limit {
            heights.append(floor)
        }
        for object in geometry.objects {
            guard let top = topOfObject(object, under: position), top <= limit else { continue }
            heights.append(top)
        }
        return heights.max()
    }

    /// The height of the top of `object` straight over or under `point`, nil when `point` is
    /// not over the object's footprint or the object has no usable size or pose.
    private static func topOfObject(_ object: RoomObject, under point: SIMD3<Float>) -> Float? {
        let size = simd_abs(object.dimensions.simd)
        let pose = object.transform.simdMatrix
        guard SpatialMath.isFinite(size), size.min() > Drawing.smallestSize, abs(pose.determinant) > Drawing.smallestSize else { return nil }
        let local = pose.inverse * SIMD4<Float>(point, 1)
        guard abs(local.x) <= size.x / 2, abs(local.z) <= size.z / 2 else { return nil }
        // Furniture from a room scan stands upright, so its top is a level plane.
        return (pose * SIMD4<Float>(local.x, size.y / 2, local.z, 1)).y
    }

    /// Samplers often stand on tripods, and the app does not record the tripod. A sampler whose
    /// body ends up in the air gets a thin pole down to what is under it, as in the 3D review of
    /// the app, so that it does not look as if it floated. The sampler itself is never moved to
    /// a surface: its position is what was recorded.
    ///
    /// Nil when the sampler stands on something, when its body reaches into a piece of
    /// furniture, and when the room has nothing under it to stand on.
    static func pole(underBodyOfHeight bodyHeight: Float, at position: SIMD3<Float>, geometry: RoomGeometry?) -> USDNode? {
        guard let geometry, SpatialMath.isFinite(position) else { return nil }
        let underside = SIMD3<Float>(position.x, position.y - bodyHeight, position.z)
        guard let support = heightOfWhatIsUnder(underside, geometry: geometry) else { return nil }
        let length = underside.y - support
        guard length >= Drawing.smallestSamplerPoleMeters else { return nil }
        return USDNode(
            name: "Pole",
            displayName: "Stand (illustration)",
            // In the frame of the sampler, whose origin is the recorded position.
            transform: translation(SIMD3(0, -bodyHeight - length / 2, 0)),
            shape: .cylinder(radius: Drawing.samplerPoleRadius, height: length),
            material: Materials.samplerPole,
            attributes: [USDAttribute(name: "poleIs", value: "illustration, not recorded")]
        )
    }

    /// The height of the highest thing straight under `point`: the top of a piece of furniture
    /// or the floor. Nil when there is neither, and when `point` is inside a piece of furniture.
    static func heightOfWhatIsUnder(_ point: SIMD3<Float>, geometry: RoomGeometry) -> Float? {
        var heights: [Float] = []
        if let floor = geometry.floorY, floor.isFinite, floor <= point.y {
            heights.append(floor)
        }
        for object in geometry.objects {
            let size = simd_abs(object.dimensions.simd)
            let pose = object.transform.simdMatrix
            guard SpatialMath.isFinite(size), size.min() > Drawing.smallestSize, abs(pose.determinant) > Drawing.smallestSize else { continue }
            let local = pose.inverse * SIMD4<Float>(point, 1)
            guard abs(local.x) <= size.x / 2, abs(local.z) <= size.z / 2 else { continue }
            // Furniture from a room scan stands upright, so its top is a level plane.
            let top = (pose * SIMD4<Float>(local.x, size.y / 2, local.z, 1)).y
            let bottom = (pose * SIMD4<Float>(local.x, -size.y / 2, local.z, 1)).y
            if point.y < top, point.y > bottom { return nil }
            if top <= point.y { heights.append(top) }
        }
        return heights.max()
    }
}
