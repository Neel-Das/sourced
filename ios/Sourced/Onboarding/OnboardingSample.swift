import Foundation

/// A question the introduction can answer with no connection, from the papers
/// shipped with the app. Read straight from that set, never from the reader's
/// own saved searches, so replaying the introduction can't touch or show them.
struct OnboardingSample: Identifiable, Equatable {
    let question: String
    let papers: [Paper]
    /// One result that held up and one that didn't, to show the tag at work.
    let claims: [SummaryClaim]
    let citedPapers: [Paper]

    var id: String { question }

    private static let questions = [
        "does magnesium improve sleep",
        "how does caffeine affect sleep quality",
        "does creatine affect kidney function",
        "how much protein is optimal for muscle growth",
    ]

    static func all(from starter: Starter?) -> [OnboardingSample] {
        guard let starter else { return [] }
        return questions.compactMap { question in
            guard let search = starter.searches.first(where: { $0.query == question }),
                  let summary = starter.summaries.first(where: { $0.query == question }),
                  let held = summary.claims.first(where: { $0.significance == .significant }),
                  let didNot = summary.claims.first(where: { $0.significance == .notSignificant })
            else { return nil }
            return OnboardingSample(question: question, papers: search.papers,
                                    claims: [held, didNot], citedPapers: summary.citedPapers)
        }
    }
}
