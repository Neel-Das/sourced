import Foundation

/// "Does magnesium change sleep?", split into what was given and what was measured.
public struct EvidenceTopic: Codable, Equatable, Sendable {
    /// Shown to the reader, such as "magnesium" and "sleep".
    public var treatment: String
    public var outcome: String
    /// Every spelling to search for and recognize, lowercase, the shown one included.
    public var treatmentWords: [String]
    public var outcomeWords: [String]
    /// Whether more of the outcome is good (sleep) or bad (pain). Nil when that
    /// isn't known, and then nothing is called better or worse.
    public var higherIsBetter: Bool?

    public init(treatment: String, outcome: String, treatmentWords: [String], outcomeWords: [String], higherIsBetter: Bool?) {
        self.treatment = treatment
        self.outcome = outcome
        self.treatmentWords = treatmentWords
        self.outcomeWords = outcomeWords
        self.higherIsBetter = higherIsBetter
    }
}

/// One trial as found, before anything has read it.
public struct Trial: Codable, Equatable, Sendable, Identifiable {
    /// The PubMed ID.
    public var id: String
    public var title: String
    public var journal: String?
    public var year: Int?
    public var doi: String?
    public var pmcid: String?
    /// Abstract sentences in order, without section labels.
    public var sentences: [String]
    /// How many people took part, when the abstract says.
    public var participants: Int?

    public init(id: String, title: String, journal: String? = nil, year: Int? = nil, doi: String? = nil,
                pmcid: String? = nil, sentences: [String] = [], participants: Int? = nil) {
        self.id = id
        self.title = title
        self.journal = journal
        self.year = year
        self.doi = doi
        self.pmcid = pmcid
        self.sentences = sentences
        self.participants = participants
    }
}

/// What a trial reported for the outcome, against its comparison group.
public enum TrialResult: String, Codable, CaseIterable, Sendable {
    /// Significantly more, or less, of the outcome than the comparison group.
    case raised, lowered
    /// Tested, and no significant difference found. Not proof of no effect.
    case noDifference
    /// Tested, but it couldn't be read with enough confidence to say.
    case unclear
    /// Nothing about this treatment and outcome in the text that could be read.
    case notReported
}

/// A reader's answer. `confidence` is calibrated: of answers at 0.9, 9 in 10 are right.
public struct TrialReading: Codable, Equatable, Sendable {
    public var result: TrialResult
    public var confidence: Double
    public init(result: TrialResult, confidence: Double) {
        self.result = result
        self.confidence = confidence
    }
}

public protocol TrialReader: Sendable {
    func read(_ trial: Trial, topic: EvidenceTopic) async throws -> TrialReading
}

/// A p-value as printed: "p < 0.05" is not the same as "p = 0.05".
public struct PValue: Codable, Equatable, Sendable {
    public enum Sign: String, Codable, Sendable { case equal = "=", below = "<", above = ">" }
    public var sign: Sign
    public var value: Double
    public init(_ sign: Sign, _ value: Double) {
        self.sign = sign
        self.value = value
    }
}

/// One trial, read.
public struct TrialFinding: Codable, Equatable, Sendable, Identifiable {
    public var trial: Trial
    public var reading: TrialReading
    /// The p-value and sentence for this outcome, when one could be pinned down.
    public var pValue: PValue?
    public var quote: String?
    public var id: String { trial.id }

    public init(trial: Trial, reading: TrialReading, pValue: PValue? = nil, quote: String? = nil) {
        self.trial = trial
        self.reading = reading
        self.pValue = pValue
        self.quote = quote
    }
}

/// Every trial found on a topic, including those that couldn't be read.
public struct EvidenceMap: Codable, Equatable, Sendable {
    public var topic: EvidenceTopic
    public var findings: [TrialFinding]
    /// True when PubMed had more than were fetched.
    public var isPartial: Bool
    public init(topic: EvidenceTopic, findings: [TrialFinding], isPartial: Bool = false) {
        self.topic = topic
        self.findings = findings
        self.isPartial = isPartial
    }
}
