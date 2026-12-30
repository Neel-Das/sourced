import Foundation

/// Spaces out the start of requests. Only the starting is held back, so round
/// trips still overlap.
actor RequestPacer {
    /// NCBI allows three requests a second without a key, counted per address,
    /// so everything in the app shares this one. The margin is deliberate: a
    /// refusal costs a whole set of results, a few milliseconds cost nothing.
    static let pubMed = RequestPacer(interval: .milliseconds(400))

    nonisolated let interval: Duration
    private var next = ContinuousClock.now

    init(interval: Duration) { self.interval = interval }

    func waitForTurn() async throws {
        // Others may run during the sleep, so look again after waking. A sleep
        // that overran must not let two requests out close together either.
        while ContinuousClock.now < next {
            try await Task.sleep(until: next, clock: .continuous)
        }
        next = ContinuousClock.now + interval
    }
}
