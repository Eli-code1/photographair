import Foundation
import simd

/// Task 87: the depth picture of one camera frame, copied out of ARKit's buffers so it can outlive the frame: the
/// distance along the view in meters and ARKit's confidence (0 low, 1 medium, 2 high) of every pixel, row by row, in
/// the camera's own orientation (the captured image's). No camera image.
public struct DepthImage: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let depthMeters: [Float]
    public let confidence: [UInt8]

    /// Nil when a side is not positive or the values don't fill the picture.
    public init?(width: Int, height: Int, depthMeters: [Float], confidence: [UInt8]) {
        guard width > 0, height > 0, depthMeters.count == width * height, confidence.count == width * height else { return nil }
        self.width = width
        self.height = height
        self.depthMeters = depthMeters
        self.confidence = confidence
    }

    /// Nil outside the picture.
    public func pixel(x: Int, y: Int) -> DepthPixel? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let index = y * width + x
        return DepthPixel(x: Float(x), y: Float(y), depthMeters: depthMeters[index], confidence: Int(confidence[index]))
    }
}

/// Task 87: a plane fitted to points.
public struct PlaneFit: Equatable, Sendable {
    /// The mean of the points; the plane passes through it.
    public var centroid: SIMD3<Float>
    /// Unit. Which way it points is not known from the points alone.
    public var normal: SIMD3<Float>
    /// The root mean square of the points' distances from the plane.
    public var rmsResidualMeters: Float
    public var pointCount: Int
}

public enum PlaneFitting {
    /// The least squares plane: the one with the smallest sum of squared distances to the points, through their mean,
    /// its normal the direction in which they spread least (the smallest eigenvector of their covariance). Nil for
    /// fewer than 3 points, a point that is not finite, or points that lie on a line or at one spot.
    public static func leastSquares(_ points: [SIMD3<Float>]) -> PlaneFit? {
        guard points.count >= 3, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { return nil }
        let count = Double(points.count)
        var mean = SIMD3<Double>.zero
        for point in points { mean += SIMD3<Double>(point) }
        mean /= count
        var covariance = [[Double]](repeating: [0, 0, 0], count: 3)
        for point in points {
            let offset = SIMD3<Double>(point) - mean
            for row in 0..<3 {
                for column in 0..<3 {
                    covariance[row][column] += offset[row] * offset[column] / count
                }
            }
        }
        let (values, vectors) = symmetricEigen(covariance)
        let order = [0, 1, 2].sorted { values[$0] < values[$1] }
        let smallest = max(0, values[order[0]])
        let middle = values[order[1]]
        // On a line or at a spot the points spread in fewer than two directions: no plane.
        guard middle > 1e-10, middle > 1e-6 * values[order[2]] else { return nil }
        let vector = vectors[order[0]]
        let normal = simd_normalize(SIMD3<Float>(Float(vector.x), Float(vector.y), Float(vector.z)))
        guard normal.x.isFinite, normal.y.isFinite, normal.z.isFinite else { return nil }
        return PlaneFit(
            centroid: SIMD3<Float>(Float(mean.x), Float(mean.y), Float(mean.z)),
            normal: normal,
            rmsResidualMeters: Float(smallest.squareRoot()),
            pointCount: points.count
        )
    }

    /// The eigenvalues and unit eigenvectors of a symmetric 3 by 3 matrix, by Jacobi rotations.
    private static func symmetricEigen(_ matrix: [[Double]]) -> (values: [Double], vectors: [SIMD3<Double>]) {
        var a = matrix
        var v: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        for _ in 0..<50 {
            let offDiagonal = a[0][1] * a[0][1] + a[0][2] * a[0][2] + a[1][2] * a[1][2]
            if offDiagonal < 1e-30 { break }
            for (p, q) in [(0, 1), (0, 2), (1, 2)] where abs(a[p][q]) > 1e-300 {
                let theta = (a[q][q] - a[p][p]) / (2 * a[p][q])
                let t = (theta >= 0 ? 1 : -1) / (abs(theta) + (theta * theta + 1).squareRoot())
                let c = 1 / (t * t + 1).squareRoot()
                let s = t * c
                for k in 0..<3 {
                    let akp = a[k][p], akq = a[k][q]
                    a[k][p] = c * akp - s * akq
                    a[k][q] = s * akp + c * akq
                }
                for k in 0..<3 {
                    let apk = a[p][k], aqk = a[q][k]
                    a[p][k] = c * apk - s * aqk
                    a[q][k] = s * apk + c * aqk
                }
                for k in 0..<3 {
                    let vkp = v[k][p], vkq = v[k][q]
                    v[k][p] = c * vkp - s * vkq
                    v[k][q] = s * vkp + c * vkq
                }
            }
        }
        let vectors = (0..<3).map { SIMD3<Double>(v[0][$0], v[1][$0], v[2][$0]) }
        return ([a[0][0], a[1][1], a[2][2]], vectors)
    }
}
