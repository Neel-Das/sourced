import EvidenceMap
import SwiftUI

/// Where a finding stands for the reader: on which side of the plot, and under
/// which filter.
enum EvidenceSide: CaseIterable {
    /// Worse and better, or less and more when neither is known to be good.
    case left, right
    case middle
    case unread

    init(_ result: TrialResult, _ topic: EvidenceTopic) {
        switch result {
        case .raised: self = topic.higherIsBetter == false ? .left : .right
        case .lowered: self = topic.higherIsBetter == false ? .right : .left
        case .noDifference: self = .middle
        case .unclear, .notReported: self = .unread
        }
    }

    func name(_ topic: EvidenceTopic) -> String {
        switch self {
        case .left: return topic.higherIsBetter == nil ? "Less" : "Worse"
        case .right: return topic.higherIsBetter == nil ? "More" : "Better"
        case .middle: return "No clear difference"
        case .unread: return "Couldn't read"
        }
    }

    /// Blue and coral, which stay apart for readers who can't tell red from
    /// green. Neither side is good or bad until the topic says so.
    func tint(_ topic: EvidenceTopic) -> Color {
        switch self {
        case .left: return topic.higherIsBetter == nil ? Theme.link : Theme.score(0)
        case .right: return Theme.link
        case .middle, .unread: return Theme.quality(.weak)
        }
    }
}

extension TrialFinding {
    func side(_ topic: EvidenceTopic) -> EvidenceSide { EvidenceSide(reading.result, topic) }

    /// "Better: less pain", so the reader needn't know which way is good.
    func resultWords(_ topic: EvidenceTopic) -> String {
        switch reading.result {
        case .raised, .lowered:
            let change = (reading.result == .raised ? "more " : "less ") + topic.outcome
            return topic.higherIsBetter == nil ? change.sentenceCased : "\(side(topic).name(topic)): \(change)"
        case .noDifference: return "No clear difference"
        case .unclear: return "Couldn't tell from the abstract"
        case .notReported: return "Abstract doesn't report \(topic.outcome)"
        }
    }
}

extension Trial {
    /// "Sleep Medicine · 2021 · 120 people".
    var details: String {
        [journal, year.map { String($0) }, participants.map(Self.people) ?? "size not given"]
            .compactMap { $0 }.joined(separator: " · ")
    }

    static func people(_ count: Int) -> String {
        count == 1 ? "1 person" : "\(count.formatted()) people"
    }

    /// PubMed IDs are numbers; anything else has no page to open.
    var page: URL? {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return URL(string: "https://pubmed.ncbi.nlm.nih.gov/\(id)/")
    }
}

extension PValue {
    /// "p < 0.05", never rounded and never in powers of ten.
    var words: String {
        let number = value.formatted(.number.precision(.significantDigits(1...8)).grouping(.never)
            .locale(Locale(identifier: "en_US_POSIX")))
        return "p \(sign.rawValue) \(number)"
    }
}
