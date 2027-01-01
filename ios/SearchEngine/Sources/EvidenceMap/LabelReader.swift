import CoreML
import Foundation

/// Reads trials with a small model that only picks one of four labels. It writes
/// nothing, so it can be wrong but can't make anything up.
public actor LabelReader: TrialReader {
    public enum Problem: Error { case unusable }

    private let model: MLModel
    private let words: WordPieces
    private let length: Int
    /// Softens the model's confidence to match how often it is right.
    private let temperature: Double
    private static let labels: [TrialResult] = [.raised, .lowered, .noDifference, .notReported]

    /// A compiled model with its vocabulary beside it.
    public init(model url: URL, vocabulary: URL, temperature: Double, units: MLComputeUnits = .cpuAndNeuralEngine) throws {
        let settings = MLModelConfiguration()
        settings.computeUnits = units
        model = try MLModel(contentsOf: url, configuration: settings)
        guard let words = WordPieces(vocabulary: try String(contentsOf: vocabulary, encoding: .utf8)),
              let shape = model.modelDescription.inputDescriptionsByName["ids"]?.multiArrayConstraint?.shape, shape.count == 2
        else { throw Problem.unusable }
        self.words = words
        self.temperature = temperature
        length = shape[1].intValue
    }

    public func read(_ trial: Trial, topic: EvidenceTopic) async throws -> TrialReading {
        guard !trial.sentences.isEmpty else { return TrialReading(result: .notReported, confidence: 1) }
        let scores = try scores(treatment: topic.treatment, outcome: topic.outcome, abstract: trial.sentences.joined(separator: " "))
        let top = scores.max() ?? 0
        let powers = scores.map { exp(($0 - top) / temperature) }, sum = powers.reduce(0, +)
        let best = powers.indices.max { powers[$0] < powers[$1] } ?? 3
        return TrialReading(result: Self.labels[best], confidence: powers[best] / sum)
    }

    /// Before any softening, in the order of `labels`.
    public func scores(treatment: String, outcome: String, abstract: String) throws -> [Double] {
        let input = words.input(treatment: treatment, outcome: outcome, abstract: abstract, length: length)
        let mask = (0..<length).map { Int32($0 < input.count ? 1 : 0) }
        let features = try MLDictionaryFeatureProvider(dictionary: [
            "ids": array(input.ids), "mask": array(mask), "parts": array(input.isAbstract),
        ])
        guard let out = try model.prediction(from: features).featureValue(for: "scores")?.multiArrayValue,
              out.count == Self.labels.count else { throw Problem.unusable }
        return (0..<out.count).map { out[$0].doubleValue }
    }

    private func array(_ values: [Int32]) throws -> MLMultiArray {
        let array = try MLMultiArray(shape: [1, NSNumber(value: values.count)], dataType: .int32)
        for (index, value) in values.enumerated() { array[index] = NSNumber(value: value) }
        return array
    }
}
