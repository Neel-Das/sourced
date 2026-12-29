import SwiftUI

/// The results page: the question as a headline, then the papers.
struct ResultsList: View {
    let response: SearchResponse

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Headline(primary: response.query.sentenceCased, secondary: found, breaks: true)
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, 20)
                    .padding(.bottom, 14)

                ForEach(Array(response.papers.enumerated()), id: \.element.id) { index, paper in
                    NavigationLink(value: paper) {
                        PaperRow(paper: paper, index: index + 1)
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("paper.\(index + 1)")
                    .staggeredAppear(index)
                }
            }
            .padding(.bottom, 16)
        }
    }

    private var found: String {
        let count = response.papers.count
        var text = "\(count) peer-reviewed paper\(count == 1 ? "" : "s")."
        let retracted = response.excludedRetractedCount
        if retracted > 0 { text += " \(retracted) retracted, left out." }
        return text
    }
}

/// One paper: a numbered tile tinted by research quality, the title, where it
/// was published, and what kind of study it is.
struct PaperRow: View {
    let paper: Paper
    let index: Int

    private var quality: Color { Theme.quality(paper.qualityTier) }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(index)")
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(quality)
                .frame(width: 32, height: 32)
                .background(quality.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(paper.title)
                    .metaText(17, weight: .medium)
                    .tracking(-0.2)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Text(paper.authorsShort + " · " + paper.journalYear)
                    .metaText()
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)

                HStack(spacing: 10) {
                    StudyTypeBadge(studyType: paper.studyType, isPreprint: paper.isPreprint,
                                   colorTier: paper.qualityTier)
                    if paper.openAccess {
                        Label("Free to read", systemImage: "lock.open")
                            .metaText(12)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .padding(.top, 1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}

extension String {
    /// First letter raised, the rest left alone ("DHT" stays "DHT").
    var sentenceCased: String { prefix(1).uppercased() + dropFirst() }
}
