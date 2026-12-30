import Observation

/// Runs `apply` now and again after every change to a value it read. Changes in the same turn arrive as one call.
func track(_ apply: @escaping @MainActor () -> Void) {
    withObservationTracking(apply) {
        Task { @MainActor in track(apply) }
    }
}
