import SwiftUI

struct PaperDetailView: View {
    let paper: Paper
    @State private var showScoring = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(paper.title)
                    .font(.title3.weight(.bold))

                HStack(spacing: 8) {
                    StudyTypeBadge(studyType: paper.studyType, isPreprint: paper.isPreprint)
                    if let count = paper.citationCount {
                        Label("\(count)", systemImage: "quote.bubble")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(paper.authorsShort)
                    .font(.subheadline)
                Text(paper.journalYear)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if paper.openAccess, let oa = paper.openAccessURL, let url = URL(string: oa) {
                    Link(destination: url) {
                        Label("Read full text (open access)", systemImage: "lock.open")
                    }
                    .buttonStyle(.bordered)
                } else if paper.openAccess {
                    Label("Open access available", systemImage: "lock.open")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                if let urlString = paper.url, let url = URL(string: urlString) {
                    Link(destination: url) {
                        Label("View on source", systemImage: "arrow.up.right.square")
                    }
                }

                DisclosureGroup("Why this ranks here", isExpanded: $showScoring) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(paper.rankingExplanations, id: \.self) { line in
                            Label(line, systemImage: "checkmark.seal")
                                .font(.caption)
                        }
                        Divider()
                        ForEach(scoreRows, id: \.0) { name, value in
                            HStack {
                                Text(name).font(.caption)
                                Spacer()
                                ProgressView(value: value)
                                    .frame(width: 100)
                                Text(String(format: "%.2f", value))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Text("Overall score").font(.caption.weight(.semibold))
                            Spacer()
                            Text(String(format: "%.3f", paper.score))
                                .font(.caption.monospacedDigit().weight(.semibold))
                        }
                    }
                    .padding(.top, 4)
                }
                .font(.headline)

                if let abstract = paper.abstract {
                    Text("Abstract")
                        .font(.headline)
                    Text(abstract)
                        .font(.callout)
                }
            }
            .padding()
        }
        .navigationTitle("Paper")
        .navigationBarTitleDisplayMode(.inline)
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
