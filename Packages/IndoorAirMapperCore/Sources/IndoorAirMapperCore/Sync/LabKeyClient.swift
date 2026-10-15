import Foundation

/// What the server said to one file or one set of rows. Both are "done".
public enum LabKeyAnswer: String, Codable, Sendable, Equatable {
    /// 201 for a file, 200 for rows.
    case created
    /// The name or the key exists already: a refusal that means the lab holds it.
    case alreadyThere
}

public enum LabKeyError: Error, Equatable, Sendable {
    /// 401 or 403: the key was not accepted. The body is dropped, it is never useful and could be long.
    case keyNotAccepted(status: Int)
    /// Any other refusal, with the start of what the server said.
    case refused(status: Int, message: String)
    /// No answer at all: no connection, a timeout, a cancelled task.
    case noAnswer(String)
}

/// Task 81: puts a file into the lab's file store (WebDAV) and appends rows to its lists
/// (`insertRows.api`). One key, in the `apikey` header, and the account behind it can only add:
/// nothing here reads, changes, or deletes, and the app must not try.
///
/// Every request is an upload task from a file, so the same client works over a background session
/// (the system sends while the app is closed) and over an ordinary one with a stub in the tests. The
/// key is never logged and never part of an error.
public final class LabKeyClient: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    public static let defaultBaseURL = URL(string: "https://dholk.primate.wisc.edu")!
    public static let defaultFolderPath = "dho/projects/evirus/photographair"
    public static let backgroundSessionIdentifier = "edu.wisc.pathology.photographair.sync"
    public static let apiKeyHeader = "apikey"
    static let messageLimit = 300

    public let baseURL: URL
    public let folderPath: String
    private let apiKey: String
    private var session: URLSession!
    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]
    /// Called when the system has handed over every event of the background session (the app
    /// delegate passes the completion handler it was given).
    public var backgroundEventsDone: (@Sendable () -> Void)?

    private final class Pending {
        let continuation: CheckedContinuation<(status: Int, body: Data), Error>
        var body = Data()
        let temporaryFile: URL?
        init(continuation: CheckedContinuation<(status: Int, body: Data), Error>, temporaryFile: URL?) {
            self.continuation = continuation
            self.temporaryFile = temporaryFile
        }
    }

    public init(baseURL: URL = LabKeyClient.defaultBaseURL, folderPath: String = LabKeyClient.defaultFolderPath, apiKey: String, configuration: URLSessionConfiguration) {
        self.baseURL = baseURL
        self.folderPath = folderPath
        self.apiKey = apiKey
        super.init()
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// `<base>/_webdav/<folder>/@files/<path>`.
    public func webDAVURL(for path: String) -> URL {
        path.split(separator: "/").reduce(baseURL.appendingPathComponent("_webdav/\(folderPath)/@files")) { $0.appendingPathComponent(String($1)) }
    }

    /// `<base>/query/<folder>/insertRows.api`.
    public var insertRowsURL: URL {
        baseURL.appendingPathComponent("query/\(folderPath)/insertRows.api")
    }

    /// PUT with `If-None-Match: *`, so an existing name is refused, never replaced.
    public func putFile(at localURL: URL, to path: String) async throws -> LabKeyAnswer {
        var request = URLRequest(url: webDAVURL(for: path))
        request.httpMethod = "PUT"
        request.setValue(apiKey, forHTTPHeaderField: Self.apiKeyHeader)
        request.setValue("*", forHTTPHeaderField: "If-None-Match")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let answer = try await send(request, fromFile: localURL, temporary: false)
        return try Self.putAnswer(status: answer.status, body: answer.body)
    }

    public func insertRows(into list: SyncList, rows: [SyncRow]) async throws -> LabKeyAnswer {
        var request = URLRequest(url: insertRowsURL)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: Self.apiKeyHeader)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body = FileManager.default.temporaryDirectory.appendingPathComponent("labkey-rows-" + UUID().uuidString + ".json")
        try SyncRows.insertBody(list: list, rows: rows).write(to: body, options: [.atomic])
        let answer = try await send(request, fromFile: body, temporary: true)
        return try Self.insertAnswer(status: answer.status, body: answer.body)
    }

    // MARK: The answers as rules

    public static func putAnswer(status: Int, body: Data) throws -> LabKeyAnswer {
        switch status {
        case 200, 201, 204: return .created
        case 405, 409, 412: return .alreadyThere
        case 401, 403: throw LabKeyError.keyNotAccepted(status: status)
        default: throw LabKeyError.refused(status: status, message: message(body))
        }
    }

    public static func insertAnswer(status: Int, body: Data) throws -> LabKeyAnswer {
        switch status {
        case 200: return .created
        case 401, 403: throw LabKeyError.keyNotAccepted(status: status)
        default:
            let text = String(decoding: body, as: UTF8.self).lowercased()
            if text.contains("duplicate") || text.contains("already exists") || text.contains("unique") { return .alreadyThere }
            throw LabKeyError.refused(status: status, message: message(body))
        }
    }

    private static func message(_ body: Data) -> String {
        let text = String(decoding: body.prefix(messageLimit), as: UTF8.self)
        return text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Sending

    private func send(_ request: URLRequest, fromFile file: URL, temporary: Bool) async throws -> (status: Int, body: Data) {
        try await withCheckedThrowingContinuation { continuation in
            let task = session.uploadTask(with: request, fromFile: file)
            lock.withLock { pending[task.taskIdentifier] = Pending(continuation: continuation, temporaryFile: temporary ? file : nil) }
            task.resume()
        }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.withLock { pending[dataTask.taskIdentifier]?.body.append(data) }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        // A task of an earlier launch has nobody waiting: the file is sent again next run and answered "already there".
        guard let waiting = lock.withLock({ pending.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let temporaryFile = waiting.temporaryFile { try? FileManager.default.removeItem(at: temporaryFile) }
        if let error {
            waiting.continuation.resume(throwing: LabKeyError.noAnswer(error.localizedDescription))
            return
        }
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        waiting.continuation.resume(returning: (status, waiting.body))
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        backgroundEventsDone?()
    }
}
