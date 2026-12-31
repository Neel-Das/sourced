import SwiftUI
import SwiftData

/// Search, resting on top of the keyboard: type, or tap one of three questions
/// beneath. Those are what you asked lately, or somewhere to start.
struct SearchPanel: View {
    @Binding var query: String
    /// False while something covers the panel, which then has no business
    /// holding the keyboard up.
    let isActive: Bool
    let onSearch: (String) -> Void

    @Query(sort: \SearchHistoryItem.lastRun, order: .reverse)
    private var history: [SearchHistoryItem]
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 46
    /// Set by submitting too little, cleared by typing more.
    @State private var isTooShort = false
    /// Offered above the field until it is taken, or the question changes.
    @State private var correction: SpellingCorrection?
    @State private var offeredAt = Date.distantPast
    /// Runs from pressing search until the question has been read through.
    @State private var check: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let shape = UnevenRoundedRectangle(
        topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)

    var body: some View {
        VStack(spacing: 8) {
            field.overlay(alignment: .top) { bubble }
            if let problem {
                Text(problem)
                    .metaText(14)
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .transition(.opacity)
                    .accessibilityIdentifier("search.problem")
            }
            suggestions
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .frame(maxWidth: .infinity)
        // Past this the keyboard leaves no room for the question itself.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .background {
            PanelBackdrop()
                .clipShape(Self.shape)
                .overlay(Self.shape.stroke(.white.opacity(0.14), lineWidth: Theme.hairline))
                .shadow(color: .black.opacity(0.12), radius: 24, y: -4)
                .ignoresSafeArea(edges: .bottom)
                // Carries on under the keyboard, whose own corners are round.
                .ignoresSafeArea(.keyboard)
        }
        .animation(Motion.release, value: problem)
        .onAppear { isFocused = isActive }
        .onChange(of: isActive) {
            isFocused = isActive
            stopChecking()
            offer(nil)
        }
        .onChange(of: query) {
            isTooShort = false
            stopChecking()
            offer(nil)
        }
        .onDisappear {
            stopChecking()
            correction = nil
        }
        .preference(key: OffersCorrection.self, value: correction != nil)
        .task {
            // Once the opening has played, and before anyone can finish typing.
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            await SpellingCheck.warmUp()
        }
    }

    private var problem: String? {
        let length = query.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
        if length > SearchViewModel.longest {
            return "Too long by \(length - SearchViewModel.longest). Try a shorter question."
        }
        return isTooShort ? "Ask in a few more letters." : nil
    }

    private func submit() {
        guard TabStore.canAsk(query) else {
            // Return lowers the keyboard on its own; there is more to type.
            isFocused = true
            isTooShort = problem == nil
            return
        }
        if correction != nil {
            // Pressed again: they meant what they typed. Unless it was one
            // hurried double press, too quick to have seen the offer.
            guard Date.now.timeIntervalSince(offeredAt) > 0.6 else {
                isFocused = true
                return
            }
            onSearch(query)
            return
        }
        isFocused = true
        guard check == nil else { return }
        let asked = query
        check = Task {
            let found = await Proofreader.correction(for: asked)
            guard !Task.isCancelled else { return }
            check = nil
            if let found, TabStore.canAsk(found.question) {
                offeredAt = .now
                offer(found)
            } else {
                onSearch(asked)
            }
        }
    }

    private func stopChecking() {
        check?.cancel()
        check = nil
    }

    // MARK: Spelling

    private func offer(_ new: SpellingCorrection?) {
        guard new != correction else { return }
        withAnimation(reduceMotion || new == nil ? Motion.release : .spring(duration: 0.38, bounce: 0.22)) {
            correction = new
        }
    }

    private func accept(_ correction: SpellingCorrection) {
        // Gone already: this is the second half of a double tap.
        guard self.correction != nil else { return }
        offer(nil)
        query = correction.question
        onSearch(correction.question)
    }

    /// Floats just above the panel, so nothing in it has to move. With large
    /// text a small phone has no room to spare, and it sits closer.
    private var bubble: some View {
        ZStack {
            if let correction {
                SpellingBubble(correction: correction) { accept(correction) }
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(reduceMotion ? .opacity
                        : .scale(scale: 0.85, anchor: .bottomLeading).combined(with: .opacity).combined(with: .offset(y: 14)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alignmentGuide(.top) { $0[.bottom] + (typeSize.isAccessibilitySize ? 8 : 22) }
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("", text: $query,
                      prompt: Text("Ask a health question").foregroundStyle(.white.opacity(0.6)))
                .metaText(17)
                .focused($isFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit(submit)
                .accessibilityLabel("Ask a health question")
                .accessibilityIdentifier("search.field")
            if check != nil {
                ProgressView()
                    .frame(width: 44, height: 44)
                    // Usually done before it would show.
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.35)),
                                            removal: .identity))
                    .accessibilityLabel("Checking your question")
            } else if !query.isEmpty {
                Button {
                    query = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.faint)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Clear")
                .accessibilityIdentifier("search.clear")
                .transition(.opacity)
            }
        }
        .tint(.white)
        .padding(.leading, 18)
        .padding(.trailing, 4)
        .frame(minHeight: 50)
        .background(.white.opacity(0.13), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: Theme.hairline))
        .animation(Motion.release, value: query.isEmpty)
        .layoutPriority(1)
    }

    @ViewBuilder
    private var suggestions: some View {
        if typeSize.isAccessibilitySize {
            // Three large rows would cover History and Settings on a small phone.
            // The part of a second one says there is more to scroll to, and what
            // is left above the panel is just enough for a spelling correction.
            ScrollView { list }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: rowHeight * 1.4)
        } else {
            // Always three rows tall, so the field stays put while typing.
            list.frame(height: rowHeight * 3, alignment: .top)
                .padding(.bottom, 6)
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                Button { onSearch(row.question) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: row.isRecent ? "clock" : "magnifyingglass")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 20)
                            .accessibilityHidden(true)
                        Text(row.question)
                            .metaText(16)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("suggestion.\(index + 1)")
            }
        }
    }

    private struct Row: Identifiable {
        let question: String
        var isRecent = false
        var id: String { question }
    }

    /// Past questions first, then starting points, narrowed by what is typed.
    private var rows: [Row] {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = history.map { Row(question: $0.query, isRecent: true) }
            + StarterQuestions.all.map { Row(question: $0) }
        var seen: Set<String> = [typed]
        let matches = all.filter { row in
            let question = row.question.lowercased()
            return (typed.isEmpty || question.contains(typed)) && seen.insert(question).inserted
        }
        return Array(matches.prefix(3))
    }
}
