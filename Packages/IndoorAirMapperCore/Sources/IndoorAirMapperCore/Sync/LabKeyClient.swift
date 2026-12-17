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
    /// The gate is shut (`SyncSendGate`): the person hasn't agreed, so no request left.
    case notAllowed
    /// Task b101: a PUT answered 403 that the key may not look up (`PutRun`).
    /// The file waits until its delivery can be confirmed.
    case setAside(status: Int)
}

/// Task 81: puts a file into the lab's file store (WebDAV) and appends rows to its lists
/// (`insertRows.api`). One key, in the `apikey` header, and the account behind it can only add:
/// nothing here reads, changes, or deletes, and the app must not try.
///
/// Task 87: LabKey wants its CSRF token on every POST, key or not (without it the answer is 401
/// "invalid security context"). Before the first POST the client asks `login/whoami.api` with the
/// key, keeps the token and the session cookie it sets, and sends `X-LABKEY-CSRF` and the cookie
/// on every POST. A POST refused for the security context fetches the token once more and goes
/// again. The cookie is set by hand from the whoami answer. A PUT needs neither.
///
/// Task 88: the app uses an ordinary session (`ordinaryConfiguration`): against the real lab a
/// background session failed on the first request, an ordinary one sent everything. The engine asks
/// the system for a little time when the app leaves the front mid-run. A cancelled Swift task
/// cancels its request, which then ends with no answer. The key is never logged and never part of
/// an error.
public final class LabKeyClient: NSObject, URLSessionDataDelegate, URLSessionDownloadDelegate, @unchecked Sendable {
    public static let defaultBaseURL = URL(string: "https://dholk.primate.wisc.edu")!
    public static let defaultFolderPath = "dho/projects/evirus/photographair"
    public static let apiKeyHeader = "apikey"
    public static let csrfHeader = "X-LABKEY-CSRF"
    static let messageLimit = 300

    public let baseURL: URL
    public let folderPath: String
    /// Every request passes this first (`run`).
    private let gate: SyncSendGate
    private let apiKey: String
    private var session: URLSession!
    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]
    private var cellularAllowed = false
    private var networkOverride = false
    /// The token and the cookie header of the whoami answer, for every POST. Empty until the first POST.
    private let security = SharedFetch<Security>()
    /// Task b101: what this run's PUTs showed, for a refused PUT (`PutRun`).
    private var run = PutRun()

    struct Security: Sendable {
        let token: String
        let cookieHeader: String?
    }

    struct Answer: @unchecked Sendable {
        let status: Int
        let body: Data
        let headers: [AnyHashable: Any]
    }

    private final class Pending {
        let continuation: CheckedContinuation<Answer, Error>
        var body = Data()
        let temporaryFile: URL?
        init(continuation: CheckedContinuation<Answer, Error>, temporaryFile: URL?) {
            self.continuation = continuation
            self.temporaryFile = temporaryFile
        }
    }

    /// The session the app sends on: waits for a connection rather than failing at once, a minute
    /// for an answer to each request, ten minutes for a whole file.
    public static func ordinaryConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 600
        return configuration
    }

    public init(baseURL: URL = LabKeyClient.defaultBaseURL, folderPath: String = LabKeyClient.defaultFolderPath, apiKey: String, configuration: URLSessionConfiguration, gate: SyncSendGate = SyncSendGate(isOpen: true)) {
        self.gate = gate
        self.baseURL = baseURL
        self.folderPath = folderPath
        self.apiKey = apiKey
        super.init()
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    public func setCellularAccess(_ allowed: Bool) {
        lock.withLock { cellularAllowed = allowed }
    }

    /// A user-requested Sync Now may use cellular and Low Data Mode for that run.
    public func setNetworkOverride(_ enabled: Bool) {
        lock.withLock { networkOverride = enabled }
    }

    /// `<base>/_webdav/<folder>/@files/<path>`.
    public func webDAVURL(for path: String) -> URL {
        path.split(separator: "/").reduce(baseURL.appendingPathComponent("_webdav/\(folderPath)/@files")) { $0.appendingPathComponent(String($1)) }
    }

    /// `<base>/login/whoami.api`: answers with the CSRF token and sets the session cookie.
    public var whoamiURL: URL {
        baseURL.appendingPathComponent("login/whoami.api")
    }

    /// `<base>/query/<folder>/insertRows.api`.
    public var insertRowsURL: URL {
        baseURL.appendingPathComponent("query/\(folderPath)/insertRows.api")
    }

    /// The PUT of one file: the key in its header, `If-None-Match: *` (an existing name is refused,
    /// never replaced), no token (a PUT needs none). Task 90: the background upload session sends
    /// this same request.
    public func putRequest(to path: String) -> URLRequest {
        var request = URLRequest(url: webDAVURL(for: path))
        request.httpMethod = "PUT"
        request.setValue(apiKey, forHTTPHeaderField: Self.apiKeyHeader)
        request.setValue("*", forHTTPHeaderField: "If-None-Match")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        return request
    }

    /// PUT with `If-None-Match: *`, so an existing name is refused, never replaced.
    public func putFile(at localURL: URL, to path: String) async throws -> LabKeyAnswer {
        try await put(at: localURL, to: path, temporary: false)
    }

    private func put(at localURL: URL, to path: String, temporary: Bool) async throws -> LabKeyAnswer {
        let request = putRequest(to: path)
        let answer = try await send(request, fromFile: localURL, temporary: temporary)
        do {
            return try await putOutcome(status: answer.status, body: answer.body, path: path, request: request)
        } catch LabKeyError.refused(let status, let message) {
            throw LabKeyError.refused(status: status, message: redacted(message))
        }
    }

    /// PUT of bytes in memory (a piece of a log), through a temporary file that is removed after.
    public func putBytes(_ data: Data, to path: String) async throws -> LabKeyAnswer {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("labkey-put-" + UUID().uuidString)
        try data.write(to: file, options: [.atomic])
        return try await put(at: file, to: path, temporary: true)
    }

    /// Task b101: a new run starts, and the PUTs of earlier runs count no more (`PutRun`). The engine
    /// calls it at the start of every run and of every end of session send of the logs.
    public func startRun() {
        lock.withLock { run = PutRun() }
    }

    /// What the PUTs of this run showed so far.
    public var putRun: PutRun {
        lock.withLock { run }
    }

    /// The end of the run: throws "the key was not accepted" (403) when no PUT of the run went and
    /// one was set aside.
    public func endRun() throws {
        if putRun.keyNotAccepted { throw LabKeyError.keyNotAccepted(status: 403) }
    }

    /// 2026-10-22, the controller's check against the lab's server: an account that may add but not replace (the
    /// Author role) gets 403 for a PUT on a name the lab already holds. So a 403 is looked up: when the
    /// file is there, it is "already there"; when it is not, the key really was refused. Task b101: the
    /// add-only key (Submitter) may not look, so the file waits (`PutRun`). A 401 is the key.
    private func putOutcome(status: Int, body: Data, path: String, request: URLRequest) async throws -> LabKeyAnswer {
        guard status == 403 else {
            let answer = try Self.putAnswer(status: status, body: body)
            // Fix round: only 200, 201, 204 and 412 show the key can add (`PutRun.answered`).
            lock.withLock { run.answered(status: status) }
            return answer
        }
        let look = PropfindAnswer(status: try await lookStatus(path))
        let conditional = request.value(forHTTPHeaderField: "If-None-Match") == "*"
        switch lock.withLock({ run.refused(status: status, conditional: conditional, look: look) }) {
        case .alreadyThere: return .alreadyThere
        case .setAside: throw LabKeyError.setAside(status: status)
        case .keyNotAccepted(let status): throw LabKeyError.keyNotAccepted(status: status)
        }
    }

    /// Whether the lab's file area holds `path` (PROPFIND, depth 0).
    public func exists(_ path: String) async throws -> Bool {
        PropfindAnswer(status: try await lookStatus(path)) == .there
    }

    /// The status of a PROPFIND, depth 0, of `path`.
    private func lookStatus(_ path: String) async throws -> Int {
        var request = URLRequest(url: webDAVURL(for: path))
        request.httpMethod = "PROPFIND"
        request.httpShouldHandleCookies = false
        request.setValue(apiKey, forHTTPHeaderField: Self.apiKeyHeader)
        request.setValue("0", forHTTPHeaderField: "Depth")
        return try await download(request).status
    }

    public func insertRows(into list: SyncList, rows: [SyncRow]) async throws -> LabKeyAnswer {
        let body = try SyncRows.insertBody(list: list, rows: rows)
        let first = try await post(body, security: try await currentSecurity())
        if first.status == 401, Self.isSecurityContext(first.body) {
            // The token or the session ran out: once more with a fresh one.
            let fresh = try await currentSecurity(renew: true)
            let second = try await post(body, security: fresh)
            if second.status == 401, Self.isSecurityContext(second.body) {
                throw LabKeyError.refused(status: 401, message: redacted(Self.message(second.body)))
            }
            return try answer(second, list: list)
        }
        return try answer(first, list: list)
    }

    private func answer(_ answer: (status: Int, body: Data), list: SyncList) throws -> LabKeyAnswer {
        do {
            return try Self.insertAnswer(status: answer.status, body: answer.body, list: list)
        } catch LabKeyError.refused(let status, let message) {
            throw LabKeyError.refused(status: status, message: redacted(message))
        }
    }

    private func post(_ body: Data, security: Security) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: insertRowsURL)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue(apiKey, forHTTPHeaderField: Self.apiKeyHeader)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(security.token, forHTTPHeaderField: Self.csrfHeader)
        if let cookie = security.cookieHeader { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("labkey-rows-" + UUID().uuidString + ".json")
        try body.write(to: file, options: [.atomic])
        return try await send(request, fromFile: file, temporary: true)
    }

    /// The token of this run, fetched once; `renew` fetches a new one. Callers at the same time
    /// share one fetch.
    private func currentSecurity(renew: Bool = false) async throws -> Security {
        try await security.current(renew: renew) { try await self.fetchSecurity() }
    }

    private func fetchSecurity() async throws -> Security {
        var request = URLRequest(url: whoamiURL)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue(apiKey, forHTTPHeaderField: Self.apiKeyHeader)
        let answer = try await download(request)
        switch answer.status {
        case 200:
            guard let token = Self.csrfToken(in: answer.body) else {
                throw LabKeyError.refused(status: 200, message: "whoami.api answered without a token")
            }
            return Security(token: token, cookieHeader: Self.cookieHeader(from: answer.headers, for: whoamiURL))
        case 401, 403: throw LabKeyError.keyNotAccepted(status: answer.status)
        default: throw LabKeyError.refused(status: answer.status, message: redacted(Self.message(answer.body)))
        }
    }

    /// `"CSRF": "<token>"` of the whoami answer. Nil when there is none.
    public static func csrfToken(in body: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let token = object["CSRF"] as? String, !token.isEmpty else { return nil }
        return token
    }

    /// The `Cookie` header for the cookies the answer set (JSESSIONID, X-LABKEY-CSRF).
    static func cookieHeader(from headers: [AnyHashable: Any], for url: URL) -> String? {
        var fields: [String: String] = [:]
        for (name, value) in headers {
            if let name = name as? String, let value = value as? String { fields[name] = value }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        guard !cookies.isEmpty else { return nil }
        return HTTPCookie.requestHeaderFields(with: cookies)["Cookie"]
    }

    static func isSecurityContext(_ body: Data) -> Bool {
        String(decoding: body, as: UTF8.self).lowercased().contains("security context")
    }

    /// What the server said, with the key cut out should it ever be echoed.
    private func redacted(_ text: String) -> String {
        apiKey.isEmpty ? text : text.replacingOccurrences(of: apiKey, with: "<key>")
    }

    // MARK: The answers as rules

    public static func putAnswer(status: Int, body: Data) throws -> LabKeyAnswer {
        switch status {
        case 200, 201, 204: return .created
        case 412: return .alreadyThere
        case 401, 403: throw LabKeyError.keyNotAccepted(status: status)
        default: throw LabKeyError.refused(status: status, message: message(body))
        }
    }

    /// Task 88 (code audit SYNC-9): a duplicate means the row is there only for a list keyed by one of its own columns
    /// (`SyncRows.keyColumn`); for an append-only list it is a refusal like any other.
    public static func insertAnswer(status: Int, body: Data, list: SyncList) throws -> LabKeyAnswer {
        switch status {
        case 200: return .created
        case 401, 403: throw LabKeyError.keyNotAccepted(status: status)
        case 300..<400: throw LabKeyError.refused(status: status, message: "the lab redirected the request")
        default:
            let text = String(decoding: body, as: UTF8.self).lowercased()
            if SyncRows.keyColumn(of: list) != nil, text.contains("duplicate") || text.contains("already exists") || text.contains("unique") { return .alreadyThere }
            throw LabKeyError.refused(status: status, message: message(body))
        }
    }

    private static func message(_ body: Data) -> String {
        let text = String(decoding: body.prefix(messageLimit), as: UTF8.self)
        return text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Sending

    private func send(_ request: URLRequest, fromFile file: URL, temporary: Bool) async throws -> (status: Int, body: Data) {
        let prepared = applyingNetworkPolicy(to: request)
        let answer = try await run(temporaryFile: temporary ? file : nil) { $0.uploadTask(with: prepared, fromFile: file) }
        return (answer.status, answer.body)
    }

    private func download(_ request: URLRequest) async throws -> Answer {
        let prepared = applyingNetworkPolicy(to: request)
        return try await run(temporaryFile: nil) { $0.downloadTask(with: prepared) }
    }

    private func applyingNetworkPolicy(to request: URLRequest) -> URLRequest {
        let (cellular, constrained) = lock.withLock { (cellularAllowed || networkOverride, networkOverride) }
        var prepared = request
        prepared.allowsCellularAccess = cellular
        prepared.allowsConstrainedNetworkAccess = constrained
        // Task 88 (code audit SYNC-7): a phone's hotspot only with Use Cellular on (or Sync Now).
        prepared.allowsExpensiveNetworkAccess = SyncPolicy.allowsExpensiveNetworkAccess(cellularAllowed: cellular)
        return prepared
    }

    /// Starts the task and waits for its answer. A cancel of the Swift task cancels the request,
    /// before it starts or while it runs; it then ends with no answer.
    private func run(temporaryFile: URL?, _ make: @escaping (URLSession) -> URLSessionTask) async throws -> Answer {
        guard gate.isOpen else {
            if let temporaryFile { try? FileManager.default.removeItem(at: temporaryFile) }
            throw LabKeyError.notAllowed
        }
        let handle = TaskHandle()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Answer, Error>) in
                let task = make(session)
                lock.withLock { pending[task.taskIdentifier] = Pending(continuation: continuation, temporaryFile: temporaryFile) }
                task.resume()
                handle.set(task)
            }
        } onCancel: {
            handle.cancel()
        }
    }

    /// The request of one wait, for its cancel handler.
    private final class TaskHandle: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionTask?
        private var cancelled = false

        func set(_ task: URLSessionTask) {
            let cancelNow = lock.withLock { () -> Bool in
                self.task = task
                return cancelled
            }
            if cancelNow { task.cancel() }
        }

        func cancel() {
            let task = lock.withLock { () -> URLSessionTask? in
                cancelled = true
                return self.task
            }
            task?.cancel()
        }
    }

    /// Use only the configured lab endpoints. A redirect could carry a lab key, cookie or
    /// research data to a different endpoint, or change the method of a write.
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.withLock { pending[dataTask.taskIdentifier]?.body.append(data) }
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The file is gone when this returns: read it now. The whoami answer is small.
        let data = (try? Data(contentsOf: location)) ?? Data()
        lock.withLock { pending[downloadTask.taskIdentifier]?.body.append(data) }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let waiting = lock.withLock({ pending.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let temporaryFile = waiting.temporaryFile { try? FileManager.default.removeItem(at: temporaryFile) }
        if let error {
            waiting.continuation.resume(throwing: LabKeyError.noAnswer(error.localizedDescription))
            return
        }
        let response = task.response as? HTTPURLResponse
        waiting.continuation.resume(returning: Answer(status: response?.statusCode ?? 0, body: waiting.body, headers: response?.allHeaderFields ?? [:]))
    }
}

/// One fetch of a value that callers at the same time share; `renew` starts a new one. Only the newest fetch's
/// answer is kept: an older one that ends later, or fails, never replaces or drops it.
final class SharedFetch<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?
    private var task: Task<Value, Error>?

    init() {}

    func current(renew: Bool, fetch: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let task: Task<Value, Error> = lock.withLock {
            if renew { value = nil; self.task = nil }
            if let value { return Task { value } }
            if let running = self.task { return running }
            let started = Task { try await fetch() }
            self.task = started
            return started
        }
        do {
            let fetched = try await task.value
            lock.withLock { if self.task == task { value = fetched; self.task = nil } }
            return fetched
        } catch {
            lock.withLock { if self.task == task { self.task = nil } }
            throw error
        }
    }
}
