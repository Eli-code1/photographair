import Foundation

/// What readers of an export must know about how exact the stored positions are.
/// The numbers come from the constants, so the text cannot drift away from the code.
public enum ScanAccuracyNotes {
    static let exampleDistancesMeters: [Float] = [4, 8]

    /// Plain text for the README of an export, and the same text as in docs/AR-SESSION-RULES.md.
    public static func exportReadmeSection() -> String {
        let position = centimeters(WorldFrameConstants.heldTriggerPositionMeters)
        let yaw = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), WorldFrameConstants.heldTriggerYawDegrees)
        let examples = exampleDistancesMeters.map { distance in
            let error = WorldFrameConstants.worstCasePositionErrorMeters(atDistanceFromOrigin: distance)
            return "\(centimeters(error)) cm at \(Int(distance)) m"
        }.joined(separator: ", ")
        let stablePosition = Int((WorldFrameConstants.stablePositionToleranceMeters * 1000).rounded())
        let stableYaw = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), WorldFrameConstants.stableYawToleranceDegrees)
        let stableReadings = WorldFrameConstants.requiredStableReadings
        let tolerance = Int((ScanAlignmentConstants.toleranceMeters * 100).rounded())
        // The line review of 2026-12-16: the share and the median the check asks for today (rule 2), not rule 1's 10 percent.
        let fraction = Int((ScanAlignmentRule.ofToday.minimumShare * 100).rounded())
        let median = Int((ScanAlignmentRule.ofToday.largestMedianMeters * 100).rounded())
        let count = ScanAlignmentConstants.minimumAgreeingCount
        let floorTolerance = Int((ScanAlignmentConstants.floorToleranceMeters * 100).rounded())
        let floorSamples = ScanAlignmentConstants.minimumFloorSampleCount
        let directions = ScanAlignmentConstants.minimumWallDirections
        let margin = Int((ScanAlignmentConstants.openingMarginMeters * 100).rounded())
        let smallestShift = String(format: "%g", locale: Locale(identifier: "en_US_POSIX"), TrueFloorShift.smallestOfTheMedianMeters * 100)
        let largestShift = Int((TrueFloorShift.largestMeters * 100).rounded())

        return """
        Position accuracy

        Positions of samplers, vents, measurements, and reference points were determined by LiDAR \
        raycasts in the coordinate frame of the room scan. They are estimates, not survey measurements.

        While annotations are placed, the app keeps the coordinate frame on the frame of the scan. \
        When a scan ends, the app sets a marker on the origin of the scan. \
        After the scan, and whenever the app comes back to the foreground, it puts the frame back \
        to within \(stablePosition) mm and \(stableYaw) degrees about the vertical axis before anything can be placed. \
        Afterwards, when the marker is found off by more than \(position) cm or \(yaw) degrees, \
        the app puts the frame back on the marker by itself. Placing closes while it does and opens again after \
        \(stableReadings) readings in a row within \(stablePosition) mm and \(stableYaw) degrees, with no new position \
        check against the room model. Smaller differences are not acted on. \
        So a position can be off by up to \(position) cm plus \
        the distance from the origin of the scan times the tangent of \(yaw) degrees: \(examples) \
        from the origin. The origin of the scan is where the iPad was when the scan started. \
        The error of the LiDAR raycast itself, usually a few centimeters, comes on top. \
        On a later visit the iPad finds the room with the map saved at the scan, which can land about 10 cm off, so \
        every check measures the walls and the floor and moves the frame back onto the scan's own frame when that \
        measurement is strong, and frameAlignment in a position's provenance says whether that was done, by how much, \
        and how sure it was.

        After every scan the app checks whether the room model lines up with positions from the \
        camera. Points on walls that the depth sensor measured must lie within \(tolerance) cm of a wall, door, window, or \
        opening of the room model: at least \(fraction) percent of them and at least \(count) of them, \
        with half of them within \(median) cm, and the same share of the samples on the walls of every direction, with walls of at least \
        \(directions) directions. A position whose ray meets a wall inside a door, a window, or an \
        opening of the room model, or within \(margin) cm of one, is left out: a door can sit back in its \
        frame, stand open, or be glass. The file counts them per direction (inOpeningCount). A \
        direction of walls may have less than its share when it still has a quarter of its positions on its walls, \
        the walls opposite to it do not fail too, and walls of two directions at least 45 degrees apart have their \
        share: then things stand in front of those walls, and the file marks the direction with isCluttered. A room \
        model that is shifted moves both walls of one axis off, and one that is turned moves all of them. After a scan, \
        two walls that face each other may both fail and be marked when each still has a quarter on it and at most a \
        quarter of the positions that miss it lie behind it, since a shift puts one of them behind its wall, as long \
        as a clean wall stands on the other axis and the walls show no turn. After a scan, a direction is also marked \
        when it has its share once the positions that miss it and lie in or just over a piece of furniture of the \
        room model are left out; the counts in the file still include them. For every direction the file keeps how many positions lie \
        in front of and behind its walls (inFrontCount, behindCount) and how far in the median \
        (inFrontMedianMeters, behindMedianMeters). The floor that the camera finds must be within \(floorTolerance) cm of \
        the height of the floor of the room model. The floor is compared when at least \(floorSamples) positions \
        on it were seen. When that many lie at the floor of the room model, they are the floor, and a level under it \
        (steps going down, a sunken area, the reflections in a glossy floor) is counted in underFloorSampleCount. When it was not compared, floorWasJudged is false in the file and the \
        verdict comes from the walls alone. The same check is repeated with the saved room \
        model whenever the app was interrupted or tracking was lost, before anything can be placed \
        again. When those checks pass and the median of the floor they found on a visit lies between \(smallestShift) and \
        \(largestShift) cm higher or lower than the check of the scan found it, the camera view draws the samplers and \
        vents of the room shifted up or down by that difference for the visit; the stored positions \
        and this export are not changed. The result of the check after the scan is in \
        scan-alignment.json of each room. When the end of a scan measured the room model lying off the scan's own frame, that file keeps how far as scanFrameOffset (a turn about the vertical axis and a shift on the floor plan, from the scan's frame to the room model; positions taken with the camera lie in the scan's frame), and scanFrameMeasured says how that measurement came out. Positions placed by hand in Review in 3D lie in the scan's frame too. \
        Read it before trusting positions relative to the room model:

        verdict "aligned": the room model and the positions line up.
        verdict "suspect" with userOverride true: the check failed and the user continued anyway. \
        Positions may not line up with the room model.
        verdict "insufficientData" with acknowledgedUnchecked true: the check could not be made and \
        the user continued. Whether positions line up with the room model is not known.
        """
    }

    private static func centimeters(_ meters: Float) -> Int {
        Int((meters * 100).rounded())
    }
}
