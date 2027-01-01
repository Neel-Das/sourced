import Foundation

/// What the trials on a topic found, in numbers and in sentences built from
/// fixed templates. It reports what trials found, and never a verdict:
/// counting significant results against the rest would mistake small trials
/// for trials that showed nothing.
public struct EvidenceSummary: Equatable, Sendable {
    /// Fewer read trials than this is too little to summarize.
    public static let fewestTrials = 5

    /// Every result has an entry, zero included.
    public let counts: [TrialResult: Int]
    /// Trials favouring the treatment, and the comparison group. Nil when it
    /// isn't known whether more of the outcome is good.
    public let better: Int?
    public let worse: Int?
    /// How often a split between raised and lowered at least this uneven turns
    /// up by chance. For information only: it ignores size and every trial
    /// that found no clear difference. Nil when no trial found a direction.
    public let signTest: Double?
    /// The biggest read trials whose size is known, biggest first. Three at most.
    public let largest: [TrialFinding]
    public let headline: String
    public let detail: String

    public var read: Int { Self.read.reduce(0) { $0 + counts[$1, default: 0] } }
    /// Found, but without a result that could be read.
    public var unread: Int { counts[.unclear, default: 0] + counts[.notReported, default: 0] }

    private static let read: [TrialResult] = [.raised, .lowered, .noDifference]

    public init(_ map: EvidenceMap) {
        var counts = Dictionary(uniqueKeysWithValues: TrialResult.allCases.map { ($0, 0) })
        for finding in map.findings { counts[finding.reading.result, default: 0] += 1 }
        let raised = counts[.raised, default: 0], lowered = counts[.lowered, default: 0]
        self.counts = counts
        better = map.topic.higherIsBetter.map { $0 ? raised : lowered }
        worse = map.topic.higherIsBetter.map { $0 ? lowered : raised }
        signTest = Self.signTest(raised, lowered)
        largest = Array(map.findings
            .filter { Self.read.contains($0.reading.result) && $0.trial.participants != nil }
            .sorted { ($1.trial.participants ?? 0, $0.id) < ($0.trial.participants ?? 0, $1.id) }
            .prefix(3))

        let topic = map.topic, total = map.findings.count
        let readCount = raised + lowered + counts[.noDifference, default: 0]
        let unreadCount = total - readCount
        var sentences: [String] = []
        if readCount < Self.fewestTrials {
            headline = "Too little to summarize on \(topic.treatment) and \(topic.outcome)"
            sentences.append(total == 0 ? "No trials were found."
                : "\(Self.trials(total)) found, and \(readCount == 0 ? "none" : "only \(readCount)") could be read.")
        } else {
            headline = "\(readCount) trials compared \(topic.outcome) with and without \(topic.treatment)"
            let found = [TrialResult.raised, .lowered, .noDifference].compactMap { result -> String? in
                let count = counts[result, default: 0]
                return count == 0 ? nil : "\(count) found \(Self.phrase(result, topic))"
            }
            sentences.append(Self.list(found) + ".")
            if let first = largest.first, let size = first.trial.participants {
                sentences.append("The largest, with \(size.formatted(.number.locale(Locale(identifier: "en_US")))) people, found \(Self.phrase(first.reading.result, topic)).")
                if largest.count == 3 { sentences.append(Self.comparison(largest, topic)) }
            }
            if counts[.noDifference, default: 0] > 0 {
                sentences.append("No clear difference can also mean a trial was too small to tell.")
            }
            if unreadCount > 0 { sentences.append("\(unreadCount) more could not be read.") }
        }
        if map.isPartial { sentences.append("There may be more trials than were found here.") }
        detail = sentences.joined(separator: " ")
    }

    private static func comparison(_ largest: [TrialFinding], _ topic: EvidenceTopic) -> String {
        let results = largest.map(\.reading.result)
        if Set(results).count == 1 { return "The three largest all found \(phrase(results[0], topic))." }
        let parts = read.compactMap { result -> String? in
            let count = results.filter { $0 == result }.count
            return count == 0 ? nil : "\(count) found \(phrase(result, topic))"
        }
        return "Of the three largest, \(list(parts))."
    }

    private static func phrase(_ result: TrialResult, _ topic: EvidenceTopic) -> String {
        switch (result, topic.higherIsBetter) {
        case (.raised, true), (.lowered, false): "an improvement in \(topic.outcome)"
        case (.raised, false), (.lowered, true): "a worsening in \(topic.outcome)"
        case (.raised, nil): "an increase in \(topic.outcome)"
        case (.lowered, nil): "a decrease in \(topic.outcome)"
        default: "no clear difference"
        }
    }

    private static func trials(_ count: Int) -> String { count == 1 ? "1 trial was" : "\(count) trials were" }

    private static func list(_ parts: [String]) -> String {
        parts.count < 2 ? parts.joined() : parts.dropLast().joined(separator: ", ") + " and " + (parts.last ?? "")
    }

    /// Two-sided, as if each trial were a fair coin.
    static func signTest(_ one: Int, _ other: Int) -> Double? {
        let total = one + other
        guard total > 0 else { return nil }
        // Kept as logarithms, since the plain numbers overflow.
        let tail = (0...min(one, other)).reduce(0.0) { sum, k in
            sum + exp(lgamma(Double(total + 1)) - lgamma(Double(k + 1)) - lgamma(Double(total - k + 1)) - Double(total) * log(2))
        }
        return min(1, 2 * tail)
    }
}
