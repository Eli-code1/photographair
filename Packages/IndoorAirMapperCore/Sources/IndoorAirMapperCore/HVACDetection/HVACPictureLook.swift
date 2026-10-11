import Foundation

/// Task 41: every number of what a candidate's picture looks like, in one place. Measured on the
/// owner's 125 candidate pictures of one home (vent-type-study.md): 15 of vents, 13 framed pictures.
public enum HVACPictureLookConstants {
    /// Labels of Apple's image classification from this confidence on are kept, at most `maximumLabels`.
    public static let minimumLabelConfidence: Double = 0.15
    public static let maximumLabels = 6
    /// Labels that speak against a vent. Framed pictures got art, decoration, frame (11 of 13) and
    /// painting; the television, the monitors, and the lights got television, consumer_electronics,
    /// light, lamp. A poster got people. None of his 15 vent pictures had any of these at 0.15 or
    /// more. Not here: window (a return of his got it at 0.25), structure, wood_processed, material,
    /// machine, and the musical instruments (his slats got them).
    public static let labelsAgainstAVent: Set<String> = [
        "art", "frame", "painting", "decoration", "illustrations", "television", "consumer_electronics", "light", "lamp",
        "light_bulb", "people",
    ]
    /// The strongest label against counts by degree: nothing at 0.10, all 25 points at 0.50. His
    /// framed pictures read 0.43 to 0.92 but two (0.15, 0.49); a label at 0.44 takes 21 points.
    public static let labelConfidenceForNoPoints: Double = 0.10
    public static let labelConfidenceForAllPoints: Double = 0.50
    public static let pictureLabelPoints = 25
    /// Likeness of feature prints (`HVACLikeness`). Prints of revision 2 have length 1, so their
    /// distances lie between 0 and 2. On his pictures, with the answers of other scans of the same
    /// room as references, the nearest confirmed vent lay 0.53 to 0.85 from a vent and 0.65 to 1.15
    /// from junk; the nearest rejected thing lay 0.65 to 0.95 from a vent and 0.34 to 1.11 from junk.
    public static let likenessPoints = 15
    /// Points for: all at a distance of 0.60 or less to the nearest confirmed vent, none from 0.80.
    public static let forDistanceForAllPoints: Double = 0.60
    public static let forDistanceForNoPoints: Double = 0.80
    /// Points against: all at 0.50 or less to the nearest rejected thing, none from 0.70.
    public static let againstDistanceForAllPoints: Double = 0.50
    public static let againstDistanceForNoPoints: Double = 0.70
    /// Silent below these counts: a few answers say little.
    public static let minimumReferencesFor = 3
    public static let minimumReferencesAgainst = 5
    /// At most this many references, the newest kept. A print of 768 numbers takes about 4 KB in
    /// the answers file, so the prints take at most about 740 KB there.
    public static let maximumReferencesFor = 60
    public static let maximumReferencesAgainst = 120
}

/// One label of Apple's image classification (`VNClassifyImageRequest`) with its confidence 0...1.
public struct HVACVisionLabel: Codable, Hashable, Sendable {
    public var identifier: String
    public var confidence: Double

    public init(identifier: String, confidence: Double) {
        self.identifier = identifier
        self.confidence = confidence
    }
}

/// Apple's image feature print (`VNGenerateImageFeaturePrintRequest`) of a candidate's picture.
/// Only prints of the same revision and count can be compared. In a file the numbers are kept as
/// little endian 32 bit floats in base 64, about 4 KB for 768 numbers instead of about 8 KB as text.
public struct HVACFeaturePrint: Codable, Equatable, Sendable {
    public var revision: Int
    /// How many numbers the print has. A file whose numbers do not match it reads as unusable.
    public var count: Int
    public var values: [Float]

    public init(revision: Int, values: [Float]) {
        self.revision = revision
        count = values.count
        self.values = values
    }

    public var isUsable: Bool {
        count > 0 && values.count == count && values.allSatisfy(\.isFinite)
    }

    public func isComparable(with other: HVACFeaturePrint) -> Bool {
        isUsable && other.isUsable && revision == other.revision && count == other.count
    }

    /// Euclidean distance. Nil when the two cannot be compared.
    public func distance(to other: HVACFeaturePrint) -> Double? {
        guard isComparable(with: other) else { return nil }
        var sum = 0.0
        for index in values.indices {
            let difference = Double(values[index]) - Double(other.values[index])
            sum += difference * difference
        }
        return sum.squareRoot()
    }

    private enum CodingKeys: String, CodingKey {
        case revision, count, values
    }

    /// Never throws for broken numbers: a candidate or an answer must still read. Such a print is
    /// only unusable.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Task 55 (review B, minor 9): without its revision or count a print cannot be compared, so
        // it is read as unusable instead of stopping the whole file.
        guard let revision = (try? container.decodeIfPresent(Int.self, forKey: .revision)) ?? nil,
              let count = (try? container.decodeIfPresent(Int.self, forKey: .count)) ?? nil else {
            self.revision = 0
            self.count = 0
            values = []
            return
        }
        self.revision = revision
        self.count = count
        let text = (try? container.decode(String.self, forKey: .values)) ?? ""
        guard let data = Data(base64Encoded: text), data.count % 4 == 0 else {
            values = []
            return
        }
        values = stride(from: 0, to: data.count, by: 4).map { offset in
            let bits = data[data.index(data.startIndex, offsetBy: offset)..<data.index(data.startIndex, offsetBy: offset + 4)]
                .enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
            return Float(bitPattern: bits)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(revision, forKey: .revision)
        try container.encode(count, forKey: .count)
        var data = Data(capacity: values.count * 4)
        for value in values {
            let bits = value.bitPattern
            data.append(contentsOf: [UInt8(bits & 0xFF), UInt8(bits >> 8 & 0xFF), UInt8(bits >> 16 & 0xFF), UInt8(bits >> 24 & 0xFF)])
        }
        try container.encode(data.base64EncodedString(), forKey: .values)
    }
}

/// What a candidate's picture looks like to Apple's Vision: the labels kept, and the print. Task
/// 52: and to MobileCLIP, its look (`HVACPictureLookScore`), nil without the model.
public struct HVACPictureLook: Equatable, Sendable {
    public var labels: [HVACVisionLabel]
    public var featurePrint: HVACFeaturePrint?
    public var ventLook: Double?
    /// The revision of the prompt vectors that made `ventLook`.
    public var ventLookRevision: String?

    public init(labels: [HVACVisionLabel], featurePrint: HVACFeaturePrint?, ventLook: Double? = nil, ventLookRevision: String? = nil) {
        self.labels = labels
        self.featurePrint = featurePrint
        self.ventLook = ventLook
        self.ventLookRevision = ventLookRevision
    }

    /// The labels from `minimumLabelConfidence` on, best first, at most `maximumLabels`.
    public static func keptLabels(_ labels: [HVACVisionLabel]) -> [HVACVisionLabel] {
        Array(labels
            .filter { $0.confidence.isFinite && $0.confidence >= HVACPictureLookConstants.minimumLabelConfidence }
            .sorted { $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.identifier < $1.identifier }
            .prefix(HVACPictureLookConstants.maximumLabels))
    }

    /// Points against a vent from the strongest label that speaks against one, by degree.
    public static func pointsAgainst(_ labels: [HVACVisionLabel]?) -> Int {
        let strongest = (labels ?? [])
            .filter { HVACPictureLookConstants.labelsAgainstAVent.contains($0.identifier) && $0.confidence.isFinite }
            .map(\.confidence)
            .max()
        guard let strongest else { return 0 }
        let low = HVACPictureLookConstants.labelConfidenceForNoPoints
        let high = HVACPictureLookConstants.labelConfidenceForAllPoints
        let share = min(max((strongest - low) / (high - low), 0), 1)
        return Int((share * Double(HVACPictureLookConstants.pictureLabelPoints)).rounded())
    }
}
