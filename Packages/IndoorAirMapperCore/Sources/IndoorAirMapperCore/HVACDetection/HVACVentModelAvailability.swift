import Foundation

/// Audit PIPE-9: since build 96 an outline during the scan needs two sightings of the vent model
/// (`HVACLikelyCandidateRule.modelAgrees`). When the model failed to load in this launch, that rule would leave the scan
/// without any outline and nothing to tap, so the rectangle search outlines alone again, as before build 96. With the
/// model switched off in Settings (the person's choice) nothing changes: nothing new is outlined. Set by the app's
/// model loader; read by the outline rules.
public enum HVACVentModelAvailability {
    nonisolated(unsafe) public static var hasFailedToLoad = false
}
