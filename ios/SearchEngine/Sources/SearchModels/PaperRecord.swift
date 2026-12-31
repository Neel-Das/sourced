import Foundation

public enum StudyKind: String, Codable, CaseIterable, Sendable {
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
}

/// A paper as the databases describe it. Encodes to the same JSON the server
/// sends, so the app's own `Paper` can be decoded from either.
public struct PaperRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var authors: [String]
    public var journal: String?
    public var year: Int?
    public var doi: String?
    public var pmid: String?
    public var url: String?
    public var abstract: String?
    public var studyType: StudyKind
    public var isPreprint: Bool
    public var citationCount: Int?
    public var openAccess: Bool
    public var openAccessURL: String?
    public var openAccessPDFURL: String?
    public var tldr: String?
    public var score: Double
    /// Also carries the server's working flags: "pubmed_retracted" and
    /// "oa_retracted" (1 when set), "_rank" and "_pool".
    public var scoreComponents: [String: Double]
    public var rankingExplanations: [String]
    public var relevanceBlurb: String?
    /// What PubMed files the paper under, and which of those it is mainly
    /// about. Only for ranking, so they aren't encoded.
    public var subjects: [String] = []
    public var mainSubjects: [String] = []

    /// Title, abstract and tldr are cleaned of markup here, as on the server.
    public init(id: String, title: String, authors: [String] = [], journal: String? = nil,
                year: Int? = nil, doi: String? = nil, pmid: String? = nil, url: String? = nil,
                abstract: String? = nil, studyType: StudyKind = .unknown, isPreprint: Bool = false,
                citationCount: Int? = nil, openAccess: Bool = false, openAccessURL: String? = nil,
                openAccessPDFURL: String? = nil, tldr: String? = nil, score: Double = 0,
                scoreComponents: [String: Double] = [:], rankingExplanations: [String] = [],
                relevanceBlurb: String? = nil) {
        self.id = id
        self.title = cleanedText(title)
        self.authors = authors
        self.journal = journal
        self.year = year
        self.doi = doi
        self.pmid = pmid
        self.url = url
        self.abstract = abstract.map(cleanedText)
        self.studyType = studyType
        self.isPreprint = isPreprint
        self.citationCount = citationCount
        self.openAccess = openAccess
        self.openAccessURL = openAccessURL
        self.openAccessPDFURL = openAccessPDFURL
        self.tldr = tldr.map(cleanedText)
        self.score = score
        self.scoreComponents = scoreComponents
        self.rankingExplanations = rankingExplanations
        self.relevanceBlurb = relevanceBlurb
    }

    enum CodingKeys: String, CodingKey {
        case id, title, authors, journal, year, doi, pmid, url, abstract, tldr, score
        case studyType = "study_type"
        case isPreprint = "is_preprint"
        case citationCount = "citation_count"
        case openAccess = "open_access"
        case openAccessURL = "open_access_url"
        case openAccessPDFURL = "open_access_pdf_url"
        case scoreComponents = "score_components"
        case rankingExplanations = "ranking_explanations"
        case relevanceBlurb = "relevance_blurb"
    }
}
