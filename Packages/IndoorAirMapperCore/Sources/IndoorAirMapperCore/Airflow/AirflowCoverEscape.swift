import simd

/// Where air that meets the underside of furniture (a table top over a floor register) leaves: it spreads under
/// the cover and gets out through a side that is open. It cannot leave through a side closed by a wall or a
/// closed body. The nearest open side comes first; open sides about as near share the pathways.
enum AirflowCoverEscape {
    /// The way out: the horizontal direction out through the chosen side, and the middle of that side's edge.
    struct Way {
        let outward: SIMD3<Float>
        let edgeCenter: SIMD3<Float>
    }

    enum Outcome {
        /// Every side is closed: the air stays under the cover.
        case closed
        case way(Way)
    }

    /// Samples taken along a side, as shares of its half length, to see whether a wall stands along most of it.
    private static let sideSamples: [Float] = [-0.8, -0.4, 0, 0.4, 0.8]
    /// The side test runs this far inside the edge and this far below the underside, clear of the cover itself.
    private static let sampleInset: Float = 0.05
    private static let sampleDrop: Float = 0.1

    /// `choice` spreads the pathways of one vent over open sides that are about equally near.
    static func outcome(from point: SIMD3<Float>, under cover: AirflowCoverUnderside, in space: AirflowSpace, choice: Int) -> Outcome {
        let closing = space.withClosedBodiesOnly
        let (x, z) = cover.axes
        let sides: [(outward: SIMD3<Float>, half: Float, along: SIMD3<Float>, alongHalf: Float)] = [
            (x, cover.half.x, z, cover.half.y), (-x, cover.half.x, z, cover.half.y),
            (z, cover.half.y, x, cover.half.x), (-z, cover.half.y, x, cover.half.x),
        ]
        let open = sides.compactMap { side -> (way: Way, distance: Float)? in
            let edgeCenter = cover.center + side.outward * side.half
            guard !isClosed(edgeCenter: edgeCenter, outward: side.outward, along: side.along, alongHalf: side.alongHalf, underside: cover.center.y, in: closing)
            else { return nil }
            let flat = SIMD3<Float>(point.x, cover.center.y, point.z)
            return (Way(outward: side.outward, edgeCenter: edgeCenter), max(0, simd_dot(edgeCenter - flat, side.outward)))
        }
        guard let nearest = open.map(\.distance).min() else { return .closed }
        // Sorting is stable, so sides at the same distance keep their order and the result never varies.
        let nearSides = open.filter { $0.distance <= nearest + AirflowConstants.coverSideTieMeters }.sorted { $0.distance < $1.distance }
        return .way(nearSides[abs(choice) % nearSides.count].way)
    }

    /// Closed when, at most of the samples along the side, a short step out from under the cover meets a wall or
    /// a closed body within the closing distance, or leaves the room.
    private static func isClosed(edgeCenter: SIMD3<Float>, outward: SIMD3<Float>, along: SIMD3<Float>, alongHalf: Float, underside: Float, in closing: AirflowSpace) -> Bool {
        let height = max(underside - sampleDrop, closing.bounds.minimum.y + sampleInset)
        let blocked = sideSamples.filter { share in
            var start = edgeCenter + along * (share * alongHalf) - outward * sampleInset
            start.y = height
            let end = start + outward * (sampleInset + AirflowConstants.coverSideClosingDistanceMeters)
            if !closing.isUsable(end) || !closing.isInsideWalls(end) { return true }
            if case .blocked = closing.trace(from: start, to: end) { return true }
            return false
        }
        return blocked.count * 2 > sideSamples.count
    }
}
