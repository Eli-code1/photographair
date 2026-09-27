#if DEBUG
import Foundation
import IndoorAirMapperCore

/// Test double for the airflow failure path, enabled only by a DEBUG launch argument.
struct FailingAirflowEstimator: AirflowEstimating {
    static let launchArgument = "-forceAirflowFailure"

    struct ForcedFailure: LocalizedError {
        var errorDescription: String? { "Airflow estimation was forced to fail for testing." }
    }

    func estimate(_ input: AirflowInput) throws -> AirflowEstimate {
        throw ForcedFailure()
    }
}
#endif
