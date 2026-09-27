import Foundation
import IndoorAirMapperCore

/// Runs the airflow estimate off the main actor (spec §88, D9): the field and streamline tracing
/// can take a noticeable moment on a large room, and the review must stay responsive meanwhile.
enum AirflowEstimationRunner {
    static func estimate(_ input: AirflowInput, using estimator: any AirflowEstimating) async -> Result<AirflowEstimate, any Error> {
        await Task.detached(priority: .userInitiated) {
            do {
                return .success(try estimator.estimate(input))
            } catch {
                return .failure(error)
            }
        }.value
    }
}
