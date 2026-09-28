import simd

// The pole under a raised sampler, and what it stands on.
extension AnnotatedRoomSceneBuilder {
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
