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

    #if DEBUG
    /// UI tests only: the first seeded test candidate (`HVACCandidatesDocument.demo`) was tapped
    /// during the scan.
    static let seedArgument = "-seedScanMark"
    static let seededCandidateID = UUID(uuidString: "B3D13A10-0000-4000-8000-000000000050") ?? UUID()
    #endif

    static func marks(store: any ProjectStoring, projectID: UUID, roomID: UUID) async -> [HVACScanMark] {
        if let kept = memory[roomID] { return kept }
        var read = await HVACScanMarkFiles.read(store: store, projectID: projectID, roomID: roomID) ?? []
        #if DEBUG
        if read.isEmpty, ProcessInfo.processInfo.arguments.contains(seedArgument) {
            read = [HVACScanMark(candidateID: seededCandidateID, markedAt: Date())]
        }
        #endif
        if memory[roomID] == nil { memory[roomID] = read }
        return memory[roomID] ?? read
    }

    /// Marks or unmarks one candidate, and writes the file at once.
    static func set(_ candidateID: UUID, marked: Bool, store: any ProjectStoring, projectID: UUID, roomID: UUID, at date: Date = Date()) async {
        let current = await marks(store: store, projectID: projectID, roomID: roomID)
        let isMarked = current.contains { $0.candidateID == candidateID }
        guard isMarked != marked else { return }
        let next = HVACScanMarks.toggled(current, candidateID, at: date)
        memory[roomID] = next
        AppLog.record("hvac", "scan mark candidate=\(candidateID.uuidString.prefix(8)) \(marked ? "on" : "off") marks=\(next.count)")
        let previous = lastWrite
        lastWrite = Task {
            await previous?.value
            do {
                try await HVACScanMarkFiles.write(next, store: store, projectID: projectID, roomID: roomID)
            } catch {
                AppLog.record("hvac", "scan mark not saved candidate=\(candidateID.uuidString.prefix(8)) error=\(error.localizedDescription)")
            }
        }
        await lastWrite?.value
    }
}
