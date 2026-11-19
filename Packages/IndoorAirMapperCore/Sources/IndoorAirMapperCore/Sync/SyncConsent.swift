import Foundation

/// The person's answer to the privacy policy.
public enum ConsentChoice: String, Codable, Sendable {
    case agreed, declined
}

/// What the person answered, to which version of the policy, and when. Kept on the iPad only.
public struct ConsentRecord: Codable, Equatable, Sendable {
    public var policyVersion: Int
    public var choice: ConsentChoice
    public var answeredAt: Date

    public init(policyVersion: Int, choice: ConsentChoice, answeredAt: Date) {
        self.policyVersion = policyVersion
        self.choice = choice
        self.answeredAt = answeredAt
    }
}

/// Nothing goes to the lab before a person agreed to the current version of the policy
/// (docs/PRIVACY-POLICY.md). An answer to an older version counts as no answer at all, so a new
/// version asks everyone again, also those who said no, and holds sending until they answer.
public enum ConsentRule {
    /// Raise this when the policy changes, and change the number in the policy with it.
    public static let currentPolicyVersion = 3

    /// A build without a key can't send anything, so there is nothing to ask.
    public static func needsAsking(_ record: ConsentRecord?, policyVersion: Int = currentPolicyVersion, hasKey: Bool) -> Bool {
        hasKey && record?.policyVersion != policyVersion
    }

    public static func allowsSending(_ record: ConsentRecord?, policyVersion: Int = currentPolicyVersion) -> Bool {
        record?.policyVersion == policyVersion && record?.choice == .agreed
    }
}

/// The answer in the app's defaults. One that can't be read counts as none: the person is asked.
public enum ConsentStore {
    public static let defaultsKey = "consent.record"

    public static func load(from defaults: UserDefaults) -> ConsentRecord? {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(ConsentRecord.self, from: $0) }
    }

    public static func save(_ record: ConsentRecord, to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(record), forKey: defaultsKey)
    }
}

/// The last step before the network: every request of `LabKeyClient` passes this gate. Whatever the
/// engine asks for, a shut gate means not one request leaves. The engine opens it only for a person
/// who agreed, and shuts it the moment they say no.
public final class SyncSendGate: @unchecked Sendable {
    private let lock = NSLock()
    private var open: Bool

    public init(isOpen: Bool) {
        open = isOpen
    }

    public var isOpen: Bool {
        get { lock.withLock { open } }
        set { lock.withLock { open = newValue } }
    }
}
