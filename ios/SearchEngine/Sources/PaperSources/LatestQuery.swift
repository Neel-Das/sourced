import Foundation

/// The subjects the latest papers can be narrowed to.
public enum LatestTopic: String, CaseIterable, Codable, Sendable {
    case all, lifting, nutrition, supplements, sleep, heart, weightLoss, mentalHealth

    /// What papers on it have in their titles. Only titles: an abstract that
    /// mentions sleep once isn't a paper about sleep.
    var titleWords: [String] {
        switch self {
        case .all:
            return Self.allCases.filter { $0 != .all }.flatMap(\.titleWords)
        case .lifting:
            return ["resistance training", "resistance exercise", "strength training", "weight training",
                    "weightlifting", "powerlifting", "bodybuilding", "muscle hypertrophy", "resistance-trained",
                    "strength and conditioning", "one-repetition maximum", "strength athletes", "deadlift",
                    "bench press"]
        case .nutrition:
            return ["diet quality", "mediterranean diet", "dietary pattern", "dietary patterns", "dietary intake",
                    "protein intake", "dietary protein", "ultra-processed", "intermittent fasting",
                    "time-restricted eating", "plant-based diet", "plant-based diets", "vegetarian", "vegan",
                    "ketogenic diet", "low-carbohydrate", "dietary fiber", "dietary fibre", "sugar-sweetened",
                    "coffee", "healthy eating", "red meat", "whole grain", "olive oil", "fruit and vegetable",
                    "healthy diet", "diet and", "diets", "eating patterns", "food intake"]
        case .supplements:
            return ["supplementation", "dietary supplement", "dietary supplements", "creatine", "caffeine",
                    "whey protein", "omega-3", "probiotics", "multivitamin", "ashwagandha", "beta-alanine",
                    "melatonin", "collagen peptides"]
        case .sleep:
            return ["sleep", "insomnia"]
        case .heart:
            return ["cardiovascular disease", "cardiovascular risk", "cardiovascular health",
                    "cardiovascular events", "heart disease", "heart health", "blood pressure", "hypertension",
                    "cholesterol", "heart attack", "cardiorespiratory fitness", "cardiometabolic"]
        case .weightLoss:
            return ["weight loss", "weight management", "weight reduction", "weight regain", "weight gain",
                    "fat loss", "fat mass", "body weight", "semaglutide", "tirzepatide", "caloric restriction",
                    "calorie restriction", "obesity treatment", "body composition"]
        case .mentalHealth:
            return ["depression", "depressive symptoms", "anxiety", "mental health", "psychological distress",
                    "mindfulness", "well-being", "wellbeing", "perceived stress", "stress management", "burnout"]
        }
    }
}

/// One view of the latest papers: a topic, and what was typed.
public struct LatestQuery: Hashable, Sendable {
    public var topic: LatestTopic
    /// The things typed, each with every name papers use for it.
    public var concepts: [[String]]

    public init(topic: LatestTopic, concepts: [[String]] = []) {
        self.topic = topic
        self.concepts = concepts.map { $0.map(Self.plain).filter { !$0.isEmpty } }.filter { !$0.isEmpty }
    }

    /// What to ask PubMed, best first. The next is only for when one finds nothing.
    var searches: [String] {
        guard !concepts.isEmpty else {
            return [Self.any(topic.titleWords, in: "ti") + Self.aboutPeople + Self.realPapers
                    + Self.without(Self.notHealth + Self.clinical, in: "ti") + Self.without(Self.proceedings, in: "ta")]
        }
        // Someone who types "rabbits" means it.
        let typed = Set(concepts.joined())
        let limits = (topic == .all ? "" : " AND " + Self.any(topic.titleWords, in: "ti"))
            + Self.aboutPeople + Self.realPapers + Self.without(Self.notHealth.filter { !typed.contains($0) }, in: "ti")
        return ["ti", "tiab"].map { field in
            concepts.map { Self.any($0, in: field) }.joined(separator: " AND ") + limits
        }
    }

    /// Quotes and brackets are PubMed's own syntax, so typed ones can't stay.
    private static func plain(_ words: String) -> String {
        words.map { "\"[]()*:".contains($0) ? " " : String($0) }.joined().collapsed
    }

    private static func any(_ words: [String], in field: String) -> String {
        "(" + words.map { "\"\($0)\"[\(field)]" }.joined(separator: " OR ") + ")"
    }

    private static func without(_ words: [String], in field: String) -> String {
        words.isEmpty ? "" : " NOT " + any(words, in: field)
    }

    // The newest records have no subject headings yet, so what a paper is
    // about has to be judged by its own words.

    private static let aboutPeople = " AND " + any(
        ["participants", "adults", "men", "women", "people", "individuals", "children", "adolescents", "students",
         "athletes", "humans", "patients", "trial", "trials", "cohort", "systematic review", "meta-analysis"],
        in: "tiab")

    private static let realPapers = " AND english[la] AND hasabstract"
        + without(["retracted publication", "retraction notice", "expression of concern", "published erratum",
                   "corrected and republished article", "editorial", "letter", "comment", "news",
                   "newspaper article", "biography", "historical article", "interview", "personal narrative",
                   "video-audio media", "clinical trial protocol"], in: "pt")
        + " NOT (animals[mh:noexp] NOT humans[mh:noexp])"

    /// Farming, animals and materials use the same words: "supplementation"
    /// is mostly about feed, and coffee grounds make batteries.
    private static let notHealth = [
        "mice", "mouse", "murine", "rat", "rats", "rodent", "rodents", "piglets", "pigs", "broiler", "broilers",
        "chickens", "hens", "cattle", "cows", "calves", "lambs", "lamb", "sheep", "goats", "horses", "dogs",
        "rabbits", "cats", "zebrafish", "fish", "drosophila", "plant growth", "soil", "seedlings", "in vitro",
        "nanoparticles", "films", "protocol", "study protocol",
    ]

    /// Hospital care and research tools. Left out of the topics, which are for
    /// everyday health, but still found by typing.
    private static let clinical = [
        "surgery", "surgical", "postoperative", "preoperative", "perioperative", "transplant", "transplantation",
        "carcinoma", "cancer", "tumor", "sepsis", "case report", "machine learning", "deep learning", "nomogram",
        "psychometric", "validation", "nurses", "nursing", "critically ill", "intensive care", "preterm",
        "neonatal", "hospitalized", "electronic health records", "mendelian randomization", "genetic", "gene",
        "scale", "questionnaire", "global burden", "catheter", "ablation", "stenosis", "thrombectomy", "valve",
        "orthosis", "domain adaptation", "sleep staging", "intracranial", "hiv", "neural network",
        "artificial intelligence", "large language models", "diagnostic performance", "diagnostic accuracy",
        "inpatient", "in-patient", "inpatients", "fmri", "resting-state", "eeg", "radiotherapy", "chemotherapy",
        "metastatic", "guideline", "policy", "caregivers", "very low birth weight", "dialysis", "hemodialysis",
        "copd", "chronic obstructive pulmonary disease", "cystic fibrosis", "schizophrenia", "stroke",
        "pulmonary hypertension", "portal hypertension", "pulmonary arterial hypertension", "reliability",
        "validity", "graft", "biomarker", "biomarkers", "index",
    ]

    /// Engineering conferences whose papers PubMed lists in bulk.
    private static let proceedings = ["annu int conf ieee eng med biol soc", "amia annu symp proc"]
}
