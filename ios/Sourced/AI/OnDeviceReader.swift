import Foundation
import PaperWriting
import SearchModels
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Has the AI built into this device read papers: free, private and offline.
///
/// It is slow, so the wait is hidden rather than shown. The verdict comes first
/// and alone, and the top papers are read while the reader is still looking at
/// the results. A paper they open always goes ahead of those.
@MainActor
final class OnDeviceReader {
    static let shared: OnDeviceReader = {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "aiStubDevice") {
            return OnDeviceReader(status: { .ready }) { _, _ in
                try await Task.sleep(for: .seconds(0.3))
                return "This paper looked at how people trained."
            }
        }
        // Tests need the same words every time.
        if UserDefaults.standard.bool(forKey: "SOURCED_SERVER_SEARCH") || UserDefaults.standard.string(forKey: "aiStub") != nil
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return OnDeviceReader(status: { .unsupported }) { _, _ in "" }
        }
        #endif
        return OnDeviceReader(status: { AppleModel.status }, write: AppleModel.write)
    }()

    enum Status {
        case ready
        /// This device could, once Apple Intelligence is turned on.
        case turnedOff
        /// Still being downloaded by the system.
        case preparing
        case unsupported
    }

    typealias Write = @Sendable (ShortPrompt, _ longest: Int) async throws -> String

    /// How many results are read before they are opened. More would spend the
    /// battery on papers nobody opens.
    static let headStart = 5

    private let library: Library
    private let readStatus: () -> Status
    private let write: Write
    /// Verdicts whose paper isn't finished. Nil inside is one that couldn't be trusted.
    private var verdicts: [String: String?] = [:]
    private var verdictWork: [String: Task<String?, Error>] = [:]
    private var designWork: [String: Task<String, Error>] = [:]
    /// The paper being read ahead of time, and how many opened ones are waiting.
    private var ahead: String?
    private var waiting = 0

    init(library: Library = .shared, status: @escaping () -> Status, write: @escaping Write) {
        self.library = library
        readStatus = status
        self.write = write
    }

    var status: Status { readStatus() }
    var isReady: Bool { status == .ready }

    // MARK: An opened paper

    /// Nil when nothing it wrote could be trusted.
    func verdict(for paper: Paper) async throws -> String? {
        try await urgently(paper) { try await self.findVerdict(paper) }
    }

    /// The rest, once the verdict is up. Saves the paper, so it is instant next time.
    func finish(_ paper: Paper, verdict: String) async throws -> PaperExplanation {
        try await urgently(paper) { try await self.findRest(paper, verdict: verdict) }
    }

    private func urgently<Answer>(_ paper: Paper, _ work: () async throws -> Answer) async throws -> Answer {
        waiting += 1
        defer { waiting -= 1 }
        // Two at once would halve the speed of the one being waited for.
        if let ahead, ahead != paper.id {
            verdictWork[ahead]?.cancel()
            designWork[ahead]?.cancel()
        }
        return try await work()
    }

    // MARK: Reading ahead

    /// Reads the first of these before anyone asks: every verdict, then the rest.
    /// Stops when its task is cancelled.
    func readAhead(_ papers: [Paper]) async {
        let papers = papers.prefix(Self.headStart).filter { !($0.abstract ?? "").isBlank && library.explanation(for: $0.id) == nil }
        for isFirstPass in [true, false] {
            for paper in papers {
                var isDone = false
                while !isDone {
                    while waiting > 0, !Task.isCancelled { try? await Task.sleep(for: .seconds(0.2)) }
                    guard !Task.isCancelled, canReadAhead else { return }
                    ahead = paper.id
                    defer { ahead = nil }
                    do {
                        let verdict = try await findVerdict(paper)
                        if !isFirstPass, let verdict { _ = try await findRest(paper, verdict: verdict) }
                        isDone = true
                    } catch {
                        // Stopped for a paper someone opened: come back to it.
                        // Anything else will come up again if this one is opened.
                        isDone = !(error.isCancellation || waiting > 0)
                    }
                }
            }
        }
    }

    private var canReadAhead: Bool {
        let process = ProcessInfo.processInfo
        return isReady && !process.isLowPowerModeEnabled && process.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue
            && UIApplication.shared.applicationState != .background
    }

    // MARK: Writing

    /// Work outlives whoever asked for it, so leaving a paper and coming back
    /// doesn't start again.
    private func findVerdict(_ paper: Paper) async throws -> String? {
        let id = paper.id
        if let known = verdicts[id] { return known }
        if let saved = library.explanation(for: id) { return saved.verdict }
        if let work = verdictWork[id], !work.isCancelled { return try await work.value }
        let write = write
        let work = Task { () throws -> String? in
            let record = try PaperRecord(paper)
            guard let prompt = shortVerdictPrompt(for: record), let again = shortVerdictPrompt(for: record, isSecondTry: true) else { return nil }
            let first = try await write(prompt, 90)
            if let verdict = checkedShortVerdict(first, paper: record) { return verdict }
            return checkedShortVerdict(try await write(again, 90), paper: record, firstTry: first)
        }
        verdictWork[id] = work
        defer { if verdictWork[id] == work { verdictWork[id] = nil } }
        let verdict = try await work.value
        verdicts[id] = .some(verdict)
        return verdict
    }

    private func findRest(_ paper: Paper, verdict: String) async throws -> PaperExplanation {
        let id = paper.id
        if let saved = library.explanation(for: id) { return saved }
        let work: Task<String, Error>
        if let running = designWork[id], !running.isCancelled {
            work = running
        } else {
            let write = write
            work = Task {
                let record = try PaperRecord(paper)
                guard let prompt = shortDesignPrompt(for: record) else { return "" }
                return checkedShortDesign(try await write(prompt, 130), paper: record)
            }
            designWork[id] = work
        }
        defer { if designWork[id] == work { designWork[id] = nil } }
        let explanation = PaperExplanation(paperID: id, verdict: verdict, design: try await work.value, isOnDevice: true)
        library.save(explanation)
        verdicts[id] = nil
        return explanation
    }
}

/// Apple's own model. Needs iOS 26 and an iPhone 15 Pro or later.
private enum AppleModel {
    static var status: OnDeviceReader.Status {
        #if canImport(FoundationModels)
        if #available(iOS 26, *) {
            switch model.availability {
            case .available: return .ready
            case .unavailable(.appleIntelligenceNotEnabled): return .turnedOff
            case .unavailable(.modelNotReady): return .preparing
            default: return .unsupported
            }
        }
        #endif
        return .unsupported
    }

    static let write: OnDeviceReader.Write = { prompt, longest in
        #if canImport(FoundationModels)
        if #available(iOS 26, *) {
            let session = LanguageModelSession(model: model, instructions: prompt.instructions)
            return try await session.respond(to: prompt.user, options: GenerationOptions(sampling: .greedy, maximumResponseTokens: longest)).content
        }
        #endif
        throw CancellationError()
    }

    #if canImport(FoundationModels)
    /// Restating a published abstract, which the stricter setting often refuses
    /// when it is about drugs or disease.
    @available(iOS 26, *)
    private static var model: SystemLanguageModel { SystemLanguageModel(guardrails: .permissiveContentTransformations) }
    #endif
}
