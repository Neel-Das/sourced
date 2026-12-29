import SwiftUI

/// First launch. Also reachable from Settings, to see again.
///
/// One sky the whole way through, and one pill that always does the next real
/// thing: search, synthesize, carry on. The last step is the search field
/// itself, so the introduction ends by becoming the app.
struct OnboardingView: View {
    let onFinish: () -> Void

    @StateObject private var flow = OnboardingFlow(resuming: !Preferences.shared.hasOnboarded)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    @State private var samples: [OnboardingSample] = []
    @State private var others: [OnboardingSample] = []
    @State private var chosen: OnboardingSample?
    @State private var typed = 0
    @State private var isAwake = false
    @State private var hasResults = false
    @State private var isWritten = false
    @State private var isLeaving = false
    @State private var openPaper: Paper?

    /// Where the current drag was once it was clearly sideways, so the scene
    /// starts from the finger instead of jumping to it.
    @State private var dragOrigin: CGFloat?
    @State private var isVerticalDrag = false
    @GestureState private var isTouching = false
    @AccessibilityFocusState private var focused: OnboardingFlow.Step?

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                topBar
                pages
                pill
            }
            .overlay(alignment: .bottom) { searchPanel }
            .environment(\.stageWidth, geo.size.width)
            .contentShape(Rectangle())
            .simultaneousGesture(swipe(across: geo.size.width))
        }
        .background { sky }
        // Leaving opens the keyboard underneath; the scene shouldn't jump for it.
        .ignoresSafeArea(flow.step == .ready ? .keyboard : [])
        .environmentObject(flow)
        .sensoryFeedback(.impact(weight: .light), trigger: hasResults) { _, now in
            now && flow.step == .papers
        }
        .sensoryFeedback(.impact(weight: .light), trigger: isLeaving)
        .accessibilityAction(.escape) { flow.back() }
        .sheet(item: $openPaper) { paper in
            NavigationStack {
                PaperDetailView(paper: paper)
                    .modifier(ReadingBar(paper: paper))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            CloseButton { openPaper = nil }
                        }
                    }
            }
            .presentationCornerRadius(30)
        }
        .onAppear { isAwake = true }
        .onChange(of: isTouching) { _, touching in
            // Also covers a drag the system took away, which never "ends".
            if !touching { flow.release(heading: 0); dragOrigin = nil; isVerticalDrag = false }
        }
        .task { await loadSamples() }
        .task(id: flow.step) { await perform() }
        .task(id: flow.step) { await type() }
        .task(id: flow.step) { await moveFocus() }
    }

    // MARK: Scene

    private var sky: some View {
        GeometryReader { geo in
            let size = max(geo.size.width, geo.size.height) * 0.95
            ZStack {
                SkyBackdrop()
                // A light that starts behind the mark and sinks as the steps
                // go by, gone by the end so home's sky is already here.
                Circle()
                    .fill(RadialGradient(colors: [Color(red: 0.66, green: 0.36, blue: 0.78),
                                                  Color(red: 0.66, green: 0.36, blue: 0.78).opacity(0)],
                                         center: .center, startRadius: 0, endRadius: size / 2))
                    .frame(width: size, height: size)
                    .scaleEffect(isAwake || reduceMotion ? 1 : 0.5)
                    .animation(.smooth(duration: 1.6), value: isAwake)
                    .position(x: geo.size.width * 0.3, y: geo.size.height * 0.42)
                    .animation(flow.pace == .finger ? nil : .smooth(duration: 0.8)) {
                        $0
                            .offset(x: reduceMotion ? 0 : flow.progress * geo.size.width * 0.7,
                                    y: reduceMotion ? 0 : flow.progress * geo.size.height * 0.4)
                            .opacity((1 - flow.progress) * 0.55)
                    }
                // Opens on the launch screen's flat colour, then the sky arrives.
                Color("LaunchSky")
                    .opacity(isAwake ? 0 : 1)
                    .animation(.smooth(duration: 1.2), value: isAwake)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var pages: some View {
        // Always built, so no step has to be made while it is animating in.
        ZStack {
            WelcomePage(isAwake: isAwake)
                .allowsHitTesting(flow.distance(to: .welcome ... .welcome) == 0)
            SearchPage(others: others, chosen: chosen, typed: typed, hasResults: hasResults,
                       onChoose: choose, onSearch: search, onOpen: open)
                .allowsHitTesting(flow.distance(to: .ask ... .papers) == 0)
            SynthesisPage(sample: chosen, isWritten: isWritten, onOpen: open)
                .allowsHitTesting(flow.distance(to: .synthesis ... .synthesis) == 0)
            InterestsPage(accepts: { flow.acceptsTaps })
                .allowsHitTesting(flow.distance(to: .interests ... .interests) == 0)
            AIPage()
                .allowsHitTesting(flow.distance(to: .ai ... .ai) == 0)
            ReadyPage()
                .allowsHitTesting(flow.distance(to: .ready ... .ready) == 0)
        }
        .scrollDisabled(flow.pace == .finger)
        // A sideways swipe that starts on a button is a swipe, not a press.
        .disabled(flow.pace == .finger)
        .environment(\.stepFocus, $focused)
    }

    // MARK: Controls

    private var topBar: some View {
        HStack(spacing: 16) {
            Button { flow.back() } label: { BarCircle(symbol: "chevron.left") }
                .accessibilityLabel("Back")
                .accessibilityIdentifier("onboarding.back")
                .present(.ask ... .ready)
            Spacer()
            Button { flow.skip() } label: {
                Text("Skip")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 18)
                    .frame(height: Theme.barHeight)
                    .contentShape(Capsule())
                    .floatingGlass(in: Capsule())
            }
            .accessibilityLabel("Skip introduction")
            .accessibilityIdentifier("onboarding.skip")
            .present(.welcome ... .ai)
        }
        .frame(height: Theme.barHeight)
        .overlay { progressBar }
        .overlay(alignment: .leading) {
            Text("Sourced")
                .font(.system(size: 20, weight: .semibold))
                .tracking(Theme.tracking(20))
                .foregroundStyle(Theme.ink)
                .opacity(isAwake ? 1 : 0)
                .animation(.smooth(duration: 0.9).delay(0.25), value: isAwake)
                .present(.welcome ... .welcome)
        }
        .buttonStyle(ChromePressStyle())
        .padding(.horizontal, Theme.margin)
        .padding(.top, 6)
    }

    private var progressBar: some View {
        Capsule()
            .fill(.white.opacity(0.16))
            .overlay {
                Capsule()
                    .fill(.white.opacity(0.85))
                    .animation(flow.pace == .finger ? nil : Motion.state) {
                        $0.offset(x: -96 * (1 - flow.progress))
                    }
            }
            .clipShape(Capsule())
            .frame(width: 96, height: 3)
            .accessibilityElement()
            .accessibilityLabel("Step \(flow.step.order + 1) of \(OnboardingFlow.Step.allCases.count)")
            .present(.ask ... .ready)
    }

    private var pill: some View {
        Button { flow.advance() } label: {
            ZStack {
                pillLabel
                    .id(flow.step)
                    .transition(.opacity)
            }
            .animation(Motion.release, value: flow.step)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PillButtonStyle())
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("onboarding.continue")
        .frame(maxWidth: 420)
        .padding(.horizontal, Theme.margin)
        .padding(.bottom, 10)
        .opacity(isAwake ? 1 : 0)
        .animation(.smooth(duration: 0.6).delay(flow.step == .welcome ? 1.3 : 0.2), value: isAwake)
        .present(.welcome ... .ai)
        // Holds its place on the last step, where the search panel stands.
        .frame(height: 58)
    }

    @ViewBuilder
    private var pillLabel: some View {
        switch flow.step {
        case .welcome: Text("Get started")
        case .ask: Text("Search")
        case .papers: Label("Synthesize", systemImage: "sparkles").labelStyle(.titleAndIcon)
        default: Text("Continue")
        }
    }

    /// Home's search panel, waiting at the bottom edge. Touching it is how the
    /// introduction ends: the real one takes over and rises with the keyboard.
    private var searchPanel: some View {
        let distance = flow.distance(to: .ready ... .ready)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
        return Button(action: finish) {
            QuestionField(text: "Ask a health question", showsCaret: true)
                // The real field keeps one size, and this has to match it.
                .dynamicTypeSize(.large)
                .padding(14)
                .background {
                    PanelBackdrop()
                        .clipShape(shape)
                        .overlay(shape.stroke(.white.opacity(0.14), lineWidth: Theme.hairline))
                        .ignoresSafeArea(edges: .bottom)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ask a health question")
        .accessibilityHint("Finishes the introduction")
        .accessibilityIdentifier("onboarding.finish")
        .animation(flow.pace == .finger ? nil : Motion.panel) {
            $0
                .opacity(reduceMotion ? 1 - distance : 1)
                .offset(y: reduceMotion ? 0 : distance * 180)
        }
        // Rises to where the real field rests, above its three suggestions.
        .offset(y: isLeaving && !reduceMotion ? -144 : 0)
        .allowsHitTesting(distance == 0)
        .present(.ready ... .ready,
                 transition: reduceMotion ? .opacity : .offset(y: 180), animation: Motion.panel)
    }

    // MARK: Moves

    private func swipe(across width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($isTouching) { _, touching, _ in touching = true }
            .onChanged { value in
                guard !isVerticalDrag, !isLeaving else { return }
                let moved = value.translation
                if dragOrigin == nil {
                    guard abs(moved.width) > abs(moved.height) * 1.3 else {
                        isVerticalDrag = true
                        return
                    }
                    dragOrigin = moved.width
                }
                flow.follow(((dragOrigin ?? 0) - moved.width) / width)
            }
            .onEnded { value in
                guard let dragOrigin else { return }
                flow.release(heading: (dragOrigin - value.predictedEndTranslation.width) / width)
            }
    }

    private func search() {
        if flow.step == .ask { flow.advance() }
    }

    private func choose(_ sample: OnboardingSample) {
        guard flow.acceptsTaps else { return }
        chosen = sample
        typed = sample.question.count
        flow.advance()
    }

    private func open(_ paper: Paper) {
        guard flow.acceptsTaps else { return }
        openPaper = paper
    }

    private func finish() {
        guard flow.acceptsTaps, !isLeaving else { return }
        flow.finish()
        withAnimation(Motion.panel) { isLeaving = true }
        // A frame later, so the panel is already on its way when it hands over.
        Task { onFinish() }
    }

    // MARK: Choreography

    private func loadSamples() async {
        let loaded = await Task.detached(priority: .userInitiated) {
            OnboardingSample.all(from: Library.shared.starter)
        }.value
        samples = loaded
        chosen = loaded.first
        others = Array(loaded.dropFirst())
    }

    /// Plays what a step does once it has arrived, and rewinds what is behind
    /// or ahead only after it has faded, so nobody sees it happen.
    private func perform() async {
        let step = flow.step
        if step == .papers { hasResults = true }
        if step == .synthesis {
            guard await pause(0.35) else { return }
            isWritten = true
        }
        guard await pause(0.5) else { return }
        hasResults = step >= .papers
        isWritten = step >= .synthesis
        if step != .ask { others = samples.filter { $0 != chosen } }
    }

    /// Types the first question out, the way the reader is about to.
    private func type() async {
        guard flow.step == .ask, typed == 0, !reduceMotion, !voiceOver else {
            if flow.step >= .ask { typed = .max }
            return
        }
        guard await pause(0.55) else { return typed = .max }
        for count in 1...max(1, chosen?.question.count ?? 1) {
            typed = count
            guard await pause(0.03) else { break }
        }
        typed = .max
    }

    private func moveFocus() async {
        guard voiceOver, await pause(0.6) else { return }
        focused = flow.step
    }

    /// False if the step changed while waiting.
    private func pause(_ seconds: Double) async -> Bool {
        (try? await Task.sleep(for: .seconds(seconds))) != nil
    }
}
