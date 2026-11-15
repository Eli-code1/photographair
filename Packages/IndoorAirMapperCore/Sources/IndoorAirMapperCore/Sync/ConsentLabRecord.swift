import Foundation

/// Task b99: the lab's record of each yes (the legal review of 2026-11-14, N8). The answer itself stays
/// on the iPad (`ConsentStore`); when it is a yes to the current policy, sync sends one small JSON file
/// to `devices/<deviceID>/consent/consent-v<policyVersion>-<answeredAt, yyyyMMdd'T'HHmmss'Z' in UTC>.json`
/// with the same PUT (`If-None-Match: *`) and the same done bookkeeping (`SendRecord`) as the other
/// files, so it goes once and a retry after a failure is answered "already there".
///
/// The file holds six facts with sorted keys and nothing else: no name, no device name. A new answer
/// (a new policy version, or off and then on again) has a new date, so a new name: the lab keeps the
/// history. A no is never sent. An answer kept before this build goes as it was recorded, with its own
/// date. It goes right after the Devices row (`SyncRunOrder`), so even a short run delivers it.
public struct ConsentLabRecord: Codable, Equatable, Sendable {
    public var deviceID: String
    public var policyVersion: Int
    public var choice: ConsentChoice
    public var answeredAt: Date
    public var appVersion: String
    public var appBuild: String

    public init(deviceID: String, policyVersion: Int, choice: ConsentChoice, answeredAt: Date, appVersion: String, appBuild: String) {
        self.deviceID = deviceID
        self.policyVersion = policyVersion
        self.choice = choice
        self.answeredAt = answeredAt
        self.appVersion = appVersion
        self.appBuild = appBuild
    }

    /// The record to send now: only for a yes to this policy that the lab doesn't hold yet (by the
    /// send record of the consent folder). Nil for no answer, a no, or a yes to an older policy.
    public static func due(consent: ConsentRecord?, policyVersion: Int = ConsentRule.currentPolicyVersion, deviceID: String, appVersion: String, appBuild: String, record: SendRecord) -> ConsentLabRecord? {
        guard let consent, ConsentRule.allowsSending(consent, policyVersion: policyVersion) else { return nil }
        let lab = ConsentLabRecord(deviceID: deviceID, policyVersion: consent.policyVersion, choice: consent.choice, answeredAt: consent.answeredAt, appVersion: appVersion, appBuild: appBuild)
        return record.entries.contains { $0.labKeyPath == lab.labKeyPath } ? nil : lab
    }

    /// "consent-v2-20261115T093005Z.json": the time of the answer in UTC, to the second.
    public var fileName: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return "consent-v\(policyVersion)-\(formatter.string(from: answeredAt)).json"
    }

    /// "devices/<deviceID>/consent/<fileName>", under the lab's file root.
    public var labKeyPath: String {
        "devices/\(deviceID)/\(SyncFileKind.consent.folder)/\(fileName)"
    }

    /// The file's bytes: sorted keys, the date in ISO 8601 UTC to the second. The same answer always
    /// gives the same bytes.
    public func encoded() throws -> Data {
        try JSONCoding.encoder().encode(self)
    }

    /// What one send did: the record and the lab's answer (created or already there, both done).
    public struct Sent: Equatable, Sendable {
        public var record: ConsentLabRecord
        public var answer: LabKeyAnswer
    }

    /// Sends the record when one is due, else does nothing and returns nil. The file is written into
    /// `directory` (the consent folder's own place on the iPad, which also keeps `sync-record.json`),
    /// put with the client, and written into the record after the answer. A refusal or no answer
    /// throws and leaves it due; a shut gate (`SyncSendGate`) throws `notAllowed` before any request.
    public static func sendIfDue(consent: ConsentRecord?, policyVersion: Int = ConsentRule.currentPolicyVersion, deviceID: String, appVersion: String, appBuild: String, directory: URL, client: LabKeyClient, now: Date = Date()) async throws -> Sent? {
        var record = SendRecord.load(fromDirectory: directory)
        guard let lab = due(consent: consent, policyVersion: policyVersion, deviceID: deviceID, appVersion: appVersion, appBuild: appBuild, record: record) else { return nil }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let local = directory.appendingPathComponent(lab.fileName)
        let data = try lab.encoded()
        try data.write(to: local, options: [.atomic])
        let file = SyncFile(kind: .consent, localURL: local, relativePath: lab.fileName, sha256: try SyncManifest.sha256(ofFileAt: local), bytes: Int64(data.count), labKeyPath: lab.labKeyPath, picture: nil)
        let answer = try await client.putFile(at: local, to: lab.labKeyPath)
        record.record(file, answer: answer, at: now)
        // A record that can't be written only means the file goes again, and the lab answers "already there".
        try? record.save(toDirectory: directory)
        return Sent(record: lab, answer: answer)
    }
}
