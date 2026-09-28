import Foundation

/// Why a room scan failed, in the words of this app. The app turns the errors of the room
/// scanner into one of these. What the user then reads is decided here, so it can be tested
/// without the room scanner.
public enum ScanFailureCause: Equatable, Sendable {
    case trackingFailed
    case deviceNotSupported
    case areaTooLarge
    case deviceTooHot
    case notEnoughScanned
    case internalError
    /// An error this app has no words for, with the text that came with it.
    case other(String)

    public var scanError: ScanError {
        switch self {
        case .trackingFailed:
            return .trackingFailed
        case .deviceNotSupported:
            return .unsupportedDevice
        case .areaTooLarge:
            return .roomProcessingFailed(reason: "the scanned area was too large")
        case .deviceTooHot:
            return .roomProcessingFailed(reason: "the iPad was too hot to keep scanning")
        case .notEnoughScanned:
            return .roomProcessingFailed(reason: "not enough of the room was scanned")
        case .internalError:
            return .roomProcessingFailed(reason: "the room scanner reported an internal error")
        case .other(let text):
            return .roomProcessingFailed(reason: text)
        }
    }
}
