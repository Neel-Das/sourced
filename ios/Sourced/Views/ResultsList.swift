import SwiftUI

/// The results page, set like a journal table of contents: a rule-separated
/// list of entries rather than a stack of floating cards.
struct ResultsList: View {
    let response: SearchResponse
    @State private var showSummary = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header

                ForEach(Array(response.papers.enumerated()), id: \.element.id) { index, paper in
                    VStack(spacing: 0) {
                        NavigationLink(value: paper) {
                            PaperRow(paper: paper, index: index + 1)
                        }
                        .buttonStyle(RowPressStyle())
                        Rule()
                    }
                    .staggeredAppear(index)
                }
            }
            .padding(.bottom, 8)
        }
        .background(Theme.paper)
        .navigationDestination(for: Paper.self) { paper in
            PaperDetailView(paper: paper)
        }
        .safeAreaInset(edge: .bottom) {
            Button("Synthesize the evidence") { showSummary = true }
                .buttonStyle(QuietButtonStyle())
                .padding(.horizontal, Theme.margin)
                .padding(.top, 14)
                .padding(.bottom, 8)
                // Solid backing so the button never collides with content
                // scrolling under it, topped by a short fade that softens the
                // edge instead of a hard 1px rule.
                .background {
                    Theme.paper.ignoresSafeArea(edges: .bottom)
                }
                .overlay(alignment: .top) {
                    LinearGradient(colors: [Theme.paper.opacity(0), Theme.paper],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 20)
                        .offset(y: -20)
                        .allowsHitTesting(false)
                }
        }
        .sheet(isPresented: $showSummary) {
            NavigationStack {
                SummaryView(query: response.query, papers: response.papers)
            }
        }
        #if DEBUG
        // Debug launch:  -SOURCED_LAUNCH_SUMMARY 1  opens the synthesis sheet
        // straight away, so the summary screen can be verified headlessly.
        .task {
            if UserDefaults.standard.bool(forKey: "SOURCED_LAUNCH_SUMMARY") {
                showSummary = true
            }
        }
        #endif
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("\(response.papers.count) peer-reviewed result\(response.papers.count == 1 ? "" : "s")")

            if response.excludedRetractedCount > 0 {
                Text("\(response.excludedRetractedCount) retracted paper\(response.excludedRetractedCount == 1 ? "" : "s") excluded.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.faint)
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }
}

/// One entry: a colour-coded quality spine and a hanging index beside a serif
/// title and its metadata. The spine's colour is the research-quality tier, so
/// the list reads as a quality gradient top to bottom.
struct PaperRow: View {
    let paper: Paper
    let index: Int

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            // Quality spine — coloured by overall ranking score, stretched to
            // the row height via maxHeight.
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Theme.quality(paper.qualityTier))
                .frame(width: 3)
                .frame(maxHeight: .infinity)

            Text("\(index)")
                .font(.system(size: 12, design: .serif))
                .foregroundStyle(Theme.faint)
                .frame(width: 14, alignment: .trailing)
                .padding(.top, 3)

            VStack(alignment: .leading, spacing: Theme.rowSpacing) {
                Text(paper.title)
                    .displayTitle(17, weight: .medium)
                    .foregroundStyle(Theme.ink)
                    .lineSpacing(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Text(paper.authorsShort + " · " + paper.journalYear)
                    .font(Theme.meta)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(2)

                HStack(spacing: 10) {
                    StudyTypeBadge(studyType: paper.studyType, isPreprint: paper.isPreprint, colorTier: paper.qualityTier)
                    if paper.openAccess {
                        Text("OPEN ACCESS")
                            .font(Theme.label)
                            .tracking(0.8)
                            .foregroundStyle(Theme.muted)
                    }
                }

                if let blurb = paper.relevanceBlurb {
                    Text(blurb)
                        .font(Theme.serifBody(14))
                        .foregroundStyle(Theme.muted)
                        .lineSpacing(2)
                        .lineLimit(3)
                        .padding(.top, 1)
                }
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 16)
        .contentShape(Rectangle())
    }
}
