import Foundation
import IndoorAirMapperCore

/// Task 66, point 2: the outlines tapped as vents during the scan, stored at once in the room's
/// files (hvac-scan-marks.json, `HVACScanMarkFiles`). Before, the marks lived only in the overlay
/// and were lost on Continue. The copy here is what the screens read: written through to the file
/// at every tap, so the in-memory store of the UI tests (which hands no file back) works too.
@MainActor
enum HVACScanMarkStore {
    private static var memory: [UUID: [HVACScanMark]] = [:]
    /// The writes of one tap after another, in order.
    private static var lastWrite: Task<Void, Never>?
    /// Audit VENT-17: rooms whose marks file exists and couldn't be read. It is never written over this launch.
    private static var unreadable: Set<UUID> = []

    #if DEBUG
    /// UI tests only: the first seeded test candidate (`HVACCandidatesDocument.demo`) was tapped
    /// during the scan.
    static let seedArgument = "-seedScanMark"
    /// Design A: the same mark, answered "Air goes in" in the chooser during the scan.
    static let seedAnsweredArgument = "-seedScanMarkAnswered"
    static let seededCandidateID = UUID(uuidString: "B3D13A10-0000-4000-8000-000000000050") ?? UUID()
    #endif

    static func marks(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> [HVACScanMark] {
        if let kept = memory[roomID] { return kept }
        // Audit VENT-17: a file that exists and can't be read is kept as it is: this launch's marks stay in memory only.
        var read: [HVACScanMark]
        do {
            read = try await HVACScanMarkFiles.load(store: store, projectID: projectID, roomID: roomID) ?? []
        } catch {
            AppLog.record("hvac", "hvac-scan-marks.json could not be read, so it is not written this launch: \(error.localizedDescription)")
            unreadable.insert(roomID)
            read = []
        }
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if read.isEmpty, arguments.contains(seedArgument) || arguments.contains(seedAnsweredArgument) {
            read = [HVACScanMark(candidateID: seededCandidateID, markedAt: Date(), answer: arguments.contains(seedAnsweredArgument) ? .airGoesIn : nil)]
        }
        #endif
        if memory[roomID] == nil { memory[roomID] = read }
        return memory[roomID] ?? read
    }

    /// Design A: the answer of the chooser during the scan, kept with the mark and written at once.
    static func answer(_ candidateID: UUID, _ answer: VentAirAnswer, store: any ProjectStoring, projectID: UUID, roomID: UUID, at date: Date = Date()) async {
        let current = await marks(store: store, projectID: projectID, roomID: roomID)
        let next = HVACScanMarks.answering(current, candidateID, answer, at: date)
        memory[roomID] = next
        AppLog.record("hvac", "scan mark answer candidate=\(candidateID.uuidString.prefix(8)) answer=\(answer.rawValue) marks=\(next.count)")
        write(next, candidateID: candidateID, store: store, projectID: projectID, roomID: roomID)
        await lastWrite?.value
    }

    /// The writes in order, one after another.
    private static func write(_ next: [HVACScanMark], candidateID: UUID, store: any ProjectStoring, projectID: UUID, roomID: UUID) {
        guard !unreadable.contains(roomID) else {
            AppLog.record("hvac", "scan mark kept in memory only candidate=\(candidateID.uuidString.prefix(8)): the marks file couldn't be read")
            return
        }
        let previous = lastWrite
        lastWrite = Task {
            await previous?.value
            do {
                try await HVACScanMarkFiles.write(next, store: store, projectID: projectID, roomID: roomID)
            } catch {
                AppLog.record("hvac", "scan mark not saved candidate=\(candidateID.uuidString.prefix(8)) error=\(error.localizedDescription)")
            }
        }
    }

    /// Task b107, fix round 1 (review finding 3): when a new capture of the room has replaced the
    /// scan before, the marks made before the capture started go with that scan's other files.
    static func dropMarks(madeBefore start: Date, store: any ProjectStoring, projectID: UUID, roomID: UUID) async {
        let current = await marks(store: store, projectID: projectID, roomID: roomID)
        let next = HVACScanMarks.ofCapture(current, startedAt: start)
        guard next != current else { return }
        memory[roomID] = next
        AppLog.record("hvac", "scan marks of the scan before dropped count=\(current.count - next.count) marks=\(next.count)")
        // The line review of 2026-12-16: a file nobody could read is never written over (audit VENT-17), here too.
        guard !unreadable.contains(roomID) else {
            AppLog.record("hvac", "scan marks dropped in memory only: the marks file couldn't be read")
            return
        }
        let previous = lastWrite
        lastWrite = Task {
            await previous?.value
            do {
                try await HVACScanMarkFiles.write(next, store: store, projectID: projectID, roomID: roomID)
            } catch {
                AppLog.record("hvac", "scan marks not saved error=\(error.localizedDescription)")
            }
        }
        await lastWrite?.value
    }

    /// Task b119, review finding 5: every write queued so far is done.
    static func flush() async {
        while let write = lastWrite {
            await write.value
            if lastWrite == write { break }
        }
    }

    /// Task b119: the earlier scan came back with its own marks file, so the copy here is read again.
    static func forget(_ roomID: UUID) {
        memory[roomID] = nil
        // The file is read again, so whether it could be read is asked again too (after a put back it is the earlier
        // scan's file).
        unreadable.remove(roomID)
    }

    /// Marks or unmarks one candidate, and writes the file at once.
    static func set(_ candidateID: UUID, marked: Bool, store: any ProjectStoring, projectID: UUID, roomID: UUID, at date: Date = Date()) async {
        let current = await marks(store: store, projectID: projectID, roomID: roomID)
        let isMarked = current.contains { $0.candidateID == candidateID }
        guard isMarked != marked else { return }
        let next = HVACScanMarks.toggled(current, candidateID, at: date)
        memory[roomID] = next
        AppLog.record("hvac", "scan mark candidate=\(candidateID.uuidString.prefix(8)) \(marked ? "on" : "off") marks=\(next.count)")
        write(next, candidateID: candidateID, store: store, projectID: projectID, roomID: roomID)
        await lastWrite?.value
    }
}
