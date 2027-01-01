import EvidenceMap
import Foundation

/// Finds every trial on a topic and reads them one after another, largest first.
@MainActor
final class EvidenceMapModel: ObservableObject {
    enum State: Equatable {
        case finding
        case reading(done: Int, total: Int)
        case done
        case failed(String)
    }

    typealias Find = @Sendable (EvidenceTopic) async throws -> (trials: [Trial], isPartial: Bool)
    typealias Pin = @Sendable (TrialResult, Trial, EvidenceTopic) -> (PValue?, String?)

    @Published private(set) var state = State.finding
    /// What has been read so far, in the order it was read.
    @Published private(set) var findings: [TrialFinding] = []

    let topic: EvidenceTopic
    /// Answers less sure than this are shown as unclear.
    var threshold = 0.9
    /// Every trial found, in the order they are read.
    private(set) var trials: [Trial] = []
    /// True when PubMed had more than were fetched.
    private(set) var isPartial = false

    private let find: Find
    private let reader: any TrialReader
    private let pin: Pin

    /// Read but not yet shown: redrawing for every trial would stutter.
    private var waiting: [TrialFinding] = []
    private var lastShown = ContinuousClock.now
    private var showSoon: Task<Void, Never>?
    private static let pause = Duration.milliseconds(200)
    private var readErrors = 0
    /// Counts runs, so one that was stopped can't write over the next.
    private var run = 0

    init(topic: EvidenceTopic, find: @escaping Find, reader: any TrialReader, pin: @escaping Pin) {
        self.topic = topic
        self.find = find
        self.reader = reader
        self.pin = pin
    }

    var map: EvidenceMap { EvidenceMap(topic: topic, findings: findings, isPartial: isPartial) }

    /// Runs until every trial is read or the task is cancelled. Calling it
    /// again carries on where it stopped.
    func start() async {
        guard state != .done else { return }
        run += 1
        let current = run
        if trials.isEmpty {
            state = .finding
            do {
                let found = try await find(topic)
                guard !isStopped(current) else { return }
                trials = Self.largestFirst(found.trials)
                isPartial = found.isPartial
            } catch {
                guard !isStopped(current), !(error is CancellationError) else { return }
                state = .failed("The trials couldn't be fetched. Check your connection and try again.")
                return
            }
        }

        state = .reading(done: findings.count, total: trials.count)
        for trial in trials.dropFirst(findings.count) {
            guard !isStopped(current) else { return }
            let answer = await Self.read(trial, topic: topic, threshold: threshold, reader: reader, pin: pin)
            guard !isStopped(current), let answer else { return stop(current) }
            if answer.failed { readErrors += 1 }
            waiting.append(answer.finding)
            showWhenDue()
        }
        show()

        if !trials.isEmpty, readErrors == trials.count {
            // Not one answer: the reader is broken, not the trials.
            findings = []
            readErrors = 0
            state = .failed("The trials were found, but this device couldn't read them.")
        } else {
            state = .done
        }
    }

    /// Whether this run should write nothing more.
    private func isStopped(_ current: Int) -> Bool {
        guard current == run, !Task.isCancelled else {
            stop(current)
            return true
        }
        return false
    }

    /// Keeps what was already read, so the next run needn't read it again.
    private func stop(_ current: Int) {
        if current == run { show() }
    }

    private func showWhenDue() {
        let elapsed = ContinuousClock.now - lastShown
        if elapsed >= Self.pause { return show() }
        guard showSoon == nil else { return }
        showSoon = Task { [weak self] in
            try? await Task.sleep(for: Self.pause - elapsed)
            guard !Task.isCancelled else { return }
            self?.show()
        }
    }

    private func show() {
        showSoon?.cancel()
        showSoon = nil
        guard !waiting.isEmpty else { return }
        findings += waiting
        waiting = []
        lastShown = .now
        state = .reading(done: findings.count, total: trials.count)
    }

    /// Trials that don't give a size come last. Equal ones keep their order.
    private static func largestFirst(_ trials: [Trial]) -> [Trial] {
        trials.enumerated().sorted { a, b in
            let sizes = (a.element.participants ?? -1, b.element.participants ?? -1)
            return sizes.0 == sizes.1 ? a.offset < b.offset : sizes.0 > sizes.1
        }.map(\.element)
    }

    /// Reads one trial, away from the main thread. Nil when cancelled.
    private nonisolated static func read(
        _ trial: Trial, topic: EvidenceTopic, threshold: Double, reader: any TrialReader, pin: @escaping Pin
    ) async -> (finding: TrialFinding, failed: Bool)? {
        let work = Task.detached(priority: .userInitiated) { () -> (finding: TrialFinding, failed: Bool)? in
            do {
                var reading = try await reader.read(trial, topic: topic)
                // Written so that a confidence that isn't a number fails too.
                if reading.result != .notReported, !(reading.confidence >= threshold) {
                    reading.result = .unclear
                }
                if reading.result == .notReported { return (TrialFinding(trial: trial, reading: reading), false) }
                let (pValue, quote) = pin(reading.result, trial, topic)
                return (TrialFinding(trial: trial, reading: reading, pValue: pValue, quote: quote), false)
            } catch {
                if error is CancellationError || Task.isCancelled { return nil }
                // One bad trial shouldn't end the page, or vanish from it.
                return (TrialFinding(trial: trial, reading: TrialReading(result: .unclear, confidence: 0)), true)
            }
        }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }
}
