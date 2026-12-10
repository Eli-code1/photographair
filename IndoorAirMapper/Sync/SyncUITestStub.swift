#if DEBUG
import Foundation

/// UI tests only (`-uiTestingLabKeyKey <key>`): answers every request like a LabKey that accepted
/// it, so the Settings section can be shown with a key and nothing reaches the network.
/// With `-uiTestingLabRefusesRows` every list refuses its rows (task 87), so the status line can
/// be seen saying so. Task 99 (audit TEST-6): with `-uiTestingLabAnswers 401` every request is refused as a key the
/// lab doesn't accept; with `403` the token (whoami) is handed out as LabKey does for any signed in key, and every
/// PUT, POST and look (PROPFIND) is refused, as for a key that may not add (docs/SYNC.md); with `403-all` the token is
/// refused too; with `submitter` (second review) rows and new files go, but the project's file is answered as one the
/// lab already holds for a key that may add and not replace or look: its PUT and every look get 403, so it stays
/// pending (docs/SYNC.md, "A refused PUT under each role"); with `offline` no request gets an answer. A look finds only what was put before, and every request is
/// counted by method and list.
final class SyncUITestStub: URLProtocol {
    static let refusesRowsArgument = "-uiTestingLabRefusesRows"
    /// Task b85a: Settings shows what the stub was sent (`summary`), for the UI test of a room that stays.
    static let showsSendsArgument = "-uiTestingStubShowsSends"
    static let answersArgument = "-uiTestingLabAnswers"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var putPaths: [String] = []
    /// Task 99: the method of every request, and the list of every row sent, in order.
    nonisolated(unsafe) private static var methods: [String] = []
    nonisolated(unsafe) private static var rowLists: [String] = []

    /// "requests=3 GET=1 POST=1 PUT=1": every request the stub was sent, by method ("requests=0" when none, so "sends
    /// nothing" reads as nothing at all, audit TEST-11).
    static var requestsSummary: String {
        let sent = lock.withLock { methods }
        let counts = Dictionary(sent.map { ($0, 1) }, uniquingKeysWith: +)
        return (["requests=\(sent.count)"] + counts.keys.sorted().map { "\($0)=\(counts[$0] ?? 0)" }).joined(separator: " ")
    }

    /// "Devices=1 RoomVersions=2": how many rows went to each list ("rows=0" when none).
    static var listsSummary: String {
        let lists = lock.withLock { rowLists }
        guard !lists.isEmpty else { return "rows=0" }
        let counts = Dictionary(lists.map { ($0, 1) }, uniquingKeysWith: +)
        return counts.keys.sorted().map { "\($0)=\(counts[$0] ?? 0)" }.joined(separator: " ")
    }

    /// What `-uiTestingLabAnswers` asks for: a status for every request (or every one but the token), or no answer at all.
    private enum Forced { case status(Int, tokenToo: Bool), offline, submitter }
    private static var forced: Forced? {
        let arguments = ProcessInfo.processInfo.arguments
        let answer: String
        if let set = lock.withLock({ answersSet }) {
            answer = set
        } else {
            guard let index = arguments.firstIndex(of: answersArgument), arguments.indices.contains(index + 1) else { return nil }
            answer = arguments[index + 1]
        }
        switch answer {
        case "offline": return .offline
        case "403": return .status(403, tokenToo: false)
        case "403-all": return .status(403, tokenToo: true)
        case "submitter": return .submitter
        case let value: return Int(value).map { .status($0, tokenToo: true) }
        }
    }
    /// Task 94 (code audit TEST-6): the rooms named in the rows the stub was sent, so "nothing of the room reached the
    /// lab" sees rows too, not only files.
    nonisolated(unsafe) private static var rowRoomIDs: Set<String> = []

    /// Task 150: what `-uiTestingLabAnswers` would say, set by an app unit test so the lab can refuse the key and then
    /// take requests again in one launch. Nil: the launch argument decides (or the lab takes everything).
    nonisolated(unsafe) private static var answersSet: String?
    static func answer(_ value: String?) {
        lock.withLock { answersSet = value }
    }

    /// Review of task 99: forgets every count, so a test in the same process (or a retry) starts from none.
    static func reset() {
        lock.withLock {
            answersSet = nil
            putPaths = []
            methods = []
            rowLists = []
            rowRoomIDs = []
        }
    }

    /// "rooms=1 projects=1 roomRows=1": how many rooms had a file put, how many project.json files were put, and how
    /// many rooms had a row appended (RoomVersions, VentVersions, Pictures and the rest).
    static var summary: String {
        let paths = lock.withLock { putPaths }
        let rowRooms = lock.withLock { rowRoomIDs.count }
        let rooms = Set(paths.compactMap { path -> String? in
            guard let range = path.range(of: "/rooms/") else { return nil }
            return path[range.upperBound...].split(separator: "/").first.map(String.init)
        })
        let projects = paths.filter { $0.contains("/project/project.") }.count
        return "rooms=\(rooms.count) projects=\(projects) roomRows=\(rowRooms)"
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let method = request.httpMethod ?? "GET"
        Self.lock.withLock { Self.methods.append(method) }
        switch Self.forced {
        case .offline:
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        case .status(let status, let tokenToo) where tokenToo || request.url?.path.hasSuffix("whoami.api") != true:
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("{}".utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        case .submitter where method == "PROPFIND" || (method == "PUT" && request.url?.path.contains("/project/project.") == true):
            let response = HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("{}".utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        case .status, .submitter, nil:
            break
        }
        if method == "PUT", let path = request.url?.path {
            Self.lock.withLock { Self.putPaths.append(path) }
        }
        if method == "POST", request.url?.path.hasSuffix("insertRows.api") == true, let body = Self.body(of: request),
           let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any], let rows = object["rows"] as? [[String: Any]] {
            let rooms = rows.compactMap { $0["roomID"] as? String }
            let list = object["queryName"] as? String ?? "unknown"
            Self.lock.withLock {
                Self.rowRoomIDs.formUnion(rooms)
                Self.rowLists += Array(repeating: list, count: rows.count)
            }
        }
        let refuses = method == "POST" && ProcessInfo.processInfo.arguments.contains(Self.refusesRowsArgument)
        // Task 99: a look finds a file only when it was put (207), like the lab; before, every look said "there".
        let looked = method == "PROPFIND" ? (Self.lock.withLock { Self.putPaths.contains(request.url?.path ?? "") } ? 207 : 404) : nil
        let status = looked ?? (method == "PUT" ? 201 : refuses ? 400 : 200)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        // Task 87: whoami.api hands out a token, like the lab's LabKey.
        let body = request.url?.path.hasSuffix("whoami.api") == true ? "{\"CSRF\":\"ui-test-token\"}" : refuses ? "{\"exception\":\"Column 'x' is unknown\"}" : "{}"
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    /// A POST's body: URLSession hands it to a protocol as a stream.
    private static func body(of request: URLRequest) -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
#endif
