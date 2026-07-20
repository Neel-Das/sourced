import SwiftUI

struct ResultsList: View {
    let response: SearchResponse
    @State private var showSummary = false

    var body: some View {
        List {
            if response.excludedRetractedCount > 0 {
                Section {
                    Label("\(response.excludedRetractedCount) retracted paper\(response.excludedRetractedCount == 1 ? "" : "s") excluded from these results.",
                          systemImage: "trash.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                ForEach(response.papers) { paper in
                    NavigationLink(value: paper) {
                        PaperCard(paper: paper)
                    }
                }
            } header: {
                Text("\(response.papers.count) peer-reviewed result\(response.papers.count == 1 ? "" : "s")")
            }
        }
        .listStyle(.plain)
        .navigationDestination(for: Paper.self) { paper in
            PaperDetailView(paper: paper)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                showSummary = true
            } label: {
                Label("Summarize findings", systemImage: "sparkles")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .padding()
            .background(.ultraThinMaterial)
        }
        .sheet(isPresented: $showSummary) {
            NavigationStack {
                SummaryView(query: response.query, papers: response.papers)
            }
        }
    }
}

struct PaperCard: View {
    let paper: Paper

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(paper.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(3)
            HStack(spacing: 8) {
                StudyTypeBadge(studyType: paper.studyType, isPreprint: paper.isPreprint)
                if paper.openAccess {
                    Label("Open access", systemImage: "lock.open")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
            }
            Text(paper.journalYear)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let blurb = paper.relevanceBlurb {
                Text(blurb)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}
