import Foundation
import SearchPipeline

/// Splits "does magnesium help sleep" into what is taken and what it might
/// change. Nil unless the question names exactly one of each: a wrong guess
/// would gather the wrong trials.
public func evidenceTopic(for question: String) -> EvidenceTopic? {
    var rest = " " + plainText(question).replacingOccurrences(of: #"[^a-z0-9'-]+"#, with: " ", options: .regularExpression) + " "
    // Too little of something, or its harms, is a different question.
    if rest.has(aDifferentQuestion) { return nil }

    var treatments: [Subject] = [], outcomes: [Subject] = []
    for (phrase, subject) in phrases where rest.contains(" \(phrase) ") {
        // Blanked once read, so "strength training" isn't also "strength".
        rest = rest.replacingOccurrences(of: " \(phrase) ", with: " | ")
        if subject.isOutcome {
            if !outcomes.contains(subject) { outcomes.append(subject) }
        } else if !treatments.contains(subject) { treatments.append(subject) }
    }
    guard treatments.count == 1, outcomes.count == 1 else { return nil }
    return EvidenceTopic(treatment: treatments[0].name, outcome: outcomes[0].name,
                         treatmentWords: treatments[0].words, outcomeWords: outcomes[0].words,
                         higherIsBetter: outcomes[0].higherIsBetter)
}

private let aDifferentQuestion = #"\b(?:deficien\w*|withdrawal|overdose|toxicity|side effects?|dogs?|cats?|rats?|mice|horses?)\b"#

/// Something taken or done, or something measured.
struct Subject: Equatable, Sendable {
    var name: String
    /// What a reader might type, besides the name.
    var typed: [String] = []
    /// What papers call it, the name included.
    var words: [String]
    var isOutcome = false
    var higherIsBetter: Bool?

    static func treatment(_ name: String, _ others: [String] = [], typed: [String] = [], lexicon: String? = nil) -> Subject {
        Subject(name: name, typed: typed, words: allWords(name, others, lexicon))
    }

    static func outcome(_ name: String, higherIsBetter: Bool, _ others: [String] = [], typed: [String] = [],
                        lexicon: String? = nil) -> Subject {
        Subject(name: name, typed: typed, words: allWords(name, others, lexicon), isOutcome: true, higherIsBetter: higherIsBetter)
    }

    /// The app's own lexicon already knows what papers call many of these.
    private static func allWords(_ name: String, _ others: [String], _ lexicon: String?) -> [String] {
        let known = lexicon.flatMap { lexiconTerms(for: $0).concepts.first } ?? []
        var seen = Set<String>()
        return ([name] + others + known).filter { seen.insert($0).inserted }
    }
}

let treatmentSubjects: [Subject] = [
    // Supplements
    .treatment("magnesium"),
    .treatment("creatine"),
    .treatment("vitamin d", ["vitamin d3", "cholecalciferol", "ergocalciferol", "vitamin d2"]),
    .treatment("vitamin c", ["ascorbic acid"]),
    .treatment("vitamin b12", ["cobalamin", "b12", "methylcobalamin", "cyanocobalamin"]),
    .treatment("vitamin e", ["tocopherol", "alpha-tocopherol"]),
    .treatment("vitamin k", ["vitamin k2", "menaquinone", "phylloquinone"]),
    .treatment("folic acid", ["folate", "methylfolate"]),
    .treatment("zinc"),
    .treatment("iron", ["ferrous", "ferric"], typed: ["iron supplements"]),
    .treatment("calcium"),
    .treatment("potassium"),
    .treatment("omega-3", ["omega 3", "n-3", "fish oil", "eicosapentaenoic", "docosahexaenoic", "epa", "dha"], typed: ["omega-3s", "fish oils"]),
    .treatment("ashwagandha", ["withania", "withania somnifera"]),
    .treatment("curcumin", ["turmeric", "curcuma", "curcuminoid"]),
    .treatment("melatonin"),
    .treatment("probiotics", ["probiotic", "lactobacillus", "bifidobacterium", "synbiotic"]),
    .treatment("caffeine", lexicon: "caffeine"),
    .treatment("l-theanine", ["theanine"]),
    .treatment("valerian", ["valeriana"], typed: ["valerian root"]),
    .treatment("st john's wort", ["st. john's wort", "hypericum"], typed: ["st johns wort"]),
    .treatment("saffron", ["crocus sativus", "crocin"]),
    .treatment("rhodiola", ["rhodiola rosea"]),
    .treatment("ginkgo", ["ginkgo biloba", "egb 761"]),
    .treatment("ginseng", ["panax"]),
    .treatment("bacopa", ["bacopa monnieri", "brahmi"]),
    .treatment("lavender", ["lavandula", "silexan"]),
    .treatment("chamomile", ["matricaria"]),
    .treatment("ginger", ["zingiber"]),
    .treatment("garlic", ["allium sativum"]),
    .treatment("echinacea"),
    .treatment("elderberry", ["sambucus"]),
    .treatment("berberine"),
    .treatment("cinnamon", ["cinnamomum"]),
    .treatment("psyllium", ["ispaghula"]),
    .treatment("glucosamine"),
    .treatment("chondroitin"),
    .treatment("collagen"),
    .treatment("coenzyme q10", ["ubiquinone", "ubiquinol", "coq10"]),
    .treatment("glycine"),
    .treatment("beta-alanine", ["beta alanine"]),
    .treatment("citrulline", ["l-citrulline"]),
    .treatment("beetroot", ["beetroot juice", "dietary nitrate"], typed: ["beets", "beet juice"]),
    .treatment("protein", ["whey", "protein supplementation", "dietary protein"], typed: ["protein powder", "protein shakes", "whey protein"]),
    .treatment("cannabidiol", ["cbd"]),
    .treatment("green tea", ["camellia sinensis", "egcg", "green tea extract"]),
    // Diets
    .treatment("intermittent fasting", ["time-restricted", "alternate-day fasting", "intermittent energy restriction"], typed: ["fasting", "time-restricted eating"], lexicon: "intermittent fasting"),
    .treatment("ketogenic diet", typed: ["keto", "keto diet", "low carb", "low-carb", "low carb diet"], lexicon: "keto"),
    .treatment("mediterranean diet", ["mediterranean"]),
    .treatment("dash diet", ["dietary approaches to stop hypertension"]),
    .treatment("vegan diet", ["vegan", "plant-based diet", "vegetarian diet"], typed: ["plant based diet"]),
    // Exercise and mind
    .treatment("exercise", ["aerobic training", "resistance training", "physical activity"], typed: ["working out", "workouts", "exercising"]),
    .treatment("strength training", typed: ["lifting weights", "weight lifting", "weightlifting", "weight training", "resistance training"], lexicon: "strength training"),
    .treatment("aerobic exercise", ["walking", "cycling"], typed: ["cardio", "running", "jogging"], lexicon: "cardio"),
    .treatment("walking"),
    .treatment("yoga"),
    .treatment("tai chi", ["taiji"]),
    .treatment("pilates"),
    .treatment("meditation", ["mindfulness", "mindfulness-based"]),
    .treatment("acupuncture", ["electroacupuncture"]),
    .treatment("massage"),
    // Medicines
    .treatment("metformin"),
    .treatment("semaglutide", typed: ["ozempic", "wegovy"]),
    .treatment("tirzepatide", typed: ["mounjaro", "zepbound"]),
    .treatment("ibuprofen", typed: ["advil"]),
    .treatment("paracetamol", ["acetaminophen"], typed: ["tylenol"]),
    .treatment("aspirin", ["acetylsalicylic acid"]),
    .treatment("statins", ["statin", "atorvastatin", "rosuvastatin", "simvastatin", "pravastatin"]),
    .treatment("sertraline", typed: ["zoloft"]),
    .treatment("fluoxetine", typed: ["prozac"]),
    .treatment("escitalopram", typed: ["lexapro"]),
    .treatment("ketamine", ["esketamine"]),
    .treatment("psilocybin", typed: ["magic mushrooms"]),
]

let outcomeSubjects: [Subject] = [
    .outcome("sleep", higherIsBetter: true, ["psqi", "sleep onset", "sleep efficiency"], typed: ["sleeping", "fall asleep"], lexicon: "sleep"),
    .outcome("depression", higherIsBetter: false, ["depressive", "depressed", "beck depression inventory", "bdi", "hamd", "ham-d", "phq-9", "madrs"]),
    .outcome("anxiety", higherIsBetter: false, ["anxious", "ham-a", "stai", "gad-7"]),
    .outcome("stress", higherIsBetter: false, ["perceived stress", "psychological stress"]),
    .outcome("memory", higherIsBetter: true, ["cognition", "cognitive", "recall"], typed: ["brain fog"]),
    .outcome("pain", higherIsBetter: false, ["womac", "analgesia", "analgesic"], typed: ["aches"]),
    .outcome("headaches", higherIsBetter: false, ["headache", "migraine"]),
    .outcome("muscle soreness", higherIsBetter: false, typed: ["sore muscles", "soreness"], lexicon: "soreness"),
    .outcome("blood pressure", higherIsBetter: false, ["systolic", "diastolic"], typed: ["high blood pressure"], lexicon: "blood pressure"),
    .outcome("weight", higherIsBetter: false, ["weight loss", "weight gain", "bmi", "body mass index"], typed: ["lose weight", "losing weight"], lexicon: "weight loss"),
    .outcome("body fat", higherIsBetter: false, ["fat mass", "fat loss", "adiposity", "visceral fat"], typed: ["belly fat", "lose fat", "burn fat", "losing fat"]),
    .outcome("strength", higherIsBetter: true, ["muscle strength", "muscular strength", "one-repetition maximum", "1rm", "grip strength", "handgrip"], typed: ["stronger"]),
    .outcome("muscle", higherIsBetter: true, ["muscle mass", "lean mass", "lean body mass", "fat-free mass", "hypertrophy", "muscle thickness"],
             typed: ["muscles", "muscle growth", "build muscle", "building muscle", "gain muscle", "muscle gain"]),
    .outcome("cholesterol", higherIsBetter: false, ["ldl", "ldl-c", "low-density lipoprotein"], typed: ["high cholesterol"]),
    .outcome("colds", higherIsBetter: false, ["common cold", "cold", "upper respiratory tract infection", "upper respiratory infection"]),
    .outcome("blood sugar", higherIsBetter: false, ["hba1c", "fasting plasma glucose", "insulin resistance"], typed: ["glucose"], lexicon: "blood sugar"),
    .outcome("inflammation", higherIsBetter: false, ["c-reactive protein", "crp", "inflammatory"]),
    .outcome("fatigue", higherIsBetter: false, ["tiredness"], typed: ["tired"]),
]

/// Longest first, so "strength training" is claimed before "strength".
private let phrases: [(String, Subject)] = (treatmentSubjects + outcomeSubjects)
    .flatMap { subject in Set(subject.words + subject.typed + [subject.name]).map { (plainText($0), subject) } }
    .sorted { ($1.0.count, $0.0) < ($0.0.count, $1.0) }

/// Lowercase, with one spelling of each dash, quote and space.
func plainText(_ text: String) -> String {
    text.lowercased()
        .replacingOccurrences(of: #"[\x{2010}-\x{2015}\x{2212}]"#, with: "-", options: .regularExpression)
        .replacingOccurrences(of: "\u{2019}", with: "'")
        .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
}

/// Finds any of these words in plain text, plurals included, never inside a longer word.
func matcher(_ words: [String]) -> String {
    let any = words.sorted { ($1.count, $0) < ($0.count, $1) }.map { NSRegularExpression.escapedPattern(for: plainText($0)) }
    // A cold sore or cold water isn't a cold.
    return #"(?<![a-z0-9])(?!cold[ -](?:sores?|pressor|water|exposure|stress|pain|stimul|ischemi|storage))(?:"#
        + any.joined(separator: "|") + #")(?:e?s)?(?![a-z0-9])"#
}

extension String {
    func has(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
}
