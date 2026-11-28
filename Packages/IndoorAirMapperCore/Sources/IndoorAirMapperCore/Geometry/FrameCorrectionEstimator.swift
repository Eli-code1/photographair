import Foundation
import simd

/// The limits of putting the frame back. Judgments, not measurements: change them here.
public enum FrameCorrectionConstants {
    /// A sample is matched to a wall of the room model that is at most this far away. So a
    /// frame that is off by more is not put back: nothing says which wall a sample belongs to.
    public static let searchDistanceMeters: Float = 0.75
    /// A larger turn is not put back. A half turn or a quarter turn is therefore never proposed.
    public static let largestTurnDegrees: Float = 20
    /// The normals of a sample and of its wall may differ by the largest turn and this much.
    public static let normalSlackDegrees: Float = 5
    public static let minimumMatchedWallSamples = 40
    /// The height is corrected only from the floor itself: the lowest group of level samples
    /// in view, and at least this many of them. Level samples above a lower group are tops of
    /// furniture.
    public static let minimumFloorSamples = 20
    /// A larger change of the height is not made. ARKit keeps gravity and the height well, so
    /// a floor that seems to lie a table's height off is far more likely a table. A wrong
    /// height that gets confirmed is worse than no correction.
    public static let largestHeightShiftMeters: Float = 0.2
    /// After the correction a sample must lie this close to its wall.
    public static let residualLimitMeters: Float = 0.05
    /// So many of the matched samples must, of all together and of every direction of walls.
    public static let minimumShareWithinResidual: Float = 0.8
    /// Both directions on the floor plan must be held by walls. This is the largest ratio
    /// between how strongly the two are held.
    public static let largestConditionNumber: Float = 10
    /// The samples must be spread over the room for the turn to show. This is the smallest
    /// spread (root mean square of the lever arms).
    public static let smallestLeverMeters: Float = 0.3
    public static let iterations = 15
    /// A frame that is off by less than both needs no correction.
    public static let smallestShiftMeters: Float = 0.02
    public static let smallestTurnDegrees: Float = 0.3
    /// Task 118 (the alignment audit's S3): a turn whose standard error is larger than this is left out, and only the
    /// shift is applied. 0.15 degrees moves a point 4 m away by 1 cm, the depth sensor's noise; a turn known worse than
    /// that, from short pieces of wall, does more harm far away than good (1 cm over 0.3 m of wall is 1.9 degrees).
    public static let largestTurnErrorDegrees: Float = 0.15

    /// Task 110, fault 4 of review 5: the share of the samples that must lie within
    /// `residualLimitMeters` of their walls after a correction, of all together and of every
    /// direction. Compared with what the scan's own check found (`share`, nil without it), as the
    /// position check does: 0.8 times that, never more than `minimumShareWithinResidual`, never
    /// less than a quarter. A room with shelves along its walls had about half of its samples on
    /// its walls in its own scan, and a correct correction can't do better than the scan.
    public static func requiredShare(whereTheScanHad share: Double?) -> Float {
        guard let share, share.isFinite else { return minimumShareWithinResidual }
        let scaled = Float(ScanAlignmentConstants.positionCheckShareOfTheScan * share)
        return max(Float(ScanAlignmentConstants.positionCheckSmallestShare), min(minimumShareWithinResidual, scaled))
    }
}

/// The turn about the vertical axis and the shift that bring what the camera sees onto the
/// saved room model.
public struct FrameCorrection: Equatable, Sendable {
    /// Takes a position in the frame of now to where it belongs in the frame of the scan.
    public var transform: simd_float4x4
    /// Turn about the vertical axis.
    public var yawDegrees: Float
    /// By how much the correction moves what the camera sees, measured in the middle of the samples.
    public var shift: SIMD3<Float>
    public var matchedWallSamples: Int
    /// Median distance of the matched samples from their walls after the correction.
    public var residualMeters: Float
    /// Share of the matched samples within `residualLimitMeters` after the correction.
    public var shareWithinResidualLimit: Float
    /// Task 110, fault 3: the places in the list of samples handed to the estimate of the wall
    /// samples it rested on in the end. Only their views do not count as new evidence afterwards
    /// (`FrameVerificationAttempt`). Empty when not known: then every view of the kept samples is
    /// the estimate's.
    public var usedSampleIndices: [Int] = []
    /// Task 118: how many of the matched wall samples each direction of walls had, most first. Empty when not known.
    public var wallSamplesPerDirection: [Int] = []
    /// Task 118 (the alignment audit's S3): the standard error of the turn the fit found, from its own scatter (nil when
    /// not known). Samples of one camera frame share its error, so the real error can be larger; the limit allows for it.
    public var turnErrorDegrees: Float?
    /// True when the turn was left out for its error (`largestTurnErrorDegrees`): `yawDegrees` is 0 and only the shift
    /// is applied; `measuredTurnDegrees` is the turn the fit found.
    public var turnLeftOut = false
    public var measuredTurnDegrees: Float?
    /// The middle of the wall samples, in the frame of before, where `shift` is measured.
    public var middle: SIMD3<Float>?
    /// Task 118 (S4): wall facings whose samples didn't lie on their walls after the fit (shelves along a wall), left
    /// out of the judgment.
    public var facingsLeftOut = 0
    /// Task 118 review: samples well in front of their (agreeing) wall after the fit, taken for furniture along it.
    public var samplesInFrontLeftOut = 0
    /// How each facing of walls held the correction (`ComeBackCorrection.unheldAxes`).
    public var facingSupport: [FacingSupport] = []

    public var movedMeters: Float {
        simd_length(shift)
    }

    /// What `ARSession.setWorldOrigin(relativeTransform:)` needs (`WorldOriginChange`).
    public var worldOriginChange: simd_float4x4 {
        WorldOriginChange.applying(self)
    }

    /// For the recording: "frame put back: shifted 0.231 m, turned 0.2 degrees, 412 wall
    /// samples, residual 0.012 m".
 /// Task 118 (the alignment audit's m4): everything needed to compare two visits: the turn and its error, the
    /// transform's own shift at the origin, the middle of the samples and the shift there, the residual, the samples.
    public var fullLine: String {
        let locale = Locale(identifier: "en_US_POSIX")
        func number(_ value: Float, _ digits: Int = 3) -> String { String(format: "%.\(digits)f", locale: locale, value) }
        func point(_ value: SIMD3<Float>) -> String { "(\(number(value.x)) \(number(value.y)) \(number(value.z)))" }
        let origin = SIMD3<Float>(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
        var line = "turn=\(number(yawDegrees, 2)) degrees turnError=\(turnErrorDegrees.map { number($0, 2) } ?? "unknown") degrees "
            + "origin=\(point(origin)) middle=\(middle.map(point) ?? "unknown") shiftAtMiddle=\(point(shift)) "
            + "residual=\(number(residualMeters)) m wallSamples=\(matchedWallSamples) "
            + "perDirection=\(wallSamplesPerDirection.map(String.init).joined(separator: ",")) facingsLeftOut=\(facingsLeftOut)"
        if turnLeftOut {
            line += " turn left out: measured \(measuredTurnDegrees.map { number($0, 2) } ?? "unknown") degrees, its error over "
                + "\(number(FrameCorrectionConstants.largestTurnErrorDegrees, 2)) degrees"
        }
        return line
    }

    public var recordLine: String {
        let locale = Locale(identifier: "en_US_POSIX")
        return "frame put back: shifted " + String(format: "%.3f", locale: locale, movedMeters) + " m, turned "
            + String(format: "%.1f", locale: locale, yawDegrees) + " degrees, \(matchedWallSamples) wall samples, residual "
            + String(format: "%.3f", locale: locale, residualMeters) + " m"
    }
}

/// Task 129, review 3: an estimate, with whether the turn was held at 0 for it (`FrameCorrectionEstimator.estimateSayingTheTurn`).
public struct FrameCorrectionEstimateWithTheTurn: Equatable, Sendable {
    public var estimate: FrameCorrectionEstimate
    /// True when the free fit's turn was too uncertain (`largestTurnErrorDegrees`) and `estimate` comes from the fit with
    /// the turn held at 0.
    public var turnHeldAtZero: Bool
    /// Review 4: the standard error of the free fit's turn, for a "not needed" too; nil when the fit couldn't tell or the
    /// error couldn't be worked out (3 or fewer samples on the walls, a singular fit).
    public var turnErrorDegrees: Float?

    public init(estimate: FrameCorrectionEstimate, turnHeldAtZero: Bool, turnErrorDegrees: Float? = nil) {
        self.estimate = estimate
        self.turnHeldAtZero = turnHeldAtZero
        self.turnErrorDegrees = turnErrorDegrees
    }

    /// True when the free fit measured its turn well enough: not held at 0, and an error known and at most
    /// `largestTurnErrorDegrees` (0.15 degrees).
    public var turnIsKnown: Bool {
        guard !turnHeldAtZero, let turnErrorDegrees, turnErrorDegrees.isFinite else { return false }
        return turnErrorDegrees <= FrameCorrectionConstants.largestTurnErrorDegrees
    }
}

public enum FrameCorrectionEstimate: Equatable, Sendable {
    case correction(FrameCorrection)
    /// What the camera sees lies on the room model already.
    case notNeeded
    case cannotTell(Reason)

    /// What the user can do about it, nil when looking around is all.
    public var request: WorldFrameTexts.Request? {
        switch self {
        case .cannotTell(.floorNotSeen), .cannotTell(.noFloorInModel):
            return .forTheFloor
        case .cannotTell(.wallsOfOneDirectionOnly), .cannotTell(.tooLittleOfTheRoomSeen), .cannotTell(.tooFewWallSamples):
            return .toLookAround
        case .correction, .notNeeded, .cannotTell:
            return nil
        }
    }

    public enum Reason: String, Equatable, Sendable, Error {
        case tooFewWallSamples
        case floorNotSeen
        case noFloorInModel
        case noWallsInModel
        /// The walls that were seen hold one direction on the floor plan only.
        case wallsOfOneDirectionOnly
        /// The samples lie too close together for a turn to show.
        case tooLittleOfTheRoomSeen
        /// The frame is off by more than the search distance or the largest turn.
        case tooFarOff
        /// After the best fit too many samples do not lie on their walls.
        case samplesDoNotAgree
    }
}

/// A vertical surface that samples are compared with: a wall, door, window, or opening of the
/// room model, or a side of a piece of furniture of the room model.
struct ModelPlane {
    var center: SIMD3<Float>
    /// Unit, horizontal. When `facesOneWay`, it points to the side that can be seen: into the
    /// room for a wall, outward for furniture.
    var normal: SIMD3<Float>
    var facesOneWay: Bool
    /// Unit, horizontal, along the width.
    var along: SIMD3<Float>
    var halfWidth: Float
    var lowest: Float
    var highest: Float
    var isFurniture: Bool
    /// Direction on the floor plan between 0 and pi, the same for a normal and its opposite.
    var axisAngle: Float
    /// A door, a window, or an opening of the room model. The alignment check leaves out
    /// what is seen through or in it (`ScanAlignmentCheck`, task 43).
    var isOpening = false
}

enum RoomModelPlanes {
    static let verticalKinds: Set<SurfaceKind> = [.wall, .door, .window, .opening]
    /// How far in front of a wall the floor is looked for, to tell its inside from its outside.
    static let probeMeters: Float = 0.3

    static func planes(of geometry: RoomGeometry) -> [ModelPlane] {
        walls(of: geometry) + furnitureSides(of: geometry)
    }

    static func floorHeight(of geometry: RoomGeometry) -> Float? {
        geometry.surfaces.filter { $0.kind == .floor }.flatMap(\.worldCorners).map(\.y).filter(\.isFinite).min()
    }

    static func walls(of geometry: RoomGeometry) -> [ModelPlane] {
        let floors = geometry.surfaces.filter { $0.kind == .floor }.map(\.worldCorners)
        return geometry.surfaces.filter { verticalKinds.contains($0.kind) }.compactMap { surface -> ModelPlane? in
            let corners = surface.worldCorners
            guard corners.count == 4, let normal = horizontal(surface.worldNormal) else { return nil }
            let center = (corners[0] + corners[1] + corners[2] + corners[3]) / 4
            guard let along = horizontal(corners[1] - corners[0]) else { return nil }
            let heights = corners.map(\.y)
            var plane = ModelPlane(
                center: center, normal: normal, facesOneWay: false, along: along,
                halfWidth: simd_length(corners[1] - corners[0]) / 2,
                lowest: heights.min() ?? center.y, highest: heights.max() ?? center.y,
                isFurniture: false, axisAngle: axisAngle(of: normal)
            )
            // The inside of a wall is the side on which the floor lies. When the floor lies on
            // both sides (a wall inside the room) or on neither, the wall counts for both.
            let inFront = isAboveAFloor(center + normal * probeMeters, floors: floors)
            let behind = isAboveAFloor(center - normal * probeMeters, floors: floors)
            if inFront != behind {
                plane.facesOneWay = true
                plane.normal = inFront ? normal : -normal
            }
            plane.isOpening = surface.kind != .wall
            return plane
        }
    }

    static func furnitureSides(of geometry: RoomGeometry) -> [ModelPlane] {
        geometry.objects.flatMap { object -> [ModelPlane] in
            let matrix = object.transform.simdMatrix
            let center = SIMD3<Float>(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z)
            guard let xAxis = horizontal(SIMD3(matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z)),
                  let zAxis = horizontal(SIMD3(matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z)) else {
                return []
            }
            let half = SIMD3<Float>(object.dimensions.x, object.dimensions.y, object.dimensions.z) / 2
            let sides: [(normal: SIMD3<Float>, distance: Float, along: SIMD3<Float>, halfWidth: Float)] = [
                (xAxis, half.x, zAxis, half.z), (-xAxis, half.x, zAxis, half.z),
                (zAxis, half.z, xAxis, half.x), (-zAxis, half.z, xAxis, half.x),
            ]
            return sides.map { side in
                ModelPlane(
                    center: center + side.normal * side.distance, normal: side.normal, facesOneWay: true,
                    along: side.along, halfWidth: side.halfWidth,
                    lowest: center.y - half.y, highest: center.y + half.y,
                    isFurniture: true, axisAngle: axisAngle(of: side.normal)
                )
            }
        }
    }

    static func horizontal(_ vector: SIMD3<Float>) -> SIMD3<Float>? {
        let flat = SIMD3<Float>(vector.x, 0, vector.z)
        let length = simd_length(flat)
        guard length.isFinite, length > 1e-6 else { return nil }
        return flat / length
    }

    static func axisAngle(of normal: SIMD3<Float>) -> Float {
        let angle = atan2(normal.z, normal.x)
        if angle < 0 { return angle + .pi }
        return angle >= .pi ? angle - .pi : angle
    }

    private static func isAboveAFloor(_ point: SIMD3<Float>, floors: [[SIMD3<Float>]]) -> Bool {
        floors.contains { corners in
            guard let height = corners.first?.y else { return false }
            let onFloor = SIMD3<Float>(point.x, height, point.z)
            guard let distance = DerivedMetrics.distanceToRectangle(point: onFloor, corners: corners) else { return false }
            return distance < 0.01
        }
    }

    /// Distance from a point to the rectangle of a plane, whatever the plane faces.
    static func distance(from position: SIMD3<Float>, to plane: ModelPlane) -> Float {
        let offset = position - plane.center
        let away = simd_dot(offset, plane.normal)
        let beside = max(abs(simd_dot(offset, plane.along)) - plane.halfWidth, 0)
        let aboveOrBelow = max(plane.lowest - position.y, position.y - plane.highest, 0)
        return (away * away + beside * beside + aboveOrBelow * aboveOrBelow).squareRoot()
    }

    /// The nearest plane that faces the way the sample faces, with the distance from the
    /// sample to its rectangle. Nil when no plane faces that way.
    static func nearest(
        to position: SIMD3<Float>,
        facing normal: SIMD3<Float>,
        among planes: [ModelPlane],
        normalLimitDegrees: Float
    ) -> (index: Int, distance: Float, facing: SIMD3<Float>)? {
        guard let flat = horizontal(normal) else { return nil }
        let limit = cos(normalLimitDegrees * .pi / 180)
        var best: (index: Int, distance: Float, facing: SIMD3<Float>)?
        for (index, plane) in planes.enumerated() {
            let agreement = simd_dot(flat, plane.normal)
            guard agreement >= limit || (!plane.facesOneWay && -agreement >= limit) else { continue }
            let found = distance(from: position, to: plane)
            if found.isFinite, found < (best?.distance ?? .infinity) {
                // A wall with the room on both sides is seen from the side the sample faces.
                best = (index, found, agreement >= 0 ? plane.normal : -plane.normal)
            }
        }
        return best
    }

    /// The way a wall faces on the floor plan, from 0 up to 360 degrees.
    static func facingDegrees(of facing: SIMD3<Float>) -> Double {
        let degrees = Double(atan2(facing.z, facing.x)) * 180 / .pi
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// The smaller angle between two ways of facing, from 0 to 180 degrees.
    static func degreesBetween(_ first: Double, _ second: Double) -> Double {
        let apart = abs(first - second).truncatingRemainder(dividingBy: 360)
        return min(apart, 360 - apart)
    }

    /// The plane that a sample with this position and normal belongs to: the nearest plane
    /// that faces the way the sample faces. Nil when none is within `searchDistance`.
    /// `distance` is positive in front of the plane, on the side of `facing`.
    static func match(
        position: SIMD3<Float>,
        normal: SIMD3<Float>,
        planes: [ModelPlane],
        searchDistance: Float,
        normalLimitDegrees: Float
    ) -> (index: Int, facing: SIMD3<Float>, distance: Float)? {
        guard let flat = horizontal(normal) else { return nil }
        let limit = cos(normalLimitDegrees * .pi / 180)
        var best: (index: Int, facing: SIMD3<Float>, distance: Float)?
        for (index, plane) in planes.enumerated() {
            let agreement = simd_dot(flat, plane.normal)
            let facing: SIMD3<Float>
            if agreement >= limit {
                facing = plane.normal
            } else if !plane.facesOneWay, -agreement >= limit {
                facing = -plane.normal
            } else {
                continue
            }
            let offset = position - plane.center
            let distance = simd_dot(offset, facing)
            guard abs(distance) <= searchDistance,
                  abs(simd_dot(offset, plane.along)) <= plane.halfWidth + searchDistance,
                  position.y >= plane.lowest - searchDistance, position.y <= plane.highest + searchDistance else {
                continue
            }
            if abs(distance) < abs(best?.distance ?? .infinity) {
                best = (index, facing, distance)
            }
        }
        return best
    }
}

/// Works out the correction that brings the live samples onto the room model.
///
/// Method: every sample on a vertical surface is matched to the nearest wall of the model that
/// faces the way the sample faces. Then the turn and the shift are found that make the
/// distances of the samples from their walls smallest (least squares, point to plane). That is
/// repeated with the samples at their new places until nothing moves any more. Samples that
/// stay far from their wall while most lie on theirs are left out (furniture, people). The
/// height comes from the floor.
///
/// The result is a proposal. Only a position check with fresh samples that passes afterwards
/// makes the frame verified.
public enum FrameCorrectionEstimator {
    private struct Pose {
        var yaw: Float = 0
        var shift = SIMD2<Float>(0, 0)

        func apply(_ point: SIMD3<Float>) -> SIMD3<Float> {
            let turned = Self.turn(SIMD2(point.x, point.z), by: yaw)
            return SIMD3(turned.x + shift.x, point.y, turned.y + shift.y)
        }

        func turnOnly(_ vector: SIMD3<Float>) -> SIMD3<Float> {
            let turned = Self.turn(SIMD2(vector.x, vector.z), by: yaw)
            return SIMD3(turned.x, vector.y, turned.y)
        }

        /// A turn about the vertical axis, as `simd_quatf(angle:axis:)` about +y does it.
        static func turn(_ point: SIMD2<Float>, by angle: Float) -> SIMD2<Float> {
            SIMD2(point.x * cos(angle) + point.y * sin(angle), -point.x * sin(angle) + point.y * cos(angle))
        }

        /// The pose after a further turn about `pivot` and a further shift.
        func followed(byTurn angle: Float, about pivot: SIMD2<Float>, shift further: SIMD2<Float>) -> Pose {
            Pose(yaw: yaw + angle, shift: Self.turn(shift - pivot, by: angle) + pivot + further)
        }
    }

    private struct Match {
        var position: SIMD3<Float>
        var facing: SIMD3<Float>
        var distance: Float
        var axisAngle: Float
        /// Where the sample is in the list of wall samples.
        var offset = 0
    }

    /// `scan` is the result of the scan's own check (`scan-alignment.json`), nil when there is
    /// none: the height goes to where that check found the floor, and the share asked of the fit
    /// is compared with its share (task 110).
    ///
    /// Task 118 (the alignment audit's S3): when the turn's standard error is over `largestTurnErrorDegrees`, the fit is
    /// made again with the turn held at 0, and only the shift is applied (`FrameCorrection.turnLeftOut`).
    public static func estimate(samples all: [ScanAlignmentSample], geometry: RoomGeometry, scan: ScanAlignmentResult? = nil) -> FrameCorrectionEstimate {
        estimateSayingTheTurn(samples: all, geometry: geometry, scan: scan).estimate
    }

    /// `estimate`, and whether it came from the fit with the turn held at 0 (task 129, review 3). Then the turn is not
    /// known, whatever the estimate says: a `.notNeeded` of that fit says only that the shift is small.
    public static func estimateSayingTheTurn(samples all: [ScanAlignmentSample], geometry: RoomGeometry,
                                             scan: ScanAlignmentResult? = nil) -> FrameCorrectionEstimateWithTheTurn {
        var freeTurnError: Float?
        let free = estimate(samples: all, geometry: geometry, scan: scan, lockTurn: false, turnErrorOfTheFit: &freeTurnError)
        guard case .correction(let correction) = free, let error = correction.turnErrorDegrees,
              error > FrameCorrectionConstants.largestTurnErrorDegrees else {
            return FrameCorrectionEstimateWithTheTurn(estimate: free, turnHeldAtZero: false, turnErrorDegrees: freeTurnError)
        }
        let shiftOnly: FrameCorrectionEstimate
        var heldTurnError: Float?
        switch estimate(samples: all, geometry: geometry, scan: scan, lockTurn: true, turnErrorOfTheFit: &heldTurnError) {
        case .correction(var correctionOfTheShift):
            correctionOfTheShift.turnLeftOut = true
            correctionOfTheShift.measuredTurnDegrees = correction.yawDegrees
            correctionOfTheShift.turnErrorDegrees = error
            shiftOnly = .correction(correctionOfTheShift)
        case .notNeeded:
            shiftOnly = .notNeeded
        case .cannotTell(let reason):
            shiftOnly = .cannotTell(reason)
        }
        return FrameCorrectionEstimateWithTheTurn(estimate: shiftOnly, turnHeldAtZero: true, turnErrorDegrees: error)
    }

    /// `turnErrorOfTheFit`: the standard error of the turn the fit found, set when the fit got that far (a "not needed" or
    /// a correction), left nil otherwise or when the error can't be worked out (task 129, review 4).
    private static func estimate(samples all: [ScanAlignmentSample], geometry: RoomGeometry, scan: ScanAlignmentResult?, lockTurn: Bool,
                                 turnErrorOfTheFit: inout Float?) -> FrameCorrectionEstimate {
        let samples = all.filter { $0.source == .depth }
        let verticalIndices = all.indices.filter { all[$0].source == .depth && all[$0].isOnVerticalSurface == true }
        let vertical = verticalIndices.map { all[$0] }
        let required = FrameCorrectionConstants.requiredShare(whereTheScanHad: scanShare(scan))
        guard vertical.count >= FrameCorrectionConstants.minimumMatchedWallSamples else {
            return .cannotTell(.tooFewWallSamples)
        }
        let planes = RoomModelPlanes.planes(of: geometry)
        guard planes.contains(where: { !$0.isFurniture }) else { return .cannotTell(.noWallsInModel) }
        guard let modelFloor = RoomModelPlanes.floorHeight(of: geometry) else { return .cannotTell(.noFloorInModel) }
        // The height comes from the floor itself, or it is not corrected at all.
        let floor = ScanAlignmentCheck.floorLevel(of: samples.filter { $0.isOnUpFacingSurface == true })
        guard floor.isSeen, floor.sampleCount >= FrameCorrectionConstants.minimumFloorSamples, let floorHeight = floor.height else {
            return .cannotTell(.floorNotSeen)
        }
        // Task 110: everything placed at the scan sits on the floor as the scan's check found it,
        // not on the floor of the room model, so that is where the floor goes.
        let floorOfTheScan = Float(ScanAlignmentRule.floorOfTheScan(scan) ?? 0)
        let lift = modelFloor + floorOfTheScan - floorHeight
        guard abs(lift) <= FrameCorrectionConstants.largestHeightShiftMeters else {
            // What was taken for the floor is a table or a seat, or the frame is off by more
            // than is plausible. Either way the floor has to be looked at.
            return .cannotTell(.floorNotSeen)
        }

        var pose = Pose()
        for _ in 0..<FrameCorrectionConstants.iterations {
            let matches = matched(vertical, pose: pose, lift: lift, planes: planes)
            guard matches.count >= FrameCorrectionConstants.minimumMatchedWallSamples else {
                return .cannotTell(.tooFewWallSamples)
            }
            switch step(for: matches, lockTurn: lockTurn) {
            case .failure(let reason):
                return .cannotTell(reason)
            case .success(let update):
                pose = pose.followed(byTurn: update.turn, about: update.pivot, shift: update.shift)
                guard abs(pose.yaw) <= (FrameCorrectionConstants.largestTurnDegrees + FrameCorrectionConstants.normalSlackDegrees) * .pi / 180 else {
                    return .cannotTell(.tooFarOff)
                }
                if abs(update.turn) < 0.0001, simd_length(update.shift) < 0.0005 {
                    return result(pose: pose, lift: lift, vertical: vertical, indices: verticalIndices, planes: planes, required: required,
                          turnErrorOfTheFit: &turnErrorOfTheFit)
                }
            }
        }
        return result(pose: pose, lift: lift, vertical: vertical, indices: verticalIndices, planes: planes, required: required,
                          turnErrorOfTheFit: &turnErrorOfTheFit)
    }

    /// The share of the scan's own check, nil when it has no numbers to compare with (as
    /// `ScanAlignmentRule.forThePositionCheck`).
    static func scanShare(_ scan: ScanAlignmentResult?) -> Double? {
        guard let scan, scan.depthSampleCount > 0, scan.sampleCount >= ScanAlignmentConstants.minimumSampleCount,
              scan.agreeingCount >= ScanAlignmentConstants.minimumAgreeingCount else { return nil }
        return Double(scan.agreeingCount) / Double(scan.sampleCount)
    }

    private static func matched(_ vertical: [ScanAlignmentSample], pose: Pose, lift: Float, planes: [ModelPlane]) -> [Match] {
        let normalLimit = FrameCorrectionConstants.largestTurnDegrees + FrameCorrectionConstants.normalSlackDegrees
        // Third review m3: openings are not in the match list, so a sample on the wall beside a door or a window whose plane
        // lies a little nearer is still matched to its wall; only what meets the opening (and its margin) is left out.
        let openings = planes.filter(\.isOpening)
        let surfaces = planes.filter { !$0.isOpening }
        return vertical.enumerated().compactMap { offset, sample -> Match? in
            guard let normal = sample.normal else { return nil }
            var position = pose.apply(sample.position)
            position.y += lift
            guard let found = RoomModelPlanes.match(
                position: position, normal: pose.turnOnly(normal), planes: surfaces,
                searchDistance: FrameCorrectionConstants.searchDistanceMeters, normalLimitDegrees: normalLimit
            ) else {
                return nil
            }
            // What lies on furniture of the room model says nothing about the walls. Task 118 second review M1: nor does
            // what is seen in a door, a window or an opening (a window sits back in its wall, blinds hang in it, a door
            // sits back in its frame, glass shows what is behind it), as the scan's own check already leaves out.
            let plane = surfaces[found.index]
            guard !plane.isFurniture else { return nil }
            // Fourth review m5: along the camera's ray, moved with the sample.
            let viewpoint = sample.viewpoint.map { point -> SIMD3<Float> in
                var moved = pose.apply(point)
                moved.y += lift
                return moved
            }
            let onThePlane = ScanAlignmentSample(position: position, normal: sample.normal, source: sample.source, viewpoint: viewpoint)
            guard !ScanAlignmentCheck.meetsAnOpening(onThePlane, plane: plane, facing: found.facing, openings: openings) else { return nil }
            return Match(position: position, facing: found.facing, distance: found.distance, axisAngle: plane.axisAngle, offset: offset)
        }
    }

    private struct Update {
        var turn: Float
        var shift: SIMD2<Float>
        var pivot: SIMD2<Float>
    }

    /// One step of least squares, with the samples that stay far from their walls left out.
    private static func step(for matches: [Match], lockTurn: Bool = false) -> Result<Update, FrameCorrectionEstimate.Reason> {
        // The matches of each facing of walls, for the robust step.
        let sameFacing = Double(ScanAlignmentConstants.parallelNormalLimitDegrees) / 2
        var groups: [(degrees: Double, members: [Int])] = []
        for (index, match) in matches.enumerated() {
            let degrees = RoomModelPlanes.facingDegrees(of: match.facing)
            if let found = groups.firstIndex(where: { RoomModelPlanes.degreesBetween($0.degrees, degrees) <= sameFacing }) {
                groups[found].members.append(index)
            } else {
                groups.append((degrees, [index]))
            }
        }
        let facingGroups = groups.map(\.members)
        let count = Float(matches.count)
        let pivot = matches.reduce(SIMD2<Float>(0, 0)) { $0 + SIMD2($1.position.x, $1.position.z) } / count
        // Row of a sample: what a small turn and a small shift do to its distance from its wall.
        let rows: [SIMD3<Double>] = matches.map { match in
            let lever = match.facing.x * (match.position.z - pivot.y) - match.facing.z * (match.position.x - pivot.x)
            return SIMD3(Double(lever), Double(match.facing.x), Double(match.facing.z))
        }
        var used = Array(repeating: true, count: matches.count)
        var solution = SIMD3<Double>(0, 0, 0)
        for _ in 0..<4 {
            var normal = simd_double3x3(0)
            var right = SIMD3<Double>(0, 0, 0)
            var hold = simd_double2x2(0)
            var leverSquares = 0.0
            var usedCount = 0.0
            for (index, row) in rows.enumerated() where used[index] {
                normal += simd_double3x3(columns: (row * row.x, row * row.y, row * row.z))
                right -= row * Double(matches[index].distance)
                hold += simd_double2x2(columns: (SIMD2(row.y * row.y, row.y * row.z), SIMD2(row.y * row.z, row.z * row.z)))
                leverSquares += row.x * row.x
                usedCount += 1
            }
            guard usedCount >= Double(FrameCorrectionConstants.minimumMatchedWallSamples) else {
                return .failure(.samplesDoNotAgree)
            }
            // Both directions on the floor plan must be held by walls.
            let mean = (hold.columns.0.x + hold.columns.1.y) / 2
            let spread = ((hold.columns.0.x - hold.columns.1.y) / 2).magnitude
            let root = (spread * spread + hold.columns.0.y * hold.columns.0.y).squareRoot()
            let weakest = mean - root
            guard weakest > 0, (mean + root) / weakest <= Double(FrameCorrectionConstants.largestConditionNumber) else {
                return .failure(.wallsOfOneDirectionOnly)
            }
            if lockTurn {
                // Task 118 (S3): the turn held at 0, only the shift.
                guard abs(hold.determinant) > 1e-12 else { return .failure(.tooLittleOfTheRoomSeen) }
                let shift = hold.inverse * SIMD2(right.y, right.z)
                solution = SIMD3(0, shift.x, shift.y)
            } else {
                guard (leverSquares / usedCount).squareRoot() >= Double(FrameCorrectionConstants.smallestLeverMeters),
                      abs(normal.determinant) > 1e-9 else {
                    return .failure(.tooLittleOfTheRoomSeen)
                }
                solution = normal.inverse * right
            }

            // Task 118 review: per facing of walls, around the median of its own samples. Furniture stands in front of
            // a wall, so a facing with shelves along part of it has its samples in two levels; the median picks the wall's
            // level as long as most of it is on its wall, where the mean of all the facings together (before) pulled the
            // whole facing off and then threw all of it away, leaving its axis unheld.
            let signed = rows.enumerated().map { Double(matches[$0.offset].distance) + simd_dot($0.element, solution) }
            var kept = Array(repeating: false, count: matches.count)
            for group in facingGroups {
                let values = group.filter { used[$0] }.map { signed[$0] }.sorted()
                guard !values.isEmpty else { continue }
                let middle = values[values.count / 2]
                let spread = values.map { abs($0 - middle) }.sorted()
                let scale = max(1.4826 * spread[spread.count / 2], 0.01)
                for index in group { kept[index] = abs(signed[index] - middle) <= 2.5 * scale }
            }
            if kept == used { break }
            used = kept
        }
        guard solution.x.isFinite, solution.y.isFinite, solution.z.isFinite else {
            return .failure(.tooLittleOfTheRoomSeen)
        }
        return .success(Update(turn: Float(solution.x), shift: SIMD2(Float(solution.y), Float(solution.z)), pivot: pivot))
    }

    /// Task 118 (S3): the standard error of the turn, from the least squares of the samples on their walls after the fit:
    /// the scatter of their distances times the inverse of the normal matrix (turn, two shifts). Nil when it can't be told.
    private static func turnError(of inliers: [Match]) -> Float? {
        guard inliers.count > 3 else { return nil }
        let count = Float(inliers.count)
        let pivot = inliers.reduce(SIMD2<Float>(0, 0)) { $0 + SIMD2($1.position.x, $1.position.z) } / count
        var normal = simd_double3x3(0)
        var squares = 0.0
        for match in inliers {
            let lever = match.facing.x * (match.position.z - pivot.y) - match.facing.z * (match.position.x - pivot.x)
            let row = SIMD3(Double(lever), Double(match.facing.x), Double(match.facing.z))
            normal += simd_double3x3(columns: (row * row.x, row * row.y, row * row.z))
            squares += Double(match.distance * match.distance)
        }
        guard abs(normal.determinant) > 1e-12 else { return nil }
        let variance = squares / Double(inliers.count - 3)
        let turnVariance = variance * normal.inverse.columns.0.x
        guard turnVariance.isFinite, turnVariance >= 0 else { return nil }
        return Float(turnVariance.squareRoot() * 180 / .pi)
    }

    private static func result(
        pose: Pose, lift: Float, vertical: [ScanAlignmentSample], indices: [Int], planes: [ModelPlane], required: Float,
        turnErrorOfTheFit: inout Float?
    ) -> FrameCorrectionEstimate {
        let matches = matched(vertical, pose: pose, lift: lift, planes: planes)
        guard matches.count >= FrameCorrectionConstants.minimumMatchedWallSamples else {
            return .cannotTell(.tooFewWallSamples)
        }
        // Of all samples and of the samples of every direction of walls, most must lie on
        // their walls now. Otherwise the fit followed something that is not the walls.
        let limit = FrameCorrectionConstants.residualLimitMeters
        let sameAxis = ScanAlignmentConstants.parallelNormalLimitDegrees / 2 * .pi / 180
        let sameFacing = Double(ScanAlignmentConstants.parallelNormalLimitDegrees) / 2
        // Task 118 (the alignment audit's S4, and its review's M1): judged per facing of walls, as the position check is.
        // Samples well in front of their wall after the fit (more than the check's 10 cm into the room) are furniture
        // along it and are left out of the judgment, as long as most of the facing is on its wall. A facing that still
        // disagrees, or is mostly in front of its wall, is left out when its opposite wall isn't in view; with both walls
        // of an axis in view and one of them not on its wall, nothing tells which one has the furniture: cannot tell.
        let inFront = Float(ScanAlignmentConstants.toleranceMeters)
        // Third review: each facing keeps the signed distances of its samples on or behind its wall after the fit, for its
        // median (`FacingSupport.medianAfter`).
        var facings: [(degrees: Double, axis: Float, all: Int, front: Int, close: Int, distances: [Float], behind: Int)] = []
        var facingOfMatch: [Int] = []
        for match in matches {
            let isClose = abs(match.distance) <= limit
            let isInFront = match.distance > inFront
            let degrees = RoomModelPlanes.facingDegrees(of: match.facing)
            if let index = facings.firstIndex(where: { RoomModelPlanes.degreesBetween($0.degrees, degrees) <= sameFacing }) {
                facings[index].all += 1
                facings[index].front += isInFront ? 1 : 0
                facings[index].close += isClose ? 1 : 0
                if !isInFront { facings[index].distances.append(match.distance) }
                facings[index].behind += match.distance < -limit ? 1 : 0
                facingOfMatch.append(index)
            } else {
                facings.append((degrees, match.axisAngle, 1, isInFront ? 1 : 0, isClose ? 1 : 0, isInFront ? [] : [match.distance],
                                 match.distance < -limit ? 1 : 0))
                facingOfMatch.append(facings.count - 1)
            }
        }
        func axes(of chosen: [Int]) -> [(angle: Float, all: Int)] {
            var axes: [(angle: Float, all: Int)] = []
            for index in chosen {
                if let found = axes.firstIndex(where: { ScanAlignmentCheck.difference($0.angle, facings[index].axis) <= sameAxis }) {
                    axes[found].all += facings[index].all
                } else {
                    axes.append((facings[index].axis, facings[index].all))
                }
            }
            return axes
        }
        func spansTwoAxes(_ axes: [(angle: Float, all: Int)]) -> Bool {
            let apart = ScanAlignmentConstants.minimumAngleBetweenDirectionsDegrees * .pi / 180
            return axes.indices.contains { first in
                axes.indices.contains { ScanAlignmentCheck.difference(axes[first].angle, axes[$0].angle) >= apart - 1e-4 }
            }
        }
        let judged = facings.indices.filter { facings[$0].all >= ScanAlignmentConstants.minimumSamplesPerDirection }
        guard axes(of: judged).count >= ScanAlignmentConstants.minimumWallDirections else {
            return .cannotTell(.wallsOfOneDirectionOnly)
        }
        func agrees(_ index: Int) -> Bool {
            let facing = facings[index]
            let onTheWall = facing.all - facing.front
            guard facing.front * 2 < facing.all, onTheWall > 0 else { return false }
            return Float(facing.close) / Float(onTheWall) >= required
        }
        let agreeing = judged.filter(agrees)
        // Review M1: an opposite pair in view with one of them not on its wall can't say which wall has the furniture.
        for index in judged where !agreeing.contains(index) {
            let hasItsOppositeInView = judged.contains { RoomModelPlanes.degreesBetween(facings[$0].degrees, facings[index].degrees) >= 180 - sameFacing }
            if hasItsOppositeInView { return .cannotTell(.samplesDoNotAgree) }
        }
        let agreeingAxes = axes(of: agreeing)
        guard spansTwoAxes(agreeingAxes) else {
            return .cannotTell(.samplesDoNotAgree)
        }
        let leftInFront = matches.indices.filter { agreeing.contains(facingOfMatch[$0]) && matches[$0].distance > inFront }.count
        let kept = matches.indices.filter { agreeing.contains(facingOfMatch[$0]) && matches[$0].distance <= inFront }.map { matches[$0] }
        let close = kept.filter { abs($0.distance) <= limit }.count
        // As before (task 110, fault 4): of all the wall samples of the facings used, furniture included, the share the
        // scan's own check makes reachable; a fit that leaves far less on the walls than the scan had is refused.
        guard Float(close) / Float(max(kept.count, 1)) >= required, Float(close) / Float(max(kept.count + leftInFront, 1)) >= required else {
            return .cannotTell(.samplesDoNotAgree)
        }

        let middle = vertical.reduce(SIMD3<Float>(0, 0, 0)) { $0 + $1.position } / Float(vertical.count)
        var moved = pose.apply(middle)
        moved.y += lift
        let shift = moved - middle
        let yawDegrees = pose.yaw * 180 / .pi
        guard abs(yawDegrees) <= FrameCorrectionConstants.largestTurnDegrees,
              simd_length(SIMD2(shift.x, shift.z)) <= FrameCorrectionConstants.searchDistanceMeters else {
            return .cannotTell(.tooFarOff)
        }
        // Review 4 of task 129: worked out before the "not needed" return too, so a caller can tell how sure its turn is.
        let turnErrorDegrees = turnError(of: kept.filter { abs($0.distance) <= limit })
        turnErrorOfTheFit = turnErrorDegrees
        if simd_length(shift) < FrameCorrectionConstants.smallestShiftMeters, abs(yawDegrees) < FrameCorrectionConstants.smallestTurnDegrees {
            return .notNeeded
        }
        var transform = simd_float4x4(simd_quatf(angle: pose.yaw, axis: SIMD3(0, 1, 0)))
        transform.columns.3 = SIMD4(pose.shift.x, lift, pose.shift.y, 1)
        let distances = kept.map { abs($0.distance) }.sorted()
        var correction = FrameCorrection(
            transform: transform,
            yawDegrees: yawDegrees,
            shift: shift,
            matchedWallSamples: kept.count,
            residualMeters: distances[distances.count / 2],
            shareWithinResidualLimit: Float(close) / Float(kept.count),
            usedSampleIndices: kept.filter { abs($0.distance) <= limit }.map { indices[$0.offset] },
            wallSamplesPerDirection: axes(of: agreeing).map { axis in
                agreeing.filter { ScanAlignmentCheck.difference(facings[$0].axis, axis.angle) <= sameAxis }
                    .reduce(0) { $0 + facings[$1].all - facings[$1].front }
            }.sorted(by: >)
        )
        correction.turnErrorDegrees = turnErrorDegrees
        correction.middle = middle
        correction.facingsLeftOut = judged.count - agreeing.count
        correction.samplesInFrontLeftOut = leftInFront
        correction.facingSupport = agreeing.map { index in
            let facing = facings[index]
            let sorted = facing.distances.sorted()
            return FacingSupport(degrees: facing.degrees, samples: facing.all - facing.front, medianAfter: sorted.isEmpty ? 0 : sorted[sorted.count / 2],
                                 behindAfter: facing.behind)
        }
        return .correction(correction)
    }
}

/// What is handed to `ARSession.setWorldOrigin(relativeTransform:)`. The one place where that
/// is worked out.
///
/// `setWorldOrigin(relativeTransform: M)` puts the new origin at the pose M, given in the
/// frame of now. A point with the coordinates p in the frame of now has the coordinates
/// inverse(M) * p afterwards.
public enum WorldOriginChange {
    /// For a correction. Its `transform` T takes the frame of now to the frame of the scan,
    /// so inverse(M) must be T, and M is inverse(T).
    public static func applying(_ correction: FrameCorrection) -> simd_float4x4 {
        correction.transform.inverse
    }

    /// For taking a correction back. It undoes `applying`: afterwards every point has the
    /// coordinates it had before the correction.
    public static func takingBack(_ correction: FrameCorrection) -> simd_float4x4 {
        correction.transform
    }

    /// For the monitor: the new origin is where the marker is.
    public static func ontoTheMarker(at markerTransform: simd_float4x4) -> simd_float4x4 {
        markerTransform
    }

    /// Nil when the change has a value that is not a number, or cannot be turned round.
    /// Such a change is never handed to the session.
    public static func checked(_ change: simd_float4x4) -> simd_float4x4? {
        guard WorldFrameDeviation.isFinite(change) else { return nil }
        let determinant = change.determinant
        guard determinant.isFinite, abs(determinant) > 1e-6 else { return nil }
        return change
    }
}
