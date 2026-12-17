import Foundation
import simd

/// A suggested sampler spot from the written guidance. It is advice: never saved as an annotation by itself.
public struct PlacementGuidanceSuggestion: Codable, Equatable, Sendable, Identifiable {
    /// Deterministic from the room and the position.
    public var id: UUID
    /// "Best spot", "Best available spot", or "Also good".
    public var label: String
    /// Where the sampler's base would stand, world meters. The ghost marker goes here.
    public var basePosition: CodableVector3
    public var intakePosition: CodableVector3
    /// Nil for a floor spot on a stand.
    public var supportingObjectID: UUID?
    /// "floor" or "top of F1 table".
    public var surface: String
    public var baseHeightAboveFloorMeters: Double
    public var intakeHeightAboveFloorMeters: Double
    /// True for a floor spot: the stand must hold the intake at `intakeHeightAboveFloorMeters`.
    public var needsStand: Bool
    /// One sentence built from the measured facts of the spot's strongest principles.
    public var sentence: String
    /// Every principle with its measured value, mark, and sentence, for "Why here?".
    public var whyHere: [PlacementPrincipleCheck]
    /// Principles marked weak for this spot, in principle order.
    public var weaknesses: [PlacementPrinciple]
    /// Rules that were relaxed to find any spot, in the order they were relaxed.
    public var relaxedPrinciples: [PlacementPrinciple]
    /// "No tripod needed" on the furniture top kept as the alternative when a tripod is available. Nil otherwise.
    public var note: String?
    /// Which way the sampler should face (guidance version 4). Nil in suggestions made before it.
    public var facing: PlacementFacingAdvice?

    /// The suggested facing as a turn about world up from +Z. Nil when none is suggested. A value of
    /// exactly 0 is a real facing (straight along +Z), never "not set".
    public var facingYawRadians: Float? { facing?.yawRadians }
}

public struct PlacementGuidanceResult: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var roomID: UUID
    public var guidanceName: String
    public var guidanceVersion: Int
    /// Whether the suggestions were computed for a sampler on a tripod (true) or without one (false).
    public var standAvailable: Bool
    /// Best first, at most `maximumSuggestions`.
    public var suggestions: [PlacementGuidanceSuggestion]
    /// Rules relaxed for this room, in the order they were relaxed. Empty when none was.
    public var relaxedPrinciples: [PlacementPrinciple]
    /// What the room lacked, in plain sentences.
    public var notKnown: [String]
    public var summary: String
    /// The fixed note shown under every suggestion.
    public var note: String
    public var generatedAt: Date
}

/// What is recorded with a suggestion that the user accepted (kept in `AnnotationProvenance.suggestion`).
public struct PlacementSuggestionRecord: Codable, Hashable, Sendable {
    public var guidanceName: String
    public var guidanceVersion: Int
    /// Principle numbers that were relaxed for this suggestion.
    public var relaxedPrinciples: [Int]
    /// Always true: the app suggested the position and the user confirmed it.
    public var suggestedByAppConfirmedByUser: Bool
    /// Review of task 96, L7: how far the sampler stands from the suggested spot, in meters along x, y and z, added up
    /// over every move since it was placed there, so many small moves count as one long one. Nil in older files (they
    /// count from their next move on).
    public var offsetFromSuggestedSpot: CodableVector3?

    public init(guidanceName: String, guidanceVersion: Int, relaxedPrinciples: [Int], suggestedByAppConfirmedByUser: Bool = true, offsetFromSuggestedSpot: CodableVector3? = nil) {
        self.guidanceName = guidanceName
        self.guidanceVersion = guidanceVersion
        self.relaxedPrinciples = relaxedPrinciples
        self.suggestedByAppConfirmedByUser = suggestedByAppConfirmedByUser
        self.offsetFromSuggestedSpot = offsetFromSuggestedSpot
    }
}

/// A picked spot: as measured and ranked, as suggested (moved by `PlacementGuidanceAdvisor.centered`), and its facing.
struct PlacementGuidancePick {
    let measured: PlacementGuidanceSpot
    let spot: PlacementGuidanceSpot
    let facing: PlacementFacingAdvice
}

/// Applies the written placement guidance to a scanned room: candidate spots, a height for each, removal, relaxation,
/// ranking, and three picks that are apart. Deterministic: the same room always gives the same suggestions.
public enum PlacementGuidanceAdvisor {
    public static let note = "A suggestion from general practice for room air sampling. It is not a measurement and not proven for every room. You decide."
    public static let noVentsSentence = "Mark the vents for a better suggestion: with none marked, it leaves out the air supply."
    public static let noSupplySentence = "No supply vent is marked, so the suggestion leaves out the supply air stream."
    public static let noReturnSentence = "No return or exhaust is marked, so the suggestion leaves out the way air leaves the room."

    public static func advise(
        roomID: UUID,
        geometry: RoomGeometry?,
        annotations: RoomAnnotations,
        samplerKind: String?,
        standHeightRange: PlacementHeightRange? = nil,
        standAvailable: Bool = true,
        guidance g: PlacementGuidance = .generalGuidance,
        now: Date
    ) -> PlacementGuidanceResult {
        var work = PlacementGuidanceMeasure.Work()
        return evaluate(
            roomID: roomID, geometry: geometry, annotations: annotations, samplerKind: samplerKind,
            standHeightRange: standHeightRange, standAvailable: standAvailable, guidance: g, now: now, work: &work
        )
    }

    /// `advise` with a count of the costly work done, for the performance test.
    static func evaluate(
        roomID: UUID,
        geometry: RoomGeometry?,
        annotations: RoomAnnotations,
        samplerKind: String?,
        standHeightRange: PlacementHeightRange?,
        standAvailable: Bool = true,
        guidance g: PlacementGuidance,
        now: Date,
        work: inout PlacementGuidanceMeasure.Work,
        floorFallback: Bool = false
    ) -> PlacementGuidanceResult {
        // A type with no mount for a tripod (an AerosolSense) is always asked for as without one,
        // whatever the switch says. It stands on furniture tops, and on the floor only when no top
        // fits (`floorFallback`), with its intake then allowed below breathing height.
        let canStand = g.canStandOnAStand(samplerKind)
        let standAvailable = standAvailable && canStand
        func result(_ suggestions: [PlacementGuidanceSuggestion], relaxed: [PlacementPrinciple], notKnown: [String], summary: String) -> PlacementGuidanceResult {
            PlacementGuidanceResult(
                schemaVersion: SchemaVersion.current, roomID: roomID, guidanceName: g.name, guidanceVersion: g.version,
                standAvailable: standAvailable, suggestions: suggestions, relaxedPrinciples: relaxed, notKnown: notKnown, summary: summary, note: note, generatedAt: now
            )
        }
        guard let room = PlacementGeometry(geometry: geometry, annotations: annotations) else {
            return result([], relaxed: [], notKnown: [], summary: PlacementGuidanceText.scanFirst)
        }
        let sampler = SamplerDimensions.entry(for: samplerKind)
        let footprint = PlacementSamplerFootprint.forKind(samplerKind)
        let spots = PlacementCandidateGenerator
            // Without a tripod a floor spot only needs room for the device itself.
            .allCandidates(in: room, footprint: footprint, floorClearanceRadius: standAvailable ? Float(g.standFootprintDiameterMeters / 2) : 0)
            .filter { canStand || floorFallback || $0.supportingObject != nil }
            .compactMap {
                PlacementGuidanceMeasure.spot(for: $0, in: room, sampler: sampler, standHeightRange: standHeightRange, standAvailable: standAvailable, guidance: g)
            }
        // Marks only: the sentences are built for the picked spots below.
        let context = PlacementGuidanceMeasure.Context(room: room, guidance: g)
        work.airWayTests += context.airWaySearchTests
        var evaluated: [(spot: PlacementGuidanceSpot, checks: [PlacementPrincipleCheck])] = []
        evaluated.reserveCapacity(spots.count)
        for spot in spots {
            evaluated.append((spot, PlacementGuidanceMeasure.checks(for: spot, context: context, sampler: sampler, guidance: g, text: false, work: &work)))
        }
        let notKnown = notKnownSentences(room: room, sampler: sampler, g)

        let order = standAvailable ? g.relaxationOrder : g.relaxationOrderWithoutStand
        // Breathing height is relaxed only without a tripod, only for furniture tops, and only down to the lowest intake.
        let lowest = g.lowestFurnitureIntakeWithoutStandMeters
        let allows: (Int, PlacementPrinciple) -> Bool = { index, principle in
            guard principle == .breathingHeight else { return true }
            let spot = evaluated[index].spot
            if floorFallback, spot.candidate.supportingObject == nil { return true }
            return !standAvailable && spot.candidate.supportingObject != nil && spot.intakeHeightAboveFloorMeters >= lowest - 1e-9
        }
        let relaxation = relax(evaluated.map(\.checks), order: order, allows: allows)
        let kept = relaxation.kept.map { evaluated[$0] }
        // Relaxing is cumulative, but only the rules that a remaining spot actually breaks are named, so the user is
        // not told that rules were relaxed which made no difference.
        let relaxed = relaxation.relaxed.filter { principle in
            kept.contains { $0.checks.contains { $0.principle == principle && $0.mark == .notSuggested } }
        }
        if kept.isEmpty, !canStand, !floorFallback {
            return evaluate(roomID: roomID, geometry: geometry, annotations: annotations, samplerKind: samplerKind, standHeightRange: standHeightRange,
                            standAvailable: false, guidance: g, now: now, work: &work, floorFallback: true)
        }
        guard !kept.isEmpty else {
            let summary = spots.isEmpty
                ? PlacementGuidanceText.noSpotFits
                : whyNothing(evaluated, order: order, allows: allows, room: room, standAvailable: standAvailable, g)
            return result([], relaxed: [], notKnown: notKnown, summary: summary)
        }
        // A spot that breaks fewer relaxed rules comes first, whatever its rank: a relaxed rule counts as weak in the
        // rank, so without this a spot in a doorway or in a supply's stream could win on other points over a spot that
        // keeps the rule (audit PLACE-5). The rank orders spots that break as many.
        let ranked = kept
            .map { entry in (entry.spot, entry.checks.map { relax($0, relaxed: relaxed, g) }, entry.checks.filter { $0.mark == .notSuggested }.count) }
            .map { (spot: $0.0, checks: $0.1, broken: $0.2, rank: rankValue($0.1, g)) }
            .sorted { lhs, rhs in
                if lhs.broken != rhs.broken { return lhs.broken < rhs.broken }
                return lhs.rank != rhs.rank ? lhs.rank > rhs.rank : PlacementCandidateGenerator.isBefore(lhs.spot.basePosition, rhs.spot.basePosition)
            }
        // Task 148 review: each spot is moved by `centered` before it is suggested, so the rules a move can break (the
        // spacing between suggestions, the distance from walls, vents, doors and other samplers, free air) are checked
        // again where the spot ends up. A moved spot that breaks a rule that was not relaxed is left out like any
        // failing candidate, and the next one in rank is tried.
        let relaxedRules = Set(relaxation.relaxed)
        func place(_ spot: PlacementGuidanceSpot, relaxed allowed: Set<PlacementPrinciple>) -> PlacementGuidancePick? {
            let facing = PlacementFacing.advise(intake: spot.intakePosition, supportingObjectID: spot.candidate.supportingObject?.object.id, samplerKind: samplerKind, room: room, guidance: g)
            let moved = centered(spot, yaw: facing.yawRadians, samplerKind: samplerKind)
            if moved.basePosition != spot.basePosition || moved.intakePosition != spot.intakePosition {
                let checks = PlacementGuidanceMeasure.checks(for: moved, context: context, sampler: sampler, guidance: g, text: false, work: &work)
                guard checks.allSatisfy({ $0.mark != .notSuggested || allowed.contains($0.principle) }) else { return nil }
            }
            return PlacementGuidancePick(measured: spot, spot: moved, facing: facing)
        }
        let maximumMove = centeringDistance(samplerKind: samplerKind)
        var picked = pickSpaced(
            ranked.map(\.spot), count: g.maximumSuggestions, spacing: Float(g.minimumSpacingBetweenSuggestionsMeters), maximumMove: maximumMove,
            place: { place($0, relaxed: relaxedRules) }
        )
        // With a tripod the best spots are usually on a stand. One furniture top that breaks no "not suggested" rule is
        // kept as the last pick, so the user sees the choice that needs no tripod. It is a different kind of pick, so
        // the spacing between picks does not apply to it. Moved, it still breaks none.
        var alternative: PlacementGuidancePick?
        if standAvailable, !picked.isEmpty, !picked.contains(where: { $0.spot.candidate.supportingObject != nil }) {
            let passing = Set(evaluated.filter { !$0.checks.contains { $0.mark == .notSuggested } }.map(\.spot.basePosition))
            var tries = 0
            for entry in ranked where entry.spot.candidate.supportingObject != nil && passing.contains(entry.spot.basePosition) {
                guard tries < maximumPlacingTries else { break }
                tries += 1
                if let pick = place(entry.spot, relaxed: []) {
                    alternative = pick
                    break
                }
            }
            if let alternative {
                picked = Array(picked.prefix(max(g.maximumSuggestions - 1, 1))) + [alternative]
            }
        }
        let lowIntakeRelaxed = relaxed.contains(.breathingHeight)
        let suggestions = picked.enumerated().map { index, pick in
            let spot = pick.spot
            // Measured where it is suggested (after the move), so "Why here?" tells about that spot.
            let described = PlacementGuidanceMeasure.checks(for: spot, context: context, sampler: sampler, guidance: g, text: true, work: &work)
            let lowIntake = lowIntakeRelaxed && described.contains { $0.principle == .breathingHeight && $0.mark == .notSuggested }
            // Audit PLACE-9: each suggestion, and the record of an accepted one, names only the relaxed rules it breaks.
            let ownRelaxed = relaxed.filter { principle in described.contains { $0.principle == principle && $0.mark == .notSuggested } }
            // Task 143: the device's body stands on the spot found for it, turned the suggested way.
            var made = suggestion(spot, described.map { relax($0, relaxed: relaxed, g) },
                                  index: index, roomID: roomID, relaxed: ownRelaxed, lowIntake: lowIntake, g)
            if let alternative, pick.measured.basePosition == alternative.measured.basePosition { made.note = PlacementGuidanceText.noTripodNeeded }
            if floorFallback, spot.candidate.supportingObject == nil {
                made.note = PlacementGuidanceText.onTheFloorBelowBreathingHeight(intakeMeters: spot.intakeHeightAboveFloorMeters)
            }
            made.facing = pick.facing
            return made
        }
        let noUsableFurniture = !standAvailable && !kept.contains { $0.spot.candidate.supportingObject != nil }
        // On the floor as a last resort, each row says so; the summary counts the spots as usual.
        let summary = noUsableFurniture && !floorFallback ? PlacementGuidanceText.noFurnitureWithoutStand : PlacementGuidanceText.summary(count: suggestions.count, relaxed: relaxed)
        return result(suggestions, relaxed: relaxed, notKnown: notKnown, summary: summary)
    }

    /// At most this many spots are moved and measured again for one set of picks (and for the alternative), so a room
    /// where every move breaks a rule still gives an answer with bounded work.
    static let maximumPlacingTries = 48

    /// Task 148 review: picks up to `count` spots in rank order, each placed by `place` (moved by `centered` and checked
    /// again there; nil when the moved spot breaks a rule), at least `spacing` apart where they end up. A spot can move
    /// by at most `maximumMove`, so one that is too close to a pick even after the largest move is skipped without
    /// placing it.
    static func pickSpaced(
        _ ranked: [PlacementGuidanceSpot],
        count: Int,
        spacing: Float,
        maximumMove: Float,
        place: (PlacementGuidanceSpot) -> PlacementGuidancePick?
    ) -> [PlacementGuidancePick] {
        var picked: [PlacementGuidancePick] = []
        var tries = 0
        for spot in ranked where picked.count < count {
            guard picked.allSatisfy({ simd_distance($0.spot.basePosition, spot.basePosition) + maximumMove >= spacing }) else { continue }
            guard tries < maximumPlacingTries else { break }
            tries += 1
            guard let pick = place(spot),
                  picked.allSatisfy({ simd_distance($0.spot.basePosition, pick.spot.basePosition) >= spacing }) else { continue }
            picked.append(pick)
        }
        return picked
    }

    /// How far `centered` moves a spot of this sampler type, whichever way it faces. Zero for a type without a drawing.
    static func centeringDistance(samplerKind: String?) -> Float {
        guard let description = SamplerCatalog.description(for: SamplerCatalog.kind(forSamplerType: samplerKind), onTripod: false) else { return 0 }
        let box = SamplerCatalog.boundingBox(of: description.parts)
        let length = simd_length(SIMD2((box.min.x + box.max.x) / 2 - description.intakePoint.x, (box.min.z + box.max.z) / 2 - description.intakePoint.z))
        return length.isFinite ? length : 0
    }

    /// Task 143 (store audit pass 12): a candidate on a top (or on the floor without a tripod) is where the middle of the
    /// device's footprint fits (`PlacementCandidate.position`), but a suggestion and the sampler placed from it are kept
    /// by the intake, and the intake isn't in the middle of the device (an AerosolSense's cap is 3.5 cm forward of the
    /// middle of the unit and 3 cm right, task 148; an Apollo's grille on its front face). So the intake moves by that
    /// offset, turned the suggested way, and the drawn device stands where its footprint was found to fit. The rank
    /// stays the one measured at the spot itself, a few centimetres away, but the rules are checked again where it ends
    /// up (`pickSpaced`, task 148 review).
    /// A spot on a stand is left as it is: the stand's feet were checked.
    static func centered(_ spot: PlacementGuidanceSpot, yaw: Float?, samplerKind: String?) -> PlacementGuidanceSpot {
        guard !spot.onStand, let description = SamplerCatalog.description(for: SamplerCatalog.kind(forSamplerType: samplerKind), onTripod: false) else { return spot }
        let box = SamplerCatalog.boundingBox(of: description.parts)
        let fromIntake = SIMD2((box.min.x + box.max.x) / 2 - description.intakePoint.x, (box.min.z + box.max.z) / 2 - description.intakePoint.z)
        let turn = yaw.flatMap { $0.isFinite ? $0 : nil } ?? 0
        let offset = SIMD2(fromIntake.x * cos(turn) + fromIntake.y * sin(turn), -fromIntake.x * sin(turn) + fromIntake.y * cos(turn))
        guard SpatialMath.isFinite(SIMD3(offset.x, 0, offset.y)) else { return spot }
        let move = SIMD3(-offset.x, 0, -offset.y)
        return PlacementGuidanceSpot(
            candidate: spot.candidate, baseHeightAboveFloorMeters: spot.baseHeightAboveFloorMeters, intakeHeightAboveFloorMeters: spot.intakeHeightAboveFloorMeters,
            onStand: spot.onStand, basePosition: spot.basePosition + move, intakePosition: spot.intakePosition + move
        )
    }

    /// When nothing can be suggested: the rule that removed the last candidates. Those are the spots that break the
    /// fewest rules that cannot be relaxed (without a tripod, the furniture tops when there are any); the rule most of
    /// them break is named.
    private static func whyNothing(
        _ evaluated: [(spot: PlacementGuidanceSpot, checks: [PlacementPrincipleCheck])],
        order: [Int],
        allows: (Int, PlacementPrinciple) -> Bool,
        room: PlacementGeometry,
        standAvailable: Bool,
        _ g: PlacementGuidance
    ) -> String {
        let relaxable = order.compactMap(PlacementPrinciple.init(rawValue:))
        let furniture = evaluated.indices.filter { evaluated[$0].spot.candidate.supportingObject != nil }
        if !standAvailable && furniture.isEmpty { return PlacementGuidanceText.noFurnitureWithoutStand }
        let considered = standAvailable ? Array(evaluated.indices) : furniture
        let blockers = considered.map { index in
            (index, evaluated[index].checks.filter { $0.mark == .notSuggested && !(relaxable.contains($0.principle) && allows(index, $0.principle)) }.map(\.principle))
        }
        guard let fewest = blockers.map(\.1.count).min() else { return PlacementGuidanceText.noSpotAfterRelaxing }
        let last = blockers.filter { $0.1.count == fewest }
        let rule = PlacementPrinciple.allCases.max { a, b in
            let countA = last.filter { $0.1.contains(a) }.count
            let countB = last.filter { $0.1.contains(b) }.count
            return countA != countB ? countA < countB : a.rawValue > b.rawValue
        } ?? .breathingHeight
        let what = standAvailable ? "spot" : "table or shelf top"
        var samplerID: String?
        if rule == .otherSources {
            // The placed sampler nearest to most of the last spots.
            let nearest = last.compactMap { entry -> Int? in
                let intake = evaluated[entry.0].spot.intakePosition
                return room.samplers.indices.min { simd_distance(room.samplers[$0], intake) < simd_distance(room.samplers[$1], intake) }
            }
            let counts = Dictionary(nearest.map { ($0, 1) }, uniquingKeysWith: +)
            samplerID = counts.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }.map { room.samplerIDs[$0.key] }
        }
        return PlacementGuidanceText.nothingSuggested(rule: rule, what: what, samplerID: samplerID, standAvailable: standAvailable, g)
    }

    /// The provenance of a sampler the user placed by accepting `suggestion`.
    public static func provenance(accepting suggestion: PlacementGuidanceSuggestion, from result: PlacementGuidanceResult) -> AnnotationProvenance {
        AnnotationProvenance(
            placementMethod: .manualEntry,
            classificationMethod: .userEntered,
            detectionMethod: .notApplicable,
            estimated: true,
            suggestion: PlacementSuggestionRecord(
                guidanceName: result.guidanceName, guidanceVersion: result.guidanceVersion,
                relaxedPrinciples: suggestion.relaxedPrinciples.map(\.rawValue)
            )
        )
    }

    /// Step 3: remove spots that break a "not suggested" rule. If none is left, relax the rules in `order`, one more
    /// each time (cumulative), until some spot is left. Principles outside `order` are never relaxed. Returns the
    /// indices of the spots kept and the rules relaxed; `relaxed` is empty when nothing had to be relaxed or when even
    /// relaxing every rule in the order left no spot.
    /// `allows` says whether a relaxed rule may be relaxed for one spot (breathing height only for furniture tops).
    static func relax(
        _ checksPerSpot: [[PlacementPrincipleCheck]],
        order: [Int],
        allows: (Int, PlacementPrinciple) -> Bool = { _, _ in true }
    ) -> (kept: [Int], relaxed: [PlacementPrinciple]) {
        func allowed(_ relaxed: [PlacementPrinciple]) -> [Int] {
            checksPerSpot.indices.filter { index in
                checksPerSpot[index].allSatisfy { $0.mark != .notSuggested || (relaxed.contains($0.principle) && allows(index, $0.principle)) }
            }
        }
        var relaxed: [PlacementPrinciple] = []
        var kept = allowed(relaxed)
        var steps = order.compactMap(PlacementPrinciple.init(rawValue:))[...]
        while kept.isEmpty, let next = steps.popFirst() {
            relaxed.append(next)
            kept = allowed(relaxed)
        }
        return kept.isEmpty ? ([], []) : (kept, relaxed)
    }

    /// A relaxed rule's "not suggested" becomes a weakness, and its sentence says so.
    private static func relax(_ check: PlacementPrincipleCheck, relaxed: [PlacementPrinciple], _ g: PlacementGuidance) -> PlacementPrincipleCheck {
        guard check.mark == .notSuggested, relaxed.contains(check.principle) else { return check }
        var changed = check
        changed.mark = .weak
        changed.credit = g.weakCredit
        changed.sentence += " No spot in the room met this rule, so the suggestion relaxed it."
        return changed
    }

    /// Internal ranking value. Never encoded, logged, or shown. Principles marked "not known" are left out of both
    /// sides, so they neither help nor hurt.
    static func rankValue(_ checks: [PlacementPrincipleCheck], _ g: PlacementGuidance) -> Double {
        var earned = 0.0
        var total = 0.0
        for check in checks where check.mark != .notKnown {
            let weight = g.weights.weight(of: check.principle)
            earned += weight * check.credit
            total += weight
        }
        return total > 0 ? earned / total : 0
    }

    private static func suggestion(
        _ spot: PlacementGuidanceSpot,
        _ checks: [PlacementPrincipleCheck],
        index: Int,
        roomID: UUID,
        relaxed: [PlacementPrinciple],
        lowIntake: Bool = false,
        _ g: PlacementGuidance
    ) -> PlacementGuidanceSuggestion {
        let weaknesses = checks.filter { $0.mark == .weak }.map(\.principle)
        let label: String
        if index == 0 {
            label = lowIntake || weaknesses.count > g.bestAvailableAboveWeaknessCount ? "Best available spot" : "Best spot"
        } else {
            label = "Also good"
        }
        let surface = spot.candidate.supportingObject.map { "top of the \(PlacementGuidanceText.objectName($0.object.category))" } ?? "floor"
        return PlacementGuidanceSuggestion(
            id: SamplerPlacementAdvisor.deterministicID(roomID: roomID, position: spot.basePosition),
            label: label,
            basePosition: CodableVector3(spot.basePosition),
            intakePosition: CodableVector3(spot.intakePosition),
            supportingObjectID: spot.candidate.supportingObject?.object.id,
            surface: surface,
            baseHeightAboveFloorMeters: PlacementFactsBuilder.rounded(spot.baseHeightAboveFloorMeters),
            intakeHeightAboveFloorMeters: PlacementFactsBuilder.rounded(spot.intakeHeightAboveFloorMeters),
            needsStand: spot.onStand,
            sentence: PlacementGuidanceText.sentence(
                checks: checks, bestAvailable: label == "Best available spot", lowIntake: lowIntake,
                furniture: spot.candidate.supportingObject.map { PlacementGuidanceText.furnitureName($0.object.category) },
                intakeMeters: spot.intakeHeightAboveFloorMeters, g
            ),
            whyHere: checks,
            weaknesses: weaknesses,
            relaxedPrinciples: relaxed,
            note: nil
        )
    }

    private static func notKnownSentences(room: PlacementGeometry, sampler: SamplerDimensions.Entry?, _ g: PlacementGuidance) -> [String] {
        var sentences: [String] = []
        if room.vents.isEmpty {
            sentences.append(noVentsSentence)
        } else {
            // A vent of unknown type is taken as a supply by the stream rule (audit H14), so its own line below says so.
            if !room.vents.contains(where: { $0.type == .supply || $0.type == .unknown }) {
                sentences.append(noSupplySentence)
            }
            if !room.vents.contains(where: { g.ventTypesWhereAirLeaves.contains($0.type) }) {
                sentences.append(noReturnSentence)
            }
            // Audit H14: what was assumed, said calmly; the panel's vent line asks for it.
            for vent in room.vents where vent.type == .unknown {
                sentences.append("The type of \(vent.name) isn't set, so the suggestion takes it as a supply blowing \(vent.assumedThrowIsDown ? "straight down" : "straight out of its face").")
            }
            for vent in room.vents where vent.type == .supply && vent.directionIsAssumed {
                sentences.append("Which way \(vent.name) blows isn't set, so the suggestion takes it as blowing \(vent.assumedThrowIsDown ? "straight down" : "straight out of its face").")
            }
        }
        if room.seats.isEmpty {
            sentences.append("The scan found no seats, so the suggestion leaves out the distance to people.")
        }
        if room.openings.isEmpty {
            sentences.append("No doors or windows were found in the scan, so drafts from them were not considered.")
        }
        if sampler == nil {
            sentences.append("The sampler type is not known, so only floor spots on a stand are suggested.")
        }
        return sentences
    }
}
