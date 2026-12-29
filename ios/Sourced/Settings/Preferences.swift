import Foundation

/// What the reader told us about themselves, kept on the phone.
@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()

    @Published var hasOnboarded: Bool { didSet { defaults.set(hasOnboarded, forKey: "hasOnboarded") } }
    /// Topics to suggest questions about. Empty means no preference.
    @Published var interests: Set<Interest> {
        didSet { defaults.set(interests.map(\.rawValue).sorted(), forKey: "interests") }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hasOnboarded = defaults.bool(forKey: "hasOnboarded")
        interests = Set((defaults.stringArray(forKey: "interests") ?? []).compactMap(Interest.init))
    }

    /// Questions to offer in search, drawn evenly from the chosen topics.
    /// Topics with a built-in answer come first, so they work offline.
    var starterQuestions: [String] {
        let topics = Interest.allCases.filter { interests.isEmpty || interests.contains($0) }
        let deepest = topics.map(\.questions.count).max() ?? 0
        return (0..<deepest).flatMap { round in
            topics.compactMap { $0.questions.indices.contains(round) ? $0.questions[round] : nil }
        }
    }
}

enum Interest: String, CaseIterable, Identifiable {
    case strength, sleep, nutrition, heart, supplements, weight, mind, longevity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .strength: return "Strength"
        case .sleep: return "Sleep"
        case .nutrition: return "Nutrition"
        case .heart: return "Heart health"
        case .supplements: return "Supplements"
        case .weight: return "Weight"
        case .mind: return "Mind"
        case .longevity: return "Longevity"
        }
    }

    var symbol: String {
        switch self {
        case .strength: return "dumbbell"
        case .sleep: return "moon"
        case .nutrition: return "leaf"
        case .heart: return "heart"
        case .supplements: return "pills"
        case .weight: return "scalemass"
        case .mind: return "brain"
        case .longevity: return "hourglass"
        }
    }

    /// The first of each, where possible, is in the starter library.
    var questions: [String] {
        switch self {
        case .strength:
            return ["how much protein is optimal for muscle growth",
                    "how many sets per week build the most muscle"]
        case .sleep:
            return ["how does caffeine affect sleep quality",
                    "does melatonin help you fall asleep faster"]
        case .nutrition:
            return ["does eating more fiber improve gut health",
                    "is saturated fat bad for heart health"]
        case .heart:
            return ["does exercise lower blood pressure",
                    "does omega 3 reduce heart disease risk"]
        case .supplements:
            return ["does creatine affect kidney function",
                    "does magnesium improve sleep"]
        case .weight:
            return ["does intermittent fasting help fat loss",
                    "does walking help with weight loss"]
        case .mind:
            return ["does exercise reduce anxiety",
                    "does meditation lower stress"]
        case .longevity:
            return ["does strength training reduce mortality risk",
                    "does sauna use improve cardiovascular health"]
        }
    }
}
