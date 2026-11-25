import Foundation

/// Root of hvac-candidates.json: the candidates the detector found in a room, kept so the review
/// screen still has them after the app was closed. They are suggestions, not annotations.
public struct HVACCandidatesDocument: Codable, Equatable, Sendable, SchemaVersionedDocument {
    /// Task 52: version 2 adds the look of each picture (`ventLook`). Version 1 files are read as
    /// they are. Task b104: from build 88 no new look is made, so new files have none.
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var roomID: UUID
    public var candidates: [HVACCandidate]
    /// One entry per candidate that has a thumbnail. Files written before thumbnails existed
    /// have none. The images themselves are camera pictures of the room: they stay on the iPad
    /// in candidate-thumbnails/ and are never exported.
    public var thumbnails: [HVACCandidateThumbnailInfo]
    /// Task 33b: candidates the detection saw but never offered (too few or too unsteady
    /// sightings), with the status `seenNotShown`, so a vent added by hand in a later launch can
    /// still be matched to them. Never listed on the review screen. Files written before have none.
    public var unshownCandidates: [HVACCandidate]
    /// Task 58: candidates the user dismissed with the X on their outline during the scan. Not
    /// offered; listed under "Dismissed during the scan", from where "Bring Back" offers them
    /// again. Files written before have none.
    public var dismissedDuringScan: [HVACCandidate]

    public init(
        schemaVersion: Int = HVACCandidatesDocument.currentSchemaVersion,
        roomID: UUID,
        candidates: [HVACCandidate],
        thumbnails: [HVACCandidateThumbnailInfo] = [],
        unshownCandidates: [HVACCandidate] = [],
        dismissedDuringScan: [HVACCandidate] = []
    ) {
        self.schemaVersion = schemaVersion
        self.roomID = roomID
        self.candidates = candidates
        self.thumbnails = thumbnails
        self.unshownCandidates = unshownCandidates
        self.dismissedDuringScan = dismissedDuringScan
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, roomID, candidates, thumbnails, unshownCandidates, dismissedDuringScan
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        roomID = try container.decode(UUID.self, forKey: .roomID)
        candidates = try container.decode([HVACCandidate].self, forKey: .candidates)
        thumbnails = try container.decodeIfPresent([HVACCandidateThumbnailInfo].self, forKey: .thumbnails) ?? []
        unshownCandidates = try container.decodeIfPresent([HVACCandidate].self, forKey: .unshownCandidates) ?? []
        dismissedDuringScan = try container.decodeIfPresent([HVACCandidate].self, forKey: .dismissedDuringScan) ?? []
    }

    public func thumbnail(for candidateID: UUID) -> HVACCandidateThumbnailInfo? {
        thumbnails.first { $0.candidateID == candidateID }
    }

    /// Throws `PersistenceError.corruptFile` for unreadable data and `unsupportedSchemaVersion` for
    /// a file written by a newer app, so a caller never mistakes either for "no candidates".
    public static func decode(from data: Data) throws -> HVACCandidatesDocument {
        let fileName = RoomArtifact.hvacCandidates.fileName
        let document: HVACCandidatesDocument
        do {
            document = try JSONCoding.decoder().decode(HVACCandidatesDocument.self, from: data)
        } catch {
            throw PersistenceError.corruptFile(file: fileName)
        }
        guard document.schemaVersion <= currentSchemaVersion else {
            throw PersistenceError.unsupportedSchemaVersion(found: document.schemaVersion, file: fileName)
        }
        return document
    }

    /// The three candidates of the checked-in fixture `sample-hvac-candidates.json`, for UI tests
    /// and previews (spec §108, §109): two ceiling diffusers and one high wall return grille of the
    /// demo classroom, each seen twice by the vent model (task 89). A test keeps the two in step.
    public static func demo(roomID: UUID) -> HVACCandidatesDocument {
        func candidate(_ idSuffix: String, center: CodableVector3, normal: CodableVector3, width: Float, height: Float) -> HVACCandidate {
            var made = HVACCandidate(
                id: UUID(uuidString: "B3D13A10-0000-4000-8000-0000000000" + idSuffix) ?? UUID(),
                center: center,
                normal: normal,
                widthMeters: width,
                heightMeters: height,
                observationCount: 4,
                positionSpreadMeters: 0.01,
                meanPlaneFitErrorMeters: 0.005,
                meanGrilleScore: 0.8,
                firstSeen: 0,
                lastSeen: 2,
                status: .stable
            )
            // Task 89: the vent model saw them, since only that is offered after a scan.
            made.seenByDetector = 2
            return made
        }
        let down = CodableVector3(x: 0, y: -1, z: 0)
        return HVACCandidatesDocument(roomID: roomID, candidates: [
            candidate("50", center: CodableVector3(x: -2.5, y: 3, z: 0), normal: down, width: 0.61, height: 0.61),
            candidate("51", center: CodableVector3(x: 1.5, y: 3, z: 1.5), normal: down, width: 0.61, height: 0.61),
            candidate("52", center: CodableVector3(x: 3.99, y: 2.4, z: -2), normal: CodableVector3(x: -1, y: 0, z: 0), width: 0.84, height: 0.25),
        ])
    }
}
