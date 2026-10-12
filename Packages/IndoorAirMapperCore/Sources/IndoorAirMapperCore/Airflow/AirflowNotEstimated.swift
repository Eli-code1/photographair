import simd

/// How much the estimate can say at a place of the grid (task 68).
enum AirflowPointConfidence: Equatable, Sendable {
    /// A supply's air reaches the place on a straight line with nothing in the way.
    case estimated
    /// Every straight line from a supply's air to the place runs through furniture. Air goes around furniture,
    /// so the place is still estimated, one step less sure.
    case lessSure
    /// Walls hide the place from every supply's air, or the influences cancel there.
    case notEstimated
}

/// Where the estimate has nothing to say, so the picture says so instead of going silent: a light mark on the
/// floor where the field's influences cancel, or where walls hide the place from every supply. It does not claim
/// the air there is still; it may be mixed.
///
/// Task 68 (review C, "Mom"): furniture no longer hides a place. A massage chair between a floor register and
/// half the room marked that half "Not estimated here". Furniture on the line now makes the place a step less
/// sure, and the line is drawn from where the supply's air is, the grille and its fan lines, not from the grille
/// alone.
enum AirflowNotEstimated {
    /// Where one supply's air is: its grille, and points along its fan lines (`airPlaces`).
    struct SupplyAir: Equatable, Sendable {
        var grille: SIMD3<Float>
        var alongFan: [SIMD3<Float>] = []
    }

    struct Places: Equatable, Sendable {
        /// Floor points where the estimate has nothing to say.
        var marks: [CodableVector3]
        /// Floor points where it is a step less sure: furniture is on every line from a supply's air.
        var lessSure: [CodableVector3]
        /// How many places of the grid were looked at: inside the walls and outside furniture.
        var considered = 0

        /// Task 68: fewer than `minimumEstimatedShare` of the places can be estimated. The picture then says so
        /// in one line, and draws no marks.
        var isMostlyNotEstimated: Bool {
            considered > 0 && Float(considered - marks.count) < AirflowConstants.minimumEstimatedShare * Float(considered)
        }
    }

    /// Nil without usable geometry. Uses the same grid as the direction arrows, sampled at the middle of the
    /// room's height, and only places inside the room's walls and outside furniture. `sources` holds, for each
    /// supply, the places its air is.
    static func places(field: AirflowField, sources: [SupplyAir]) -> Places? {
        guard let space = field.space else { return nil }
        let minimum = space.bounds.minimum
        let maximum = space.bounds.maximum
        let height = (minimum.y + maximum.y) / 2
        var places = Places(marks: [], lessSure: [])
        for x in AirflowDirectionGrid.positions(from: minimum.x, to: maximum.x) {
            for z in AirflowDirectionGrid.positions(from: minimum.z, to: maximum.z) {
                let sample = SIMD3<Float>(x, height, z)
                guard space.isUsable(sample), space.isInsideWalls(sample) else { continue }
                places.considered += 1
                let floorPoint = CodableVector3(x: x, y: minimum.y + AirflowConstants.notEstimatedMarkHeightMeters, z: z)
                let confidence = field.direction(at: sample) == nil ? .notEstimated : confidence(at: sample, sources: sources, space: space)
                switch confidence {
                case .estimated: break
                case .lessSure: places.lessSure.append(floorPoint)
                case .notEstimated: places.marks.append(floorPoint)
                }
            }
        }
        return places
    }

    /// What the straight lines from the supplies' air to `sample` say. Only walls (and the floor, closed doors and
    /// windows) hide a place; furniture on every line that walls let through makes it a step less sure. Without
    /// a supply nothing hides anything, and only the field's cancelling can leave a place unestimated.
    static func confidence(at sample: SIMD3<Float>, sources: [SupplyAir], space: AirflowSpace) -> AirflowPointConfidence {
        guard !sources.isEmpty else { return .estimated }
        // A grille sits on a surface and may be inside a piece of furniture's box, which its air leaves; neither
        // is in its way. A fan line that ends at a wall or on furniture stops just in front of it, and that wall
        // or furniture is in the way of what lies behind.
        let all = sources.flatMap { supply in
            [(supply.grille, AirflowConstants.mountingSurfaceToleranceMeters, AirflowConstants.ventInsideObjectToleranceMeters)]
                + supply.alongFan.map { ($0, Float(0), Float(0)) }
        }
        var isSeen = false
        for (source, skipped, tolerance) in all where !space.isBehindAWall(sample, from: source, ignoringFirstMeters: skipped) {
            if !space.isHiddenByClosedBody(sample, from: source, sourceTolerance: tolerance) { return .estimated }
            isSeen = true
        }
        return isSeen ? .lessSure : .notEstimated
    }

    /// Where one supply's air is drawn: about every half meter along each of its fan lines, and each line's end.
    static func airPlaces(of lines: [AirflowStreamline]) -> [SIMD3<Float>] {
        lines.flatMap { line -> [SIMD3<Float>] in
            let points = line.points.map(\.simd)
            let every = stride(from: AirflowConstants.airPlaceEveryPoints, to: points.count, by: AirflowConstants.airPlaceEveryPoints).map { points[$0] }
            return every + (points.last.map { [$0] } ?? [])
        }
    }
}
