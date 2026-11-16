import CryptoKit
import Foundation

/// Task b102: the lab's term map (`OntologyTerms`) goes to the lab once per device per map, to
/// `devices/<deviceID>/ontology/ontology-terms-v<version>-<first 12 of its SHA-256>.json`, with the same PUT
/// (`If-None-Match: *`) and the same done bookkeeping (`SendRecord`) as the record of the person's
/// yes (`ConsentLabRecord`), right after it (`SyncRunOrder`). Only with a yes to the current policy,
/// as every file. The bytes are the file the app ships, unchanged, so the lab's queries can join
/// every column and saved word to its term without the app changing a row.
public enum OntologyLabRecord {
    /// "ontology-terms-v4.18.0-0123456789ab.json": the ontology's version, then the first 12 of the map's
    /// SHA-256 (fix round), so a corrected map under the same version is a new file the add-only key can
    /// add, and the same map is always the same name. A character a file name shouldn't carry becomes a hyphen.
    public static func fileName(version: String, sha256: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        let safe = String(version.map { allowed.contains($0) ? $0 : "-" })
        return "ontology-terms-v\(safe)-\(sha256.prefix(12)).json"
    }

    /// "devices/<deviceID>/ontology/<fileName>", under the lab's file root.
    public static func labKeyPath(deviceID: String, version: String, sha256: String) -> String {
        "devices/\(deviceID)/\(SyncFileKind.ontology.folder)/\(fileName(version: version, sha256: sha256))"
    }

    /// Due for a yes to this policy when the ontology folder's send record doesn't list the name.
    public static func isDue(consent: ConsentRecord?, policyVersion: Int = ConsentRule.currentPolicyVersion, labKeyPath: String, record: SendRecord) -> Bool {
        guard let consent, ConsentRule.allowsSending(consent, policyVersion: policyVersion) else { return false }
        return !record.entries.contains { $0.labKeyPath == labKeyPath }
    }

    /// What one send did.
    public struct Sent: Equatable, Sendable {
        public var labKeyPath: String
        public var answer: LabKeyAnswer
    }

    /// Sends the map when it is due, else does nothing and returns nil. `terms` is the shipped file;
    /// one that can't be read throws before any request. The file is written into `directory` (the
    /// ontology folder's place on the iPad, which also keeps `sync-record.json`), put with the client,
    /// and written into the record after the answer. A refusal or no answer throws and leaves it due;
    /// a shut gate (`SyncSendGate`) throws `notAllowed` before any request.
    public static func sendIfDue(terms: Data, consent: ConsentRecord?, policyVersion: Int = ConsentRule.currentPolicyVersion, deviceID: String, directory: URL, client: LabKeyClient, now: Date = Date()) async throws -> Sent? {
        guard let consent, ConsentRule.allowsSending(consent, policyVersion: policyVersion) else { return nil }
        let version = try OntologyTerms.decode(terms).ontology.version
        let sha256 = SHA256.hash(data: terms).map { String(format: "%02x", $0) }.joined()
        let path = labKeyPath(deviceID: deviceID, version: version, sha256: sha256)
        var record = SendRecord.load(fromDirectory: directory)
        guard isDue(consent: consent, policyVersion: policyVersion, labKeyPath: path, record: record) else { return nil }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = fileName(version: version, sha256: sha256)
        let local = directory.appendingPathComponent(name)
        try terms.write(to: local, options: [.atomic])
        let file = SyncFile(kind: .ontology, localURL: local, relativePath: name, sha256: sha256, bytes: Int64(terms.count), labKeyPath: path, picture: nil)
        let answer = try await client.putFile(at: local, to: path)
        record.record(file, answer: answer, at: now)
        // A record that can't be written only means the file goes again, and the lab answers "already there".
        try? record.save(toDirectory: directory)
        return Sent(labKeyPath: path, answer: answer)
    }
}
