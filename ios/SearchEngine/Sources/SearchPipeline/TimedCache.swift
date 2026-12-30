/// Remembers values for a while. Counts time the phone spends asleep, so an
/// answer kept overnight is not taken for a fresh one.
struct TimedCache<Value> {
    private var entries: [String: (expires: ContinuousClock.Instant, added: Int, value: Value)] = [:]
    private var added = 0
    private let lifetime: Duration
    private let limit: Int

    init(lifetime: Duration = .seconds(3600), limit: Int = 512) {
        self.lifetime = lifetime
        self.limit = limit
    }

    var keys: Set<String> { Set(entries.keys) }

    mutating func value(for key: String, now: ContinuousClock.Instant = .now) -> Value? {
        guard let entry = entries[key] else { return nil }
        if now > entry.expires {
            entries[key] = nil
            return nil
        }
        return entry.value
    }

    mutating func store(_ value: Value, for key: String, now: ContinuousClock.Instant = .now) {
        // Nothing asked for again would otherwise outstay its hour.
        entries = entries.filter { now <= $0.value.expires }
        if entries.count >= limit,
           let oldest = entries.min(by: { ($0.value.expires, $0.value.added) < ($1.value.expires, $1.value.added) }) {
            entries[oldest.key] = nil
        }
        added += 1
        entries[key] = (now + lifetime, entries[key]?.added ?? added, value)
    }
}
