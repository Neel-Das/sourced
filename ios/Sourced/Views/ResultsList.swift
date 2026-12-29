import SwiftUI

/// The results page, from the moment a question is asked. The question is its
/// headline throughout; papers arrive into the places held for them.
struct ResultsList: View {
    let query: String
    /// Nil while the search is running.
    let response: SearchResponse?
    let onRefresh: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Headline(primary: query.sentenceCased, secondary: status,
                         isWorking: response == nil)
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, 20)
                    .padding(.bottom, 14)

                if let provenance { offlineNote(provenance) }

                ZStack(alignment: .top) {
                    if let response {
                        papers(response).transition(.opacity)
                    } else {
                        placeholders.transition(.opacity)
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .scrollDisabled(response == nil)
    }

    private var status: String {
        guard let count = response?.papers.count else { return "Searching the research" }
        let noun = count == 1 ? "paper" : "papers"
        return response?.origin == .live ? "\(count) peer-reviewed \(noun)"
                                         : "\(count) saved \(noun)"
    }

    /// Says plainly when these aren't fresh results. Nil when they are.
    private var provenance: String? {
        switch response?.origin {
        case .saved(let date):
            return "Couldn't connect. Showing what was saved "
                + date.formatted(.dateTime.month(.abbreviated).day().year()) + "."
        case .matched:
            return "Couldn't connect. These are papers on your phone about the same topic."
        case .live, nil:
            return nil
        }
    }

    private func offlineNote(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(text)
                .metaText(14)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Try again", action: onRefresh)
                .metaText(14, weight: .medium)
                .foregroundStyle(Theme.link)
                .accessibilityIdentifier("results.refresh")
        }
        .padding(.horizontal, Theme.margin)
        .padding(.bottom, 10)
    }

    private func papers(_ response: SearchResponse) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(response.papers.enumerated()), id: \.element.id) { index, paper in
                NavigationLink(value: paper) {
                    PaperRow(paper: paper)
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("paper.\(index + 1)")
                .overlay(alignment: .top) {
                    if index > 0 { Rule().padding(.horizontal, Theme.margin) }
                }
                .staggeredAppear(index)
            }
            if response.excludedRetractedCount > 0 {
                let count = response.excludedRetractedCount
                Text("\(count) retracted paper\(count == 1 ? "" : "s") left out")
                    .metaText()
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, 12)
            }
        }
    }

    /// Laid out like `PaperRow`, so real rows land where these were.
    private var placeholders: some View {
        VStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { index in
                VStack(alignment: .leading, spacing: 16) {
                    PlaceholderLines(widths: [0.42], height: 10)
                    PlaceholderLines(widths: index.isMultiple(of: 2) ? [0.95, 0.6] : [0.88, 0.72],
                                     height: 16)
                    PlaceholderLines(widths: [1, 0.8], height: 10)
                }
                .padding(.horizontal, Theme.margin)
                .padding(.vertical, 20)
                .opacity(1 - Double(index) * 0.22)
            }
        }
        .shimmering()
        .modifier(DelayedAppear())
    }
}

/// One paper, set the way a search engine sets a result: where it is from,
/// the title as a link, a line of what it says, then what kind of study it is.
struct PaperRow: View {
    let paper: Paper

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(source)
                .metaText(14)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            Text(paper.authorsShort)
                .metaText(12)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .padding(.top, 1)

            Text(title)
                .metaText(20)
                .foregroundStyle(Theme.link)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            if let snippet {
                snippet
                    .metaText(15)
                    .lineLimit(3)
                    .padding(.top, 6)
            }

            Text(kind)
                .metaText(13)
                .foregroundStyle(Theme.muted)
                .padding(.top, 8)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 18)
        .contentShape(Rectangle())
    }

    /// The journal without its subtitle: PubMed files some as
    /// "Journal of renal nutrition : the official journal of …".
    private var source: String {
        guard let journal = paper.journal, !journal.isBlank else {
            return paper.isPreprint ? "Preprint" : "Journal not listed"
        }
        return journal.components(separatedBy: " : ")[0]
    }

    /// PubMed ends titles with a period; a link reads better without it.
    private var title: String {
        paper.title.hasSuffix(".") ? String(paper.title.dropLast()) : paper.title
    }

    /// The year, then the paper's own summary line.
    private var snippet: Text? {
        let year = paper.year.map { Text(String($0)).foregroundStyle(Theme.muted) }
        guard let blurb = paper.relevanceBlurb, !blurb.isBlank else { return year }
        let summary = Text(blurb).foregroundStyle(Theme.ink.opacity(0.82))
        guard let year else { return summary }
        return year + Text(" — ").foregroundStyle(Theme.muted) + summary
    }

    private var kind: String {
        let design = paper.isPreprint ? "Preprint" : paper.studyType.label
        return paper.openAccess ? design + " · Free to read" : design
    }
}

extension String {
    /// First letter raised, the rest left alone ("DHT" stays "DHT").
    var sentenceCased: String { prefix(1).uppercased() + dropFirst() }
}
