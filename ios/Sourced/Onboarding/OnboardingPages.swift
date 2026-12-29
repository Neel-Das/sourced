import SwiftUI

/// What each step puts on the sky. None of these know how they come and go;
/// `staged` places them.

/// A step's scrolling column. Scrolls only when it has to, and fades out at
/// the edges instead of ending at a line.
struct OnboardingPage<Content: View>: View {
    /// Sits the content at the bottom, near the thumb, when there is room.
    var isAnchoredLow = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { content() }
                    .padding(.top, 20)
                    .padding(.bottom, 28)
                    .frame(maxWidth: 560, alignment: .leading)
                    .frame(maxWidth: .infinity,
                           minHeight: geo.size.height, alignment: isAnchoredLow ? .bottom : .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 16)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 28)
            }
        }
    }
}

struct WelcomePage: View {
    let isAwake: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        OnboardingPage(isAnchoredLow: true) {
            VStack(alignment: .leading, spacing: 0) {
                SourceMark(openness: isAwake || reduceMotion ? 1 : 0, size: 84)
                    .opacity(isAwake ? 1 : 0)
                    .animation(.smooth(duration: 0.9).delay(0.25), value: isAwake)
                    .padding(.bottom, 36)
                    .staged(.welcome, isDecorative: true)

                VStack(alignment: .leading, spacing: 2) {
                    arriving(Text("Ask a health question.").foregroundStyle(Theme.ink), after: 0.75)
                    arriving(Text("Get the research.").foregroundStyle(Theme.muted), after: 0.95)
                }
                .metaText(36, weight: .semibold)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Ask a health question. Get the research.")
                .accessibilityAddTraits(.isHeader)
                .stepTitle(.welcome)
                .staged(.welcome, depth: 1)

                arriving(Text("No account. Your history stays on this device.")
                    .foregroundStyle(.white.opacity(0.7)), after: 1.2)
                    .bodyText(15)
                    .padding(.top, 16)
                    .staged(.welcome, depth: 2)
            }
            .padding(.horizontal, Theme.margin)
        }
    }

    private func arriving(_ content: some View, after delay: Double) -> some View {
        content
            .opacity(isAwake ? 1 : 0)
            .offset(y: isAwake || reduceMotion ? 0 : 14)
            .animation(.smooth(duration: 0.6).delay(delay), value: isAwake)
    }
}

/// Asking and what comes back, on one page: the question stays put while the
/// suggestions beneath it give way to papers.
struct SearchPage: View {
    /// The questions not in the field.
    let others: [OnboardingSample]
    let chosen: OnboardingSample?
    /// How much of the question has been typed so far.
    let typed: Int
    let hasResults: Bool
    let onChoose: (OnboardingSample) -> Void
    let onSearch: () -> Void
    let onOpen: (Paper) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        OnboardingPage {
            ZStack(alignment: .topLeading) {
                Headline(primary: "Start with a question.",
                         secondary: "Search this one, or pick another.")
                    .stepTitle(.ask)
                    .staged(.ask)
                Headline(primary: "\(chosen?.papers.count ?? 0) peer-reviewed papers.",
                         secondary: "Stronger studies rank higher.")
                    .stepTitle(.papers)
                    .staged(.papers)
            }
            .padding(.horizontal, Theme.margin)

            Button(action: onSearch) {
                QuestionField(text: String((chosen?.question ?? "").prefix(typed)), showsCaret: false)
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("Search: \(chosen?.question ?? "")")
            .accessibilityIdentifier("onboarding.field")
            .padding(.horizontal, 14)
            .padding(.top, 22)
            .staged(.ask ... .papers, depth: 1)

            ZStack(alignment: .top) {
                suggestions.staged(.ask, depth: 2)
                papers.staged(.papers, depth: 1)
            }
            .padding(.top, 8)
        }
    }

    private var suggestions: some View {
        VStack(spacing: 0) {
            ForEach(others) { sample in
                Button { onChoose(sample) } label: { QuestionRow(question: sample.question) }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("onboarding.question")
            }
        }
        .padding(.horizontal, 14)
    }

    private var papers: some View {
        VStack(spacing: 0) {
            ForEach(Array((chosen?.papers ?? []).enumerated()), id: \.element.id) { index, paper in
                Button { onOpen(paper) } label: { PaperRow(paper: paper) }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("onboarding.paper.\(index + 1)")
                    .overlay(alignment: .top) {
                        if index > 0 { Rule().padding(.horizontal, Theme.margin) }
                    }
                    .opacity(hasResults ? 1 : 0)
                    .offset(y: hasResults || reduceMotion ? 0 : 28)
                    .animation(Motion.entrance.delay(Double(index) * 0.07), value: hasResults)
            }
        }
    }
}

struct SynthesisPage: View {
    let sample: OnboardingSample?
    let isWritten: Bool
    let onOpen: (Paper) -> Void

    var body: some View {
        OnboardingPage {
            Headline(primary: "Every claim names its study.",
                     secondary: "The tag says if the result was statistically significant.")
                .padding(.horizontal, Theme.margin)
                .stepTitle(.synthesis)
                .staged(.synthesis)

            VStack(alignment: .leading, spacing: 30) {
                ForEach(Array((sample?.claims ?? []).enumerated()), id: \.element.id) { index, claim in
                    ClaimRow(claim: claim, citedPapers: sample?.citedPapers ?? [], onTapCitation: onOpen)
                        .modifier(WrittenIn(isWritten: isWritten, delay: Double(index) * 0.75))
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 28)
            .staged(.synthesis, depth: 1)
        }
    }
}

/// Uncovers a claim from its first line to its source, as if it were being
/// written. A soft edge moves over finished text, so nothing reflows.
private struct WrittenIn: ViewModifier {
    let isWritten: Bool
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let edge: CGFloat = 70

    func body(content: Content) -> some View {
        content
            .mask {
                GeometryReader { geo in
                    VStack(spacing: 0) {
                        Color.black.frame(height: geo.size.height)
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: Self.edge)
                    }
                    .offset(y: isWritten || reduceMotion ? 0 : -(geo.size.height + Self.edge))
                }
            }
            .opacity(isWritten ? 1 : 0)
            .animation(.smooth(duration: reduceMotion ? 0.35 : 1.0).delay(delay), value: isWritten)
    }
}

struct InterestsPage: View {
    @ObservedObject private var preferences = Preferences.shared
    let accepts: () -> Bool
    @ScaledMetric(relativeTo: .body) private var narrowest: CGFloat = 156

    var body: some View {
        OnboardingPage {
            Headline(primary: "What are you into?",
                     secondary: "Pick a few to shape your suggestions.")
                .padding(.horizontal, Theme.margin)
                .stepTitle(.interests)
                .staged(.interests)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: narrowest), spacing: 10)], spacing: 10) {
                ForEach(Interest.allCases) { chip($0) }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 26)
            .staged(.interests, depth: 1)

            // Changes as topics are picked, so the choice visibly does something.
            VStack(spacing: 0) {
                ForEach(preferences.starterQuestions.prefix(2), id: \.self) { question in
                    QuestionRow(question: question)
                        .transition(.opacity)
                }
            }
            .animation(Motion.state, value: preferences.interests)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Suggestions: "
                + preferences.starterQuestions.prefix(2).joined(separator: ", "))
            .padding(.horizontal, 14)
            .padding(.top, 18)
            .staged(.interests, depth: 2)
        }
    }

    private func chip(_ interest: Interest) -> some View {
        let isOn = preferences.interests.contains(interest)
        return Button {
            guard accepts() else { return }
            preferences.interests.formSymmetricDifference([interest])
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isOn ? "checkmark" : interest.symbol)
                    .font(.system(size: 15, weight: isOn ? .semibold : .medium))
                    .frame(width: 22)
                    .contentTransition(.opacity)
                Text(interest.title)
                    .metaText(16, weight: .medium)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            .background(.white.opacity(isOn ? 0.30 : 0.10), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(isOn ? 0.55 : 0.14), lineWidth: Theme.hairline))
            .contentShape(Capsule())
            .animation(Motion.release, value: isOn)
        }
        .buttonStyle(ChromePressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("onboarding.interest.\(interest.rawValue)")
    }
}

struct AIPage: View {
    var body: some View {
        OnboardingPage {
            Headline(primary: "Choose your AI.",
                     secondary: "Sourced's own is included.")
                .padding(.horizontal, Theme.margin)
                .stepTitle(.ai)
                .staged(.ai)
            AIConnectView()
                .padding(.horizontal, Theme.margin)
                .padding(.top, 26)
                .staged(.ai, depth: 1)
        }
    }
}

struct ReadyPage: View {
    var body: some View {
        OnboardingPage(isAnchoredLow: true) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Now ask your own.")
                    .metaText(36, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .stepTitle(.ready)
                    .staged(.ready)
                Text("Sourced finds and sums up research. It isn't medical advice, and summaries can be wrong. Check the study, and talk to a doctor about your own health.")
                    .bodyText()
                    .foregroundStyle(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                    .staged(.ready, depth: 1)
            }
            .padding(.horizontal, Theme.margin)
            // Clears the search panel, which stands taller than the pill.
            .padding(.bottom, 28)
        }
    }
}

/// Stands in for the search field, drawn the same, where typing isn't offered.
struct QuestionField: View {
    let text: String
    let showsCaret: Bool

    var body: some View {
        HStack(spacing: 0) {
            Text(text.isEmpty ? " " : text)
                .bodyText()
                .foregroundStyle(showsCaret ? Color.white.opacity(0.6) : Theme.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .overlay(alignment: .leading) {
                    if showsCaret { Caret() }
                }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .frame(minHeight: 50)
        .background(.white.opacity(0.13), in: Self.shape)
        .overlay(Self.shape.stroke(.white.opacity(0.16), lineWidth: Theme.hairline))
        .contentShape(Self.shape)
    }

    /// A capsule at one line, still sensible when large text needs several.
    private static let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
}

/// Blinks where typing will start, as the real one does.
private struct Caret: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.55)) { context in
            let beat = Int(context.date.timeIntervalSinceReferenceDate / 0.55)
            Capsule()
                .fill(.white)
                .frame(width: 2, height: 21)
                .opacity(reduceMotion || beat.isMultiple(of: 2) ? 1 : 0)
                .animation(.easeInOut(duration: 0.15), value: beat)
        }
    }
}

/// A suggested question, set as search sets them.
struct QuestionRow: View {
    let question: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.muted)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(question)
                .metaText(16)
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minHeight: 46)
        .contentShape(Rectangle())
    }
}
