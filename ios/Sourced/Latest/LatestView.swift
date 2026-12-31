import PaperSources
import SwiftUI

/// The newest papers in PubMed, by topic and by what is typed.
struct LatestView: View {
    @State private var model = LatestModel()
    @State private var typed = ""
    @State private var opened: Paper?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            // Apart from the list, which starts over with each topic: attached
            // to it, the topics would scroll back to the first one too.
            VStack(spacing: 0) {
                topics
                list
            }
                .background(Theme.paper.ignoresSafeArea())
                .searchable(text: $typed, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: "Search new papers")
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: typed) { model.type(typed) }
                .onSubmit(of: .search) { model.type(typed, isDone: true) }
                .navigationTitle("Latest papers")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        CloseButton { dismiss() }.accessibilityIdentifier("latest.close")
                    }
                }
                .navigationDestination(item: $opened) { paper in
                    PaperDetailView(paper: paper).modifier(ReadingBar(paper: paper))
                }
        }
        .presentationCornerRadius(30)
        .onAppear { model.open() }
        .onDisappear { model.close() }
    }

    // MARK: Topics

    private var topics: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(LatestTopic.allCases, id: \.self) { topic in
                        chip(topic).id(topic)
                    }
                }
                .padding(.horizontal, Theme.margin)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
            .onChange(of: model.topic) { withAnimation(Motion.release) { scroll.scrollTo(model.topic) } }
        }
        .overlay(alignment: .bottom) { Rule() }
    }

    private func chip(_ topic: LatestTopic) -> some View {
        let isChosen = topic == model.topic
        return Button { model.choose(topic) } label: {
            Text(topic.name)
                .metaText(15, weight: .medium)
                .foregroundStyle(isChosen ? Theme.paper : Theme.ink)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(isChosen ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.tile), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(ChromePressStyle())
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("latest.topic.\(topic.rawValue)")
    }

    // MARK: List

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let items = model.items, !items.isEmpty {
                    Text("Newest first, not ranked by quality.")
                        .metaText(14)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Theme.margin)
                        .padding(.top, 14)
                        .accessibilityIdentifier("latest.note")
                    if let provenance { note(provenance) }
                    papers(items)
                } else if model.trouble != nil {
                    failed
                } else if model.items != nil, !model.isLoading {
                    empty
                } else {
                    CapsuleMark(mode: .working, size: 64)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 120)
                        .modifier(DelayedAppear())
                        .accessibilityElement()
                        .accessibilityLabel("Loading new papers")
                        .accessibilityIdentifier("latest.loading")
                }
            }
            .padding(.bottom, 24)
            // A readable line length on iPad.
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        // A new list starts from its top.
        .id(LatestQuery(topic: model.topic, concepts: model.concepts))
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await model.refresh() }
    }

    private func papers(_ items: [LatestItem]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Button { opened = item.paper } label: { LatestRow(item: item) }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("latest.paper.\(index + 1)")
                    .overlay(alignment: .top) {
                        if index > 0 { Rule().padding(.horizontal, Theme.margin) }
                    }
                    // Before the end, so the next ones are usually there in time.
                    .onAppear { if index >= items.count - 5, !model.moreFailed { model.loadMore() } }
            }
            end(items)
        }
    }

    @ViewBuilder
    private func end(_ items: [LatestItem]) -> some View {
        if model.moreFailed {
            message("Couldn't load more.", button: "Try again", id: "latest.more") { model.loadMore() }
        } else if model.hasMore {
            PlaceholderLines(widths: [0.4, 1, 0.7])
                .shimmering()
                .padding(.horizontal, Theme.margin)
                .padding(.vertical, 24)
                // A list too short to scroll still needs its next page.
                .id(items.count)
                .onAppear { model.loadMore() }
        } else if model.savedOn == nil, model.isCutShort {
            Text("That's the newest \(LatestPapers.most). To see others, pick a topic or search.")
                .metaText(14)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Theme.margin)
        }
    }

    // MARK: Notes and states

    /// Says plainly when these aren't fresh.
    private var provenance: String? {
        guard let trouble = model.trouble else {
            return model.isLoading ? "Checking for newer papers." : nil
        }
        let reason = trouble == .offline ? "You're offline." : "PubMed isn't answering."
        guard let date = model.savedOn else { return "\(reason) These were loaded earlier." }
        return "\(reason) Showing what was saved " + date.formatted(.dateTime.month(.abbreviated).day().year()) + "."
    }

    @ViewBuilder
    private func note(_ text: String) -> some View {
        if model.trouble == nil {
            Text(text)
                .metaText(14)
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, Theme.margin)
                .padding(.top, 4)
        } else {
            message(text, button: "Try again", id: "latest.retry") { model.retry() }
        }
    }

    private func message(_ text: String, button: String, id: String, action: @escaping () -> Void) -> some View {
        // Side by side, large text leaves neither enough room.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Text(text)
                .metaText(14)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: action) {
                Text(button)
                    .metaText(14, weight: .medium)
                    .foregroundStyle(Theme.link)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier(id)
        }
        .padding(.horizontal, Theme.margin)
    }

    private var failed: some View {
        VStack(alignment: .leading, spacing: 22) {
            Headline(primary: model.trouble == .offline ? "You're offline." : "That didn't work.",
                     secondary: model.trouble == .offline ? "New papers need a connection."
                                                          : "PubMed isn't answering right now.")
            Button("Try again") { model.retry() }
                .buttonStyle(PillButtonStyle())
                .accessibilityIdentifier("latest.retry")
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 28)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 22) {
            Headline(primary: "No papers found.",
                     secondary: model.topic == .all ? "Try fewer or simpler words."
                                                    : "Try simpler words, or look in every topic.")
                .accessibilityIdentifier("latest.empty")
            if model.topic != .all {
                Button("Look in all topics") { model.choose(.all) }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityIdentifier("latest.widen")
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.top, 28)
    }
}

/// One new paper, set like a search result: where it is from, when it arrived,
/// the title as a link, then what kind of study it is.
private struct LatestRow: View {
    let item: LatestItem
    private var paper: Paper { item.paper }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(journal)
                .metaText(14)
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
            Text(item.day())
                .metaText(13)
                .foregroundStyle(Theme.muted)
                .padding(.top, 1)
            Text(paper.title.hasSuffix(".") ? String(paper.title.dropLast()) : paper.title)
                .metaText(20)
                .foregroundStyle(.tint)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            Text(kind)
                .metaText(13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 18)
        .contentShape(Rectangle())
    }

    /// Without its subtitle, which PubMed files after a colon.
    private var journal: String {
        guard let journal = paper.journal, !journal.isBlank else { return "Journal not listed" }
        return journal.components(separatedBy: " : ")[0]
    }

    private var kind: String {
        [paper.isPreprint ? "Preprint, not peer reviewed" : nil,
         paper.isPreprint && paper.studyType == .unknown ? nil : paper.studyType.label,
         paper.openAccess ? "Free to read" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

extension LatestTopic {
    var name: String {
        switch self {
        case .all: return "All"
        case .lifting: return "Lifting"
        case .nutrition: return "Nutrition"
        case .supplements: return "Supplements"
        case .sleep: return "Sleep"
        case .heart: return "Heart"
        case .weightLoss: return "Weight loss"
        case .mentalHealth: return "Mental health"
        }
    }
}
