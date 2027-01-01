import EvidenceMap
import SwiftUI

/// Every trial on a topic, found and read on this phone.
struct EvidencePage: View {
    @StateObject private var model: EvidenceMapModel
    @Environment(\.dismiss) private var dismiss

    init(topic: EvidenceTopic) {
        _model = StateObject(wrappedValue: {
            let model = EvidenceMapModel(
                topic: topic,
                find: { try await TrialFinder().find($0) },
                reader: BundledTrialReader.shared,
                pin: { pinned($0, in: $1, topic: $2) })
            // About 7 in 10 of the labels shown at this cutoff are right. Not
            // good enough to ship: it is here to try the page with real trials.
            model.threshold = 0.7
            return model
        }())
    }

    var body: some View {
        let summary = EvidenceSummary(model.map)
        EvidenceMapView(model: model,
                        headline: "\(model.topic.treatment.sentenceCased) and \(model.topic.outcome).",
                        // Counts that are still climbing would read as findings.
                        detail: model.state == .done ? "\(summary.headline). \(summary.detail)" : "")
            .overlay(alignment: .topTrailing) {
                Button("Close", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(GlassPillStyle())
                    .padding(Theme.margin)
                    .accessibilityIdentifier("evidence.close")
            }
    }
}

/// Offers the page above the papers when a question names a treatment and an outcome.
struct EvidenceOffer: View {
    let topic: EvidenceTopic
    @State private var isOpen = false

    init?(question: String) {
        guard BundledTrialReader.isAvailable, let topic = evidenceTopic(for: question) else { return nil }
        self.topic = topic
    }

    var body: some View {
        Button("See every trial on \(topic.treatment) and \(topic.outcome)", systemImage: "chart.dots.scatter") { isOpen = true }
            .buttonStyle(GlassPillStyle())
            .accessibilityIdentifier("evidence.open")
            .fullScreenCover(isPresented: $isOpen) { EvidencePage(topic: topic) }
    }
}

/// The labelling model that ships in the app, loaded when first needed.
actor BundledTrialReader: TrialReader {
    static let shared = BundledTrialReader()
    private struct Missing: Error {}

    private static let model = Bundle.main.url(forResource: "TrialLabels", withExtension: "mlmodelc")
    private static let vocabulary = Bundle.main.url(forResource: "TrialVocabulary", withExtension: "txt")
    static var isAvailable: Bool { model != nil && vocabulary != nil }
    /// Measured on trials the model never learned from.
    static let temperature = 1.5

    private var reader: LabelReader?

    func read(_ trial: Trial, topic: EvidenceTopic) async throws -> TrialReading {
        if reader == nil {
            guard let model = Self.model, let vocabulary = Self.vocabulary else { throw Missing() }
            reader = try LabelReader(model: model, vocabulary: vocabulary, temperature: Self.temperature)
        }
        guard let reader else { throw Missing() }
        return try await reader.read(trial, topic: topic)
    }
}
