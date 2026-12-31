import Foundation

/// Study-design classification, mirrored from the backend's `StudyType` enum.
/// Drives the color-coded badge on result cards.
enum StudyType: String, Codable, CaseIterable {
    case metaAnalysis = "meta_analysis"
    case systematicReview = "systematic_review"
    case rct
    case cohort
    case caseControl = "case_control"
    case crossSectional = "cross_sectional"
    case narrativeReview = "narrative_review"
    case caseReport = "case_report"
    case animal
    case inVitro = "in_vitro"
    case unknown

    /// Human-readable label for badges.
    var label: String {
        switch self {
        case .metaAnalysis: return "Meta-analysis"
        case .systematicReview: return "Systematic review"
        // Plain language over initialisms and Latin: the badge has to say
        // what kind of source this is to someone who isn't a researcher.
        case .rct: return "Randomized trial"
        case .cohort: return "Cohort study"
        case .caseControl: return "Case-control"
        case .crossSectional: return "Cross-sectional"
        // "Review" alone was ambiguous against "Systematic review" above.
        case .narrativeReview: return "Narrative review"
        case .caseReport: return "Case report"
        case .animal: return "Animal study"
        case .inVitro: return "Lab study"
        // Not a verdict on the paper — the design just wasn't stated in the
        // metadata we get. "Unclassified" read like a quality judgment.
        case .unknown: return "Design unclear"
        }
    }

    /// Badge tier: green (strongest), yellow (observational), gray (weak/preprint).
    enum Tier { case strong, moderate, weak }
    var tier: Tier {
        switch self {
        case .metaAnalysis, .systematicReview, .rct: return .strong
        case .cohort, .caseControl, .crossSectional: return .moderate
        default: return .weak
        }
    }
}

struct Paper: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    var authors: [String] = []
    var journal: String?
    var year: Int?
    var doi: String?
    var pmid: String?
    var url: String?
    var abstract: String?
    var studyType: StudyType = .unknown
    var isPreprint: Bool = false
    var citationCount: Int?
    var openAccess: Bool = false
    var openAccessURL: String?
    /// Only carried so the server gets it back and can still read the full text.
    var openAccessPDFURL: String?
    /// Set only on papers shipped with the app, whose licence asks for credit.
    var license: String?
    var tldr: String?
    var score: Double = 0
    var scoreComponents: [String: Double] = [:]
    var rankingExplanations: [String] = []
    var relevanceBlurb: String?

    enum CodingKeys: String, CodingKey {
        case id, title, authors, journal, year, doi, pmid, url, abstract, license
        case studyType = "study_type"
        case isPreprint = "is_preprint"
        case citationCount = "citation_count"
        case openAccess = "open_access"
        case openAccessURL = "open_access_url"
        case openAccessPDFURL = "open_access_pdf_url"
        case tldr, score
        case scoreComponents = "score_components"
        case rankingExplanations = "ranking_explanations"
        case relevanceBlurb = "relevance_blurb"
    }

    var authorsShort: String {
        guard let first = authors.first else { return "Unknown authors" }
        return authors.count > 1 ? "\(first) et al." : first
    }

    var journalYear: String {
        [journal, year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
    }

    /// Overall research quality per our ranking (the blended score), bucketed
    /// for the colour spine. Distinct from study-design tier: a heavily-cited,
    /// on-topic paper whose design the classifier couldn't label still ranks —
    /// and reads — as high quality, instead of defaulting to grey.
    var qualityTier: StudyType.Tier {
        switch score {
        case 0.65...: return .strong
        case 0.52..<0.65: return .moderate
        default: return .weak
        }
    }
}

struct Suggestion: Codable, Hashable, Identifiable {
    let label: String
    let url: String
    var id: String { url }
}

struct SearchResponse: Codable {
    let status: String            // "ok" | "no_results"
    let query: String
    var reformulatedQueries: [String] = []
    var papers: [Paper] = []
    var excludedRetractedCount: Int = 0
    var message: String?
    var suggestions: [Suggestion] = []
    var broadenedQuery: String?
    /// Where this copy came from. Set on the phone, never sent or stored.
    var origin: Origin = .live

    enum Origin: Equatable {
        /// Just fetched.
        case live
        /// The answer to this question as it stood on a date.
        case saved(Date)
        /// Put together from papers on the phone; nobody asked exactly this.
        case matched
    }

    enum CodingKeys: String, CodingKey {
        case status, query, papers, message, suggestions
        case reformulatedQueries = "reformulated_queries"
        case excludedRetractedCount = "excluded_retracted_count"
        case broadenedQuery = "broadened_query"
    }

    var isNoResults: Bool { status == "no_results" }
}

/// Statistical standing of a claim's underlying finding. Drives a loud marker
/// on the claim so a hedged "may improve X" over a null result can't read as an
/// established effect.
enum Significance: String, Codable {
    case significant, notSignificant = "not_significant"
    case mixed, notReported = "not_reported"

    /// Every state is badged, including the good one.
    ///
    /// Leaving a significant result unmarked made the badge's *absence* carry
    /// the meaning, and absence is unreadable: a verified effect looked
    /// exactly like a claim whose tag happened not to render. Telling those
    /// two apart is the whole job, so each state says what it is.
    var label: String {
        switch self {
        case .significant: return "Statistically significant"
        case .notSignificant: return "Not statistically significant"
        case .mixed: return "Mixed significance"
        case .notReported: return "Significance not reported"
        }
    }

    /// Carries the same distinction as the colour, so the badge still reads
    /// in grayscale and for colour-blind readers.
    var symbolName: String {
        switch self {
        case .significant: return "checkmark.circle.fill"
        case .notSignificant: return "slash.circle.fill"
        case .mixed: return "circle.lefthalf.filled"
        case .notReported: return "questionmark.circle"
        }
    }

    /// Spoken form — plain English, since the label is compressed shorthand.
    var accessibilityDescription: String {
        switch self {
        case .significant:
            return "Statistically significant: the study's result met its own significance threshold."
        case .notSignificant:
            return "Not statistically significant: the study did not find a reliable effect."
        case .mixed:
            return "Mixed significance: significant for some outcomes but not others."
        case .notReported:
            return "Significance not reported: the abstract gives no test result to judge by."
        }
    }
}

struct SummaryClaim: Codable, Hashable, Identifiable {
    let text: String
    var citationIndexes: [Int] = []
    var significance: Significance = .notReported
    var id: String { text }

    enum CodingKeys: String, CodingKey {
        case text, significance
        case citationIndexes = "citation_indexes"
    }

    init(text: String, citationIndexes: [Int] = [], significance: Significance = .notReported) {
        self.text = text
        self.citationIndexes = citationIndexes
        self.significance = significance
    }

    // Unknown/missing significance decodes to notReported rather than failing
    // the whole response.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        citationIndexes = try c.decodeIfPresent([Int].self, forKey: .citationIndexes) ?? []
        significance = (try? c.decodeIfPresent(Significance.self, forKey: .significance))
            .flatMap { $0 } ?? .notReported
    }
}

struct SummaryResponse: Codable {
    let status: String            // "ok" | "insufficient_evidence"
    let query: String
    var claims: [SummaryClaim] = []
    var conflictsNoted: Bool = false
    var caveats: [String] = []
    var citedPapers: [Paper] = []
    var message: String?
    /// Which AI wrote it: "chatGPT", "key:Groq", or "claude" on older ones.
    /// Others were written by an AI of Sourced's own, which is gone, or don't say.
    var writer: String?

    /// The line under a finished synthesis.
    var credit: String? {
        switch writer {
        case "chatGPT": return "Written with your ChatGPT plan."
        case "claude": return "Written with your Claude API key."
        case let writer? where writer.hasPrefix("key:"): return "Written with your \(writer.dropFirst(4)) API key."
        default: return nil
        }
    }

    init(status: String, query: String, claims: [SummaryClaim] = [], conflictsNoted: Bool = false,
         caveats: [String] = [], citedPapers: [Paper] = [], message: String? = nil) {
        self.status = status
        self.query = query
        self.claims = claims
        self.conflictsNoted = conflictsNoted
        self.caveats = caveats
        self.citedPapers = citedPapers
        self.message = message
    }

    enum CodingKeys: String, CodingKey {
        case status, query, claims, caveats, message
        case writer = "written_by"
        case conflictsNoted = "conflicts_noted"
        case citedPapers = "cited_papers"
    }

    var isSufficient: Bool { status == "ok" }
}

/// Plain-language restatement of one paper, read off its abstract alone.
///
/// Both fields can legitimately come back empty — a record with no abstract,
/// or one whose abstract never describes its method, has nothing to restate.
/// The UI says so rather than filling the gap, which is the whole point: a
/// confident method section the paper never stated would be a fabrication.
struct PaperExplanation: Codable {
    let paperID: String
    var verdict: String = ""
    var design: String = ""
    /// What the paper set out to do. Stands in for the verdict when the paper
    /// reports no result of its own — a review, an editorial, a protocol.
    var purpose: String = ""
    /// True when an open-access full text was read rather than the abstract.
    var readFullText: Bool = false
    /// Written by the device's own AI. Missing on older ones.
    var isOnDevice: Bool?

    enum CodingKeys: String, CodingKey {
        case paperID = "paper_id"
        case readFullText = "read_full_text"
        case isOnDevice = "is_on_device"
        case verdict, design, purpose
    }

    var hasVerdict: Bool { !verdict.isBlank }
    var hasDesign: Bool { !design.isBlank }
    var hasPurpose: Bool { !purpose.isBlank }

    /// Where the restatement came from, for the provenance line.
    var sourceNote: String {
        if isOnDevice == true { return "Written on this device from the abstract. AI can make mistakes." }
        return readFullText ? "From the paper's full text." : "From the abstract."
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
