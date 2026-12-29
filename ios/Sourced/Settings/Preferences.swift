import Foundation

/// What the app remembers about how it was left, kept on the phone.
@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()

    @Published var hasOnboarded: Bool { didSet { defaults.set(hasOnboarded, forKey: "hasOnboarded") } }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hasOnboarded = defaults.bool(forKey: "hasOnboarded")
        // Earlier versions asked for topics. Don't keep what is no longer used.
        defaults.removeObject(forKey: "interests")
    }
}

/// Examples to offer in search until there is history. The same for everyone.
enum StarterQuestions {
    /// The ones in the starter library come first, so they work offline.
    static let all = [
        "how much protein is optimal for muscle growth",
        "how does caffeine affect sleep quality",
        "does eating more fiber improve gut health",
        "does exercise lower blood pressure",
        "does creatine affect kidney function",
        "does intermittent fasting help fat loss",
        "does exercise reduce anxiety",
        "does strength training reduce mortality risk",
        "how many sets per week build the most muscle",
        "does melatonin help you fall asleep faster",
        "is saturated fat bad for heart health",
        "does omega 3 reduce heart disease risk",
        "does magnesium improve sleep",
        "does walking help with weight loss",
        "does meditation lower stress",
        "does sauna use improve cardiovascular health",
    ]
}
