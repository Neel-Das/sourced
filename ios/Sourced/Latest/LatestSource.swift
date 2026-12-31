import Foundation
import PaperSources
import SearchPipeline

/// A paper on the latest page, with the moment PubMed added it.
struct LatestItem: Codable, Identifiable, Equatable, Sendable {
    let paper: Paper
    let added: Date

    var id: String { paper.id }

    /// "Today" or "3 days ago", then the date once counting days stops helping.
    func day(now: Date = .now, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: added),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        // PubMed's clock can be a day ahead of the reader's.
        case ...0: return "Today"
        case 1: return "Yesterday"
        case 2...6: return "\(days) days ago"
        default:
            var style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day()
            if !calendar.isDate(added, equalTo: now, toGranularity: .year) { style = style.year() }
            return added.formatted(style)
        }
    }
}

/// Where the latest papers come from.
protocol LatestSource: Sendable {
    /// Ids, newest first.
    func find(_ query: LatestQuery) async throws -> [String]
    func papers(_ ids: [String]) async throws -> [LatestItem]
}

extension LatestPapers: LatestSource {
    func papers(_ ids: [String]) async throws -> [LatestItem] {
        let found: [LatestPaper] = try await papers(ids)
        return try found.map { new in
            var record = new.record
            // Shown under "Why this ranks here" on the paper's own page.
            record.rankingExplanations = ["New papers aren't ranked. They are listed by the day PubMed added them."]
            let paper = try JSONDecoder().decode(Paper.self, from: JSONEncoder().encode(record))
            return LatestItem(paper: paper, added: new.added)
        }
    }
}

enum Latest {
    static let source: any LatestSource = {
        #if DEBUG
        // UI tests need the same papers every time and mustn't reach PubMed.
        // A release build has no such code.
        if let stub = LatestStub.asked { return stub }
        #endif
        return LatestPapers()
    }()

    /// Longer than any sensible search; the rest is dropped.
    static let longest = 100

    /// What someone typed, as the things to look for. Empty when it only says
    /// "new papers", which is what the page shows anyway.
    static func concepts(in typed: String) -> [[String]] {
        let words = typed.prefix(longest).lowercased().split(whereSeparator: \.isWhitespace)
        let topic = words.filter { !pageWords.contains($0.trimmingCharacters(in: .punctuationCharacters)) }
            .joined(separator: " ")
        guard topic.contains(where: { $0.isLetter || $0.isNumber }) else { return [] }
        let concepts = lexiconTerms(for: topic).concepts
        // The lexicon only reads Latin letters. PubMed can still try the rest.
        if concepts.isEmpty { return topic.allSatisfy(\.isASCII) ? [] : [[topic]] }
        return concepts.prefix(6).map { $0.count == 1 ? singularAndPlural($0[0]) : $0 }
    }

    private static let pageWords: Set<String> = [
        "latest", "newest", "new", "recent", "recently", "paper", "papers", "study", "studies", "research",
        "article", "articles", "news", "published", "today", "week", "month",
    ]

    /// PubMed looks for exactly what it is given.
    private static func singularAndPlural(_ word: String) -> [String] {
        guard word.count > 3, word.allSatisfy(\.isLetter) else { return [word] }
        if ["ss", "us", "is"].contains(where: word.hasSuffix) { return [word] }
        return [word, word.hasSuffix("s") ? String(word.dropLast()) : word + "s"]
    }
}
