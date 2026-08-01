import SwiftUI

/// A single paper, set as a title page: serif title, metadata block, then the
/// abstract as running text.
struct PaperDetailView: View {
    let paper: Paper
    @State private var showScoring = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(paper.title)
                    .displayTitle(23)
                    .foregroundStyle(Theme.ink)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 14)

                Text(paper.authorsShort)
                    .font(Theme.meta)
                    .foregroundStyle(Theme.ink)
                Text(paper.journalYear)
                    .font(Theme.meta)
                    .foregroundStyle(Theme.muted)
                    .padding(.bottom, 12)

                HStack(spacing: 14) {
                    StudyTypeBadge(studyType: paper.studyType, isPreprint: paper.isPreprint, colorTier: paper.qualityTier)
                    if let count = paper.citationCount {
                        Text("\(count) CITATION\(count == 1 ? "" : "S")")
                            .font(Theme.label)
                            .tracking(0.8)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .padding(.bottom, 18)

                links

                Rule().padding(.vertical, 20)

                scoringSection

                if let abstract = paper.abstract {
                    Rule().padding(.vertical, 20)
                    SectionLabel("Abstract")
                        .padding(.bottom, 10)
                    Text(abstract)
                        .font(Theme.serifBody(16))
                        .foregroundStyle(Theme.ink)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 16)
        }
        .background(Theme.paper)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var links: some View {
        VStack(alignment: .leading, spacing: 10) {
            if paper.openAccess, let oa = paper.openAccessURL, let url = URL(string: oa) {
                Link("Read full text — open access", destination: url)
                    .font(.system(size: 15, weight: .medium))
            } else if paper.openAccess {
                Text("Open access available")
                    .font(Theme.meta)
                    .foregroundStyle(Theme.muted)
            }
            if let urlString = paper.url, let url = URL(string: urlString) {
                Link("View on publisher site", destination: url)
                    .font(.system(size: 15, weight: .medium))
            }
        }
    }

    private var scoringSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { showScoring.toggle() }
            } label: {
                HStack {
                    SectionLabel("Why this ranks here")
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(showScoring ? 0 : -90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showScoring {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(paper.rankingExplanations, id: \.self) { line in
                        Text("— " + line)
                            .font(Theme.serifBody(14))
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 8) {
                        ForEach(scoreRows, id: \.0) { name, value in
                            ScoreBar(label: name, value: value)
                        }
                    }
                    .padding(.top, 4)

                    HStack {
                        Text("Overall")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text(String(format: "%.3f", paper.score))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                    .foregroundStyle(Theme.ink)
                }
                .padding(.top, 14)
            }
        }
    }

    private var scoreRows: [(String, Double)] {
        let order = ["study_type": "Study design", "citation_impact": "Citation impact",
                     "recency": "Recency", "retrieval_match": "Relevance match"]
        return order.compactMap { key, label in
            paper.scoreComponents[key].map { (label, $0) }
        }
        .sorted { $0.0 < $1.0 }
    }
}

/// A hairline meter — a ruled bar rather than a tinted progress view.
private struct ScoreBar: View {
    let label: String
    let value: Double

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Theme.rule)
                        .frame(height: 3)
                    Rectangle()
                        .fill(Theme.muted)
                        .frame(width: geo.size.width * min(max(value, 0), 1), height: 3)
                }
                .frame(height: geo.size.height, alignment: .center)
            }
            .frame(width: 88, height: 12)
            Text(String(format: "%.2f", value))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Theme.faint)
        }
    }
}
