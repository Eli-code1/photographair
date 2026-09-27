import simd

/// A 3D vector in meters (or a dimensionless direction) that encodes as `{"x":..,"y":..,"z":..}`.
/// SIMD3 itself encodes as an unlabeled array, which is harder for outside readers of the export to interpret.
public struct CodableVector3: Codable, Hashable, Sendable {
    public var x: Float
    public var y: Float
    public var z: Float

    public init(x: Float, y: Float, z: Float) {
        self.x = x
        self.y = y
        self.z = z
    }

    public init(_ vector: SIMD3<Float>) {
        self.init(x: vector.x, y: vector.y, z: vector.z)
    }

    public var simd: SIMD3<Float> {
        SIMD3<Float>(x, y, z)
    }
}
