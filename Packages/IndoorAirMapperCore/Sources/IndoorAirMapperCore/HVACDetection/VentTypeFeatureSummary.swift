import Foundation
import simd

/// What is known about one candidate, as plain values. No images, no user notes, no IDs: this is
/// all a suggester (rules or a language model) ever sees.
public struct VentFeatureSummary: Equatable, Sendable {
    public struct ImageLabel: Equatable, Sendable {
        /// Ordered weakest to strongest so labels can be sorted. Never shown as a number.
        public enum Strength: String, Codable, Sendable, Comparable, CaseIterable {
            case weak, moderate, strong

            private var rank: Int {
                switch self {
                case .weak: return 0
                case .moderate: return 1
                case .strong: return 2
                }
            }

            public static func < (lhs: Strength, rhs: Strength) -> Bool { lhs.rank < rhs.rank }
        }

        public var name: String
        public var strength: Strength

        public init(name: String, strength: Strength) {
            self.name = name
            self.strength = strength
        }
    }

    public struct NearbyVent: Equatable, Sendable {
        public var type: HVACType
        public var distanceMeters: Double

        public init(type: HVACType, distanceMeters: Double) {
            self.type = type
            self.distanceMeters = distanceMeters
        }
    }

    public var surfaceContext: HVACSurfaceContext
    public var widthMeters: Double?
    public var heightMeters: Double?
    public var heightAboveFloorMeters: Double?
    public var roomHeightMeters: Double?
    /// 0...1 from `GrilleTextureAnalyzer`.
    public var grilleScore: Double?
    /// Strongest first, at most `VentTypeRuleConstants.maximumImageLabels`.
    public private(set) var imageLabels: [ImageLabel]
    /// At most `VentTypeRuleConstants.maximumRecognizedTexts` short strings.
    public private(set) var recognizedText: [String]
    /// Already saved vents in the room, nearest first.
    public var otherVents: [NearbyVent]
    /// Task 60: the label the trained vent detector gave the candidate most often
    /// (`HVACCandidate.shape`). Nil when the detector never saw it; a rectangle counts as no label.
    public var detectedShape: HVACCandidateShape?
    /// Audit VENT-8: the vent model saw it (any shape; its one class since build 93 gives no label).
    public var seenByVentModel = false

    public init(
        surfaceContext: HVACSurfaceContext,
        widthMeters: Double? = nil,
        heightMeters: Double? = nil,
        heightAboveFloorMeters: Double? = nil,
        roomHeightMeters: Double? = nil,
        grilleScore: Double? = nil,
        imageLabels: [ImageLabel] = [],
        recognizedText: [String] = [],
        otherVents: [NearbyVent] = []
    ) {
        self.surfaceContext = surfaceContext
        self.widthMeters = widthMeters
        self.heightMeters = heightMeters
        self.heightAboveFloorMeters = heightAboveFloorMeters
        self.roomHeightMeters = roomHeightMeters
        self.grilleScore = grilleScore
        // A stable sort, so equal strengths keep the order Vision gave them.
        self.imageLabels = Array(
            imageLabels.enumerated()
                .sorted { $0.element.strength != $1.element.strength ? $0.element.strength > $1.element.strength : $0.offset < $1.offset }
                .map(\.element)
                .prefix(VentTypeRuleConstants.maximumImageLabels)
        )
        self.recognizedText = Array(
            recognizedText
                .map(Self.cleanText)
                .filter { !$0.isEmpty }
                .prefix(VentTypeRuleConstants.maximumRecognizedTexts)
        )
        self.otherVents = otherVents
    }

    /// Built from what the review screen already has. Heights come from the room's floor and
    /// ceiling (nil without geometry, never a guess), nearby vents from the saved annotations.
    public init(
        candidate: HVACCandidate,
        score: HVACCandidateScore,
        context: RoomSpatialContext,
        savedVents: [HVACAnnotation],
        imageLabels: [ImageLabel],
        recognizedText: [String]
    ) {
        let center = candidate.center.simd
        let nearby = savedVents
            .map { NearbyVent(type: $0.type, distanceMeters: Double(simd_distance($0.transform.position, center))) }
            .filter { $0.distanceMeters.isFinite && $0.distanceMeters <= VentTypeRuleConstants.nearbyVentListRadiusMeters }
            .sorted { $0.distanceMeters < $1.distanceMeters }
        self.init(
            surfaceContext: score.surfaceContext,
            widthMeters: Double(candidate.widthMeters),
            heightMeters: Double(candidate.heightMeters),
            heightAboveFloorMeters: context.floorY.map { Double(center.y - $0) },
            roomHeightMeters: context.floorY.flatMap { floor in context.ceilingY.map { Double($0 - floor) } },
            grilleScore: candidate.meanGrilleScore,
            imageLabels: imageLabels,
            recognizedText: recognizedText,
            otherVents: Array(nearby.prefix(VentTypeRuleConstants.maximumNearbyVents))
        )
        if candidate.seenByDetector > 0, candidate.shape != .rectangle {
            detectedShape = candidate.shape
        }
        seenByVentModel = candidate.seenByDetector > 0
    }

    /// Task 60: the detector's label, or nil for none and for a rectangle.
    var detectorLabel: HVACCandidateShape? {
        guard let detectedShape, detectedShape != .rectangle else { return nil }
        return detectedShape
    }

    /// Task 60: what the detector's label names, in a few words.
    static func shapeWords(_ shape: HVACCandidateShape) -> String {
        switch shape {
        case .square: return "a square ceiling diffuser"
        case .round: return "a round diffuser"
        case .slot: return "a slot diffuser"
        case .floor: return "a floor register"
        case .wall: return "a wall grille"
        case .fan: return "a bathroom fan"
        case .rectangle: return "a rectangle"
        }
    }

    /// Text recognized in a camera image can be anything, so it is flattened to one short line and
    /// stripped of percent signs before any suggester or prompt sees it.
    private static func cleanText(_ text: String) -> String {
        let flattened = text
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .replacingOccurrences(of: "%", with: "")
            .replacingOccurrences(of: "\"", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(flattened.prefix(VentTypeRuleConstants.maximumRecognizedTextLength))
    }

    /// Plain English, deterministic, with "." decimals whatever the device region. The grille score
    /// is given as a word, never as a number, so no model output can echo it as a probability.
    public var promptDescription: String {
        var lines: [String] = []
        lines.append("Surface: \(Self.surfaceWords(surfaceContext)).")
        if let width = widthMeters, let height = heightMeters, width.isFinite, height.isFinite {
            var size = "Size: about \(Self.meters(width)) by \(Self.meters(height))"
            if let aspect = VentTypeRules.aspectRatio(width: width, height: height) {
                if aspect <= VentTypeRuleConstants.squareAspectRange.upperBound {
                    size += ", roughly square"
                } else if aspect >= VentTypeRuleConstants.linearMinimumAspectRatio {
                    size += ", long and narrow"
                }
            }
            lines.append(size + ".")
        } else {
            lines.append("Size: not known.")
        }
        if let above = heightAboveFloorMeters, above.isFinite {
            var height = "Height: \(Self.meters(above)) above the floor"
            if let room = roomHeightMeters, room.isFinite { height += " in a room \(Self.meters(room)) tall" }
            lines.append(height + ".")
        } else {
            lines.append("Height above the floor: not known.")
        }
        if let strength = VentTypeRules.grilleStrength(grilleScore) {
            lines.append("Grille-like stripes inside the rectangle: \(strength.rawValue).")
        } else {
            lines.append("Grille-like stripes inside the rectangle: not known.")
        }
        if let label = detectorLabel {
            lines.append("Vent detector: \(Self.shapeWords(label)).")
        }
        if imageLabels.isEmpty {
            lines.append("What the image looks like: no labels.")
        } else {
            let labels = imageLabels.map { "\($0.name.replacingOccurrences(of: "_", with: " ")) (\($0.strength.rawValue))" }
            lines.append("What the image looks like: \(labels.joined(separator: ", ")).")
        }
        if recognizedText.isEmpty {
            lines.append("Text seen in the image: none.")
        } else {
            lines.append("Text seen in the image: \(recognizedText.map { "\"\($0)\"" }.joined(separator: ", ")).")
        }
        if otherVents.isEmpty {
            lines.append("Vents already saved nearby: none.")
        } else {
            let vents = otherVents.map { "\(Self.typeWords($0.type)) about \(Self.fixed($0.distanceMeters, digits: 1)) m away" }
            lines.append("Vents already saved nearby: \(vents.joined(separator: ", ")).")
        }
        return lines.joined(separator: "\n")
    }

    static func typeWords(_ type: HVACType) -> String {
        switch type {
        case .supply: return "supply"
        case .returnAir: return "return"
        case .exhaust: return "exhaust"
        case .unknown: return "unknown type"
        }
    }

    private static func surfaceWords(_ context: HVACSurfaceContext) -> String {
        switch context {
        case .ceiling: return "ceiling"
        case .upperWall: return "upper part of a wall"
        case .lowerWall: return "lower part of a wall"
        case .floor: return "floor"
        case .furnitureHeightSurface: return "a surface at furniture height facing up"
        case .unknown: return "not known"
        }
    }

    private static func meters(_ value: Double) -> String { "\(fixed(value, digits: 2)) m" }

    private static func fixed(_ value: Double, digits: Int) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
