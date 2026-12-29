import CoreTransferable
import UniformTypeIdentifiers

/// Results as one web page, to send to someone who doesn't have the app.
///
/// Everything is in the one file and nothing in it runs, so it opens in any
/// browser, in a message preview, and years from now.
struct SharedPage: Transferable, Sendable {
    let question: String
    let papers: [Paper]
    var excludedRetractedCount = 0
    var foundOn = Date.now
    /// Left out, any synthesis already written for these papers is used.
    var summary: SummaryResponse?

    init(question: String, papers: [Paper], summary: SummaryResponse? = nil) {
        self.question = question
        self.papers = papers
        self.summary = summary
    }

    init(_ response: SearchResponse) {
        self.init(question: response.query, papers: response.papers)
        excludedRetractedCount = response.excludedRetractedCount
        if case .saved(let date) = response.origin { foundOn = date }
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .html) { SentTransferredFile(try $0.write()) }
    }

    /// Named after the question, since the name is what the other person sees.
    func write() throws -> URL {
        var page = self
        page.summary = summary ?? Library.shared.summary(for: question, papers: papers)
        let folder = URL.temporaryDirectory.appending(path: "Shared")
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: fileName)
        try Data(page.html.utf8).write(to: file, options: .atomic)
        return file
    }

    var fileName: String {
        let words = question.sentenceCased.components(separatedBy: .alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
        // File names are limited in bytes, and not every alphabet is one each.
        var name = ""
        for letter in words where name.utf8.count + String(letter).utf8.count <= 80 { name.append(letter) }
        return (name.isEmpty ? "Sourced" : name) + ".html"
    }

    // MARK: The page

    /// The results, then any other paper the synthesis rests on.
    private var listed: [Paper] {
        let known = Set(papers.map(\.id))
        return papers + (summary?.citedPapers ?? []).filter { !known.contains($0.id) }
    }

    var html: String {
        let title = Self.escape(question.sentenceCased)
        let count = listed.count
        // A preprint is marked as one, so the total can't call it reviewed.
        let kind = listed.contains(where: \.isPreprint) ? "" : "peer-reviewed "
        let day = foundOn.formatted(date: .long, time: .omitted)
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="light dark">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <title>\(title)</title>
        <style>\(Self.style)</style>
        </head>
        <body>
        <header><div>
        <p class="brand">\(Self.mark)Sourced</p>
        <h1>\(title)</h1>
        <p class="sub">\(count) \(kind)\(count == 1 ? "paper" : "papers"), found \(Self.escape(day))</p>
        </div></header>
        <main>
        \(findings)
        <section>
        <h2>The papers</h2>
        \(listed.enumerated().map(entry).joined(separator: "\n"))
        \(leftOut)
        </section>
        </main>
        <footer>
        <p>Not medical advice. Talk to a doctor before making decisions about your health.</p>
        <p>Made with Sourced, which searches peer-reviewed research.</p>
        </footer>
        </body>
        </html>
        """
    }

    private var findings: String {
        guard let summary, summary.isSufficient, !summary.claims.isEmpty else { return "" }
        let conflict = summary.conflictsNoted
            ? "<p class=\"note\">Findings conflict across these studies. Both sides are given below.</p>" : ""
        let caveats = summary.caveats.isEmpty ? "" : """
        <h3>Caveats</h3>
        <ul>\(summary.caveats.map { "<li>\(Self.escape($0))</li>" }.joined())</ul>
        """
        return """
        <section>
        <h2>What they found</h2>
        \(conflict)
        \(summary.claims.map { claim($0, citing: summary.citedPapers) }.joined(separator: "\n"))
        \(caveats)
        <p class="fine">Written by AI from the papers listed here. Check a paper before relying on it.</p>
        </section>
        """
    }

    private func claim(_ claim: SummaryClaim, citing cited: [Paper]) -> String {
        let sources = claim.citationIndexes.compactMap { index -> String? in
            guard cited.indices.contains(index - 1) else { return nil }
            let paper = cited[index - 1]
            guard let place = listed.firstIndex(where: { $0.id == paper.id }) else { return nil }
            let name = [paper.authorsShort, paper.year.map(String.init)].compactMap { $0 }
                .joined(separator: " ")
            return "<a href=\"#paper-\(place + 1)\">\(Self.escape(name))</a>"
        }
        return """
        <article>
        <p class="tag \(claim.significance.rawValue)">\(claim.significance.label)</p>
        <p class="claim">\(Self.escape(claim.text))</p>
        <p class="sources">\(sources.joined())</p>
        </article>
        """
    }

    private func entry(_ place: Int, _ paper: Paper) -> String {
        // As the app shows them: no closing period, no subtitle on the journal.
        let title = Self.escape(paper.title.hasSuffix(".") ? String(paper.title.dropLast()) : paper.title)
        let journal = paper.journal?.components(separatedBy: " : ").first
        let from = [paper.authorsShort, journal, paper.year.map(String.init)]
            .compactMap { $0 }.filter { !$0.isBlank }.joined(separator: " · ")
        let heading = paper.readingURL.map {
            "<a href=\"\(Self.escape($0.absoluteString))\" rel=\"noopener noreferrer\">\(title)</a>"
        } ?? title
        var facts = [paper.studyType.label]
        if paper.isPreprint { facts.append("Preprint, not yet peer-reviewed") }
        if let count = paper.citationCount { facts.append("\(count) citation\(count == 1 ? "" : "s")") }
        if paper.openAccess { facts.append("Free to read") }
        let says = paper.relevanceBlurb.flatMap { $0.isBlank ? nil : $0 }
        return """
        <article id="paper-\(place + 1)">
        <p class="from">\(Self.escape(from))</p>
        <h3>\(heading)</h3>
        \(says.map { "<p>\(Self.escape($0))</p>" } ?? "")
        <p class="facts">\(Self.escape(facts.joined(separator: " · ")))</p>
        </article>
        """
    }

    private var leftOut: String {
        let count = excludedRetractedCount
        return count > 0 ? "<p class=\"fine\">\(count) retracted paper\(count == 1 ? "" : "s") left out.</p>" : ""
    }

    /// Titles and abstracts come from outside, so none of it may be markup.
    static func escape(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
            .replacing("\"", with: "&quot;").replacing("'", with: "&#39;")
    }

    /// The app's mark, drawn to the proportions of `SourceMark`.
    private static let mark = """
    <svg viewBox="0 0 100 100" aria-hidden="true"><g fill="none" stroke="currentColor" stroke-width="12" \
    stroke-linecap="round"><path d="M25 8H18A11 11 0 0 0 7 19V81A11 11 0 0 0 18 92H25"/>\
    <path d="M75 8H82A11 11 0 0 1 93 19V81A11 11 0 0 1 82 92H75"/></g>\
    <circle cx="50" cy="50" r="17" fill="currentColor"/></svg>
    """

    private static let style = """
    :root{--ink:#1b1c21;--muted:#62656e;--rule:#e3e4e9;--paper:#fff;--tile:#f0f1f5;--link:#2f55c8;\
    --good:#1f7a4c;--mid:#8a6100;--bad:#b3372f}
    @media(prefers-color-scheme:dark){:root{--ink:#f3f3f6;--muted:#a2a5ae;--rule:#34363d;--paper:#1e1f23;\
    --tile:#2c2e34;--link:#99bdff;--good:#66c78c;--mid:#e6b857;--bad:#f28078}}
    *{box-sizing:border-box;margin:0}
    html{scroll-behavior:smooth;-webkit-text-size-adjust:100%}
    body{background:var(--paper);color:var(--ink);font:17px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",\
    Roboto,"Helvetica Neue",Arial,sans-serif;overflow-wrap:anywhere}
    header{color:#fff;background:#8c1a3d;background:radial-gradient(90% 130% at 8% 100%,#c94a18,transparent 65%),\
    radial-gradient(80% 120% at 100% 0,#b03561,transparent 60%),linear-gradient(150deg,#70083d,#941a4a)}
    header div,main,footer{max-width:720px;margin:0 auto;padding:0 22px}
    header div{padding-top:26px;padding-bottom:34px}
    .brand{display:flex;align-items:center;gap:9px;font-weight:600;margin-bottom:56px}
    .brand svg{width:20px;height:20px}
    h1{font-size:clamp(30px,7vw,44px);line-height:1.12;letter-spacing:-.025em;font-weight:650;text-wrap:balance}
    .sub{margin-top:12px;color:rgba(255,255,255,.78)}
    section{padding-top:36px}
    h2{font-size:23px;letter-spacing:-.02em;line-height:1.25;margin-bottom:6px}
    h3{font-size:18px;letter-spacing:-.012em;line-height:1.35}
    article{padding:20px 0;border-top:1px solid var(--rule);scroll-margin-top:12px}
    h2+article,h2+.note+article{border-top:0}
    article:target{background:var(--tile);box-shadow:0 0 0 12px var(--tile);border-color:transparent;border-radius:4px}
    a{color:var(--link);text-decoration:none}
    a:hover{text-decoration:underline}
    a:focus-visible{outline:2px solid var(--link);outline-offset:3px;border-radius:4px}
    .from,.facts,.fine,.note,footer{color:var(--muted);font-size:14px}
    .from{margin-bottom:4px}
    article h3+p{margin-top:6px}
    .facts{margin-top:8px}
    .tag{font-size:13px;font-weight:600;color:var(--muted);margin-bottom:4px}
    .tag.significant{color:var(--good)}.tag.mixed{color:var(--mid)}.tag.not_significant{color:var(--bad)}
    .sources{display:flex;flex-wrap:wrap;gap:8px;margin-top:10px}
    .sources a{font-size:13px;font-weight:500;color:var(--ink);background:var(--tile);border-radius:99px;padding:6px 12px}
    main section>h3{padding-top:20px;border-top:1px solid var(--rule)}
    ul{padding-left:20px;margin:8px 0 20px;color:var(--muted);font-size:15px}
    li{margin-top:6px}
    footer{margin-top:44px;padding-top:20px;padding-bottom:44px}
    footer p+p{margin-top:6px}
    @media print{header{color:#000;background:none}.sub{color:#555}article{break-inside:avoid}}
    """
}
