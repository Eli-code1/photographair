import Foundation
import IndoorAirMapperCore

/// Task 90: big files (over 4 MB: world maps, models) handed to a background upload session when
/// the app leaves the front with them queued, so they go on while the app is suspended or closed.
/// Each one is the ordinary path's WebDAV PUT (`LabKeyClient.putRequest`: the key in its header,
/// no token). The book (`SyncHandoffBook`, Application Support/Sync/sync-handoff.json) keeps what
/// went and what the lab answered; the next run's plan writes the answers into the rooms' records.
/// A failed upload, or one the system no longer holds, goes again on the ordinary path. Rows never
/// go here.
///
/// The file is handed over as a copy in Application Support/SyncHandoff (`stageUpload`), so a room saved again
/// in the meantime (a save replaces the file) cannot change the bytes under the hash's name. Task 94 (code audit
/// SYNC-12): iOS follows a redirect for this session without asking, key header on, so the lab must never redirect a PUT
/// (docs/SYNC.md, "Redirects").
@MainActor final class SyncBackgroundUploads: NSObject {
    static let shared = SyncBackgroundUploads()

    private(set) var book: SyncHandoffBook
    /// A failed upload: the processing task is asked for, so the file goes again soon.
    var uploadFailed: () -> Void = {}
    private let bookDirectory: URL?
    private let linkDirectory: URL?
    private var session: URLSession?
    private var eventsDone: (() -> Void)?
    private var reconciled = false
    /// Fix round 1 of task 138: the projects deleted in this launch whose uploads were cancelled.
    private var cancelledProjects: Set<UUID> = []

    private override init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        bookDirectory = support?.appendingPathComponent("Sync", isDirectory: true)
        linkDirectory = support?.appendingPathComponent("SyncHandoff", isDirectory: true)
        book = bookDirectory.map(SyncHandoffBook.load(fromDirectory:)) ?? SyncHandoffBook()
        super.init()
    }

    /// Makes the session (it picks up the uploads of an earlier launch and their answers).
    func connect() {
        guard session == nil else { return }
        let configuration = URLSessionConfiguration.background(withIdentifier: SyncHandoff.sessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        // Handed over as the app leaves the front, so the system picks the time (Wi-Fi, power).
        configuration.isDiscretionary = true
        configuration.allowsConstrainedNetworkAccess = false
        configuration.timeoutIntervalForResource = 7 * 24 * 3600
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    }

    /// Once per launch, before the first plan: an upload of the book the system no longer holds is
    /// forgotten, so its file goes again on the ordinary path.
    func ready() async {
        connect()
        guard !reconciled, let session else { return }
        reconciled = true
        let running = Set(await session.allTasks.compactMap(\.taskDescription))
        let dropped = book.reconcile(running: running)
        for path in dropped { AppLog.record("sync", "background upload gone, it goes again file=\(path)") }
        sweepLinks()
        save()
    }

    func isPending(_ labKeyPath: String) -> Bool {
        book.pending[labKeyPath] != nil
    }

    /// The finished uploads the plan wrote into the records.
    func forgetFinished(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        book.forgetFinished(paths)
        save()
    }

    func handOff(_ candidates: [SyncFile], client: LabKeyClient, cellular: Bool) {
        let files = candidates.filter(\.allowsBackgroundHandoff)
        guard !files.isEmpty, let linkDirectory else { return }
        connect()
        guard let session else { return }
        try? FileManager.default.createDirectory(at: linkDirectory, withIntermediateDirectories: true)
        var handed = 0
        for file in files {
            let link = linkDirectory.appendingPathComponent(file.sha256 + ".upload")
            if !FileManager.default.fileExists(atPath: link.path) {
                do {
                    try file.stageUpload(at: link)
                } catch {
                    AppLog.record("sync", "background upload not handed over file=\(file.labKeyPath): \(error.localizedDescription)")
                    continue
                }
            } else if (try? SyncManifest.sha256(ofFileAt: link)) != file.sha256 {
                continue
            }
            var request = client.putRequest(to: file.labKeyPath)
            request.allowsCellularAccess = cellular
            // Task 88 (code audit SYNC-7): a phone's hotspot as cellular.
            request.allowsExpensiveNetworkAccess = SyncPolicy.allowsExpensiveNetworkAccess(cellularAllowed: cellular)
            request.allowsConstrainedNetworkAccess = false
            let task = session.uploadTask(with: request, fromFile: link)
            task.taskDescription = file.labKeyPath
            task.countOfBytesClientExpectsToSend = file.bytes
            book.handedOff(file, at: Date())
            task.resume()
            handed += 1
        }
        save()
        if handed > 0 { AppLog.record("sync", "background uploads handed over files=\(handed) bytes=\(files.reduce(Int64(0)) { $0 + $1.bytes })") }
    }

    /// The person's answer stops sending: every upload the system holds is cancelled. Each ends as a
    /// failed upload in the book (`finished`), so it goes again on the ordinary path if the person
    /// agrees later. A file the lab already took stays there.
    func cancelAll() {
        connect()
        guard let session else { return }
        Task {
            let tasks = await session.allTasks
            for task in tasks { task.cancel() }
            if !tasks.isEmpty { AppLog.record("sync", "background uploads cancelled files=\(tasks.count)") }
        }
    }

    /// Task 138 (store audit, lab upload and pass 18): a project deleted on the iPad cancels the uploads the system still
    /// holds for its files (`SyncHandoff.belongs`). Fix round 1 (review M1): each ends as cancelled with its project
    /// (`SyncHandoffBook.End`), so the recorder doesn't call it a failure and the iPad isn't woken to send it again.
    func cancel(projectID: UUID) {
        connect()
        guard let session else { return }
        cancelledProjects.insert(projectID)
        Task {
            let tasks = await session.allTasks.filter { SyncHandoff.belongs($0.taskDescription, toProject: projectID) }
            for task in tasks { task.cancel() }
            if !tasks.isEmpty { AppLog.record("sync", "background uploads of a deleted project cancelled files=\(tasks.count)") }
        }
    }

    /// The app delegate's `handleEventsForBackgroundURLSession`: kept and called when the session
    /// has delivered every answer.
    func backgroundEvents(identifier: String, completion: @escaping () -> Void) {
        guard identifier == SyncHandoff.sessionIdentifier else {
            completion()
            return
        }
        eventsDone = completion
        connect()
    }

    private func finished(labKeyPath: String, sha256: String?, status: Int?, error: String?) {
        let end = book.end(labKeyPath: labKeyPath, status: status, at: Date(), cancelledProjects: cancelledProjects)
        if let sha256, let linkDirectory {
            try? FileManager.default.removeItem(at: linkDirectory.appendingPathComponent(sha256 + ".upload"))
        }
        save()
        switch end {
        case .answered(let answer):
            AppLog.record("sync", "background upload answered file=\(labKeyPath) answer=\(answer.rawValue)")
        case .cancelledWithItsProject:
            AppLog.record("sync", "background upload of a deleted project cancelled file=\(labKeyPath)")
        case .goesAgain:
            AppLog.record("sync", "background upload failed, it goes again file=\(labKeyPath) status=\(status.map(String.init) ?? "none")\(error.map { " reason=\($0)" } ?? "")")
            uploadFailed()
        }
    }

    /// Links whose upload is no longer in the book.
    private func sweepLinks() {
        guard let linkDirectory else { return }
        let wanted = Set(book.pending.values.map { $0.sha256 + ".upload" })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: linkDirectory.path)) ?? [] where !wanted.contains(name) {
            try? FileManager.default.removeItem(at: linkDirectory.appendingPathComponent(name))
        }
    }

    private func save() {
        guard let bookDirectory else { return }
        try? book.save(toDirectory: bookDirectory)
    }
}

extension SyncBackgroundUploads: URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let path = task.taskDescription
        let status = error == nil ? (task.response as? HTTPURLResponse)?.statusCode : nil
        let reason = error?.localizedDescription
        Task { @MainActor in
            guard let path else { return }
            let sha = self.book.pending[path]?.sha256
            self.finished(labKeyPath: path, sha256: sha, status: status, error: reason)
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in
            let done = self.eventsDone
            self.eventsDone = nil
            done?()
        }
    }
}
