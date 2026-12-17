import Foundation
import simd

/// Measures the facts for a room and its candidate spots. Every number is rounded to centimeters once, here, so the
/// structured facts and the text carry exactly the same values.
enum PlacementFactsBuilder {
    static func facts(roomID: UUID, geometry: RoomGeometry?, annotations: RoomAnnotations, samplerKind: String?, maximumCandidates: Int) -> PlacementRoomFacts {
        let footprint = PlacementSamplerFootprint.forKind(samplerKind)
        guard let room = PlacementGeometry(geometry: geometry, annotations: annotations) else {
            var facts = PlacementRoomFacts(
                schemaVersion: SchemaVersion.current, roomID: roomID, isScanned: false, samplerFootprint: footprint,
                floorAreaSquareMeters: nil, ceilingHeightMeters: nil, outline: .notMeasured, wallCount: 0, openings: [],
                furniture: [], vents: [], placedSamplerCount: 0, candidates: [], text: ""
            )
            facts.text = PlacementFactsText.text(for: facts)
            return facts
        }
        let outline: PlacementOutlineSource
        switch room.footprint?.isEstimatedFromWalls {
        case .some(false): outline = .scannedFloor
        case .some(true): outline = .estimatedFromWalls
        case .none: outline = .notMeasured
        }
        // Review 1 of task 143, M8: the distances go the way the air goes, as in the guidance.
        let ways = room.vents.map { PlacementAirWay(vent: $0.position, room: room) }
        let candidates = PlacementCandidateGenerator.select(in: room, footprint: footprint, maximumCount: maximumCandidates)
            .enumerated()
            .map { candidateFacts(id: "C\($0.offset + 1)", $0.element, in: room, ways: ways) }
        var facts = PlacementRoomFacts(
            schemaVersion: SchemaVersion.current,
            roomID: roomID,
            isScanned: true,
            samplerFootprint: footprint,
            floorAreaSquareMeters: room.floorAreaSquareMeters.map(rounded),
            ceilingHeightMeters: room.ceilingY.map { rounded(Double($0 - room.floorY)) },
            outline: outline,
            wallCount: room.wallCorners.count,
            openings: room.openings.map { PlacementDistanceFact(label: $0.label, kind: $0.kind.rawValue, meters: nil) },
            furniture: room.objects.map { labeled in
                let object = labeled.object
                let top = object.transform.position.y + abs(object.dimensions.y) / 2
                return PlacementFurnitureFact(
                    label: labeled.label, category: object.category.lowercased(),
                    topHeightAboveFloorMeters: rounded(Double(top - room.floorY)),
                    isSeat: PlacementGeometry.seatCategories.contains(object.category.lowercased())
                )
            },
            vents: room.vents.map { PlacementVentSummary(label: $0.label, type: $0.type, directionMeasured: $0.measuredDirection != nil) },
            placedSamplerCount: room.samplers.count,
            candidates: candidates,
            text: ""
        )
        facts.text = PlacementFactsText.text(for: facts)
        return facts
    }

    private static func candidateFacts(id: String, _ candidate: PlacementCandidate, in room: PlacementGeometry, ways: [PlacementAirWay]) -> PlacementCandidateFacts {
        let point = candidate.position
        let surface = candidate.supportingObject.map { "top of \($0.label) \($0.object.category.lowercased())" } ?? "floor"
        let vents = zip(room.vents, ways).map { vent, way -> PlacementVentFact in
            let offset = point - vent.position
            let distance = simd_length(offset)
            var tests = 0
            let meters = way.way(to: point, tests: &tests).meters ?? distance
            // Task 143: the nearest of the vent's chosen throws, both of a vent that blows to two sides.
            let angle: Int? = distance > 0 ? vent.measuredDirections.map { direction in
                let cosine = min(max(simd_dot(offset / distance, direction), -1), 1)
                return Int((Double(acos(cosine)) * 180 / .pi).rounded())
            }.min() : nil
            // Audit H14: a vent of unknown type may be a supply, as the guidance takes it.
            let line = vent.type == .supply || vent.type == .unknown
                ? room.lineFromSupply(vent.position, to: point, supportingObjectID: candidate.supportingObject?.object.id)
                : nil
            return PlacementVentFact(label: vent.label, type: vent.type, meters: rounded(Double(meters)), dischargeAngleDegrees: angle, lineFromSupply: line)
        }
        var facts = PlacementCandidateFacts(
            id: id,
            position: CodableVector3(point),
            supportingObjectID: candidate.supportingObject?.object.id,
            surface: surface,
            surfaceHeightAboveFloorMeters: rounded(candidate.surfaceHeightAboveFloorMeters),
            nearestWallMeters: room.nearestWallDistance(point).map { rounded(Double($0)) },
            openings: room.openings.map { PlacementDistanceFact(label: $0.label, kind: $0.kind.rawValue, meters: room.openingDistance(point, $0).map { rounded(Double($0)) }) },
            vents: vents,
            seats: room.seats.map { PlacementDistanceFact(label: $0.label, kind: $0.object.category.lowercased(), meters: room.distance(point, to: $0).map { rounded(Double($0)) }) },
            placedSamplers: room.samplers.enumerated().map { PlacementDistanceFact(label: "P\($0.offset + 1)", kind: "sampler", meters: rounded(Double(simd_distance(point, $0.element)))) },
            lines: []
        )
        facts.lines = PlacementFactsText.lines(for: facts)
        return facts
    }

    /// Centimeters. Adding 0 turns a negative zero into zero so the text never shows "-0.00".
    static func rounded(_ value: Double) -> Double {
        (value * 100).rounded() / 100 + 0
    }
}
