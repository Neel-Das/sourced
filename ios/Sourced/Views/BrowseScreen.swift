import SwiftUI
import SwiftData

/// The whole app on one screen: a page per tab, one bar floating over them,
/// search rising from the bottom when called, and every tab as a card when the
/// page is stepped away from.
struct BrowseScreen: View {
    @State private var store = TabStore.shared
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var draft = ""
    /// Search over a page. On the home screen it is always there.
    @State private var isSearching = false
    @State private var sheet: Sheet?

    // The overview, and the page flying to or from its card.
    @State private var showsTabs = false
    @State private var isOverviewBuilt = false
    @State private var isSettled = false
    @State private var frames = CardFrames()
    @State private var cardFrame: CGRect?
    /// The overview is being laid out; the page leaves once its card has a place.
    @State private var awaitsCard = false
    /// Raised once a page has been put on its card, ready to grow.
    @State private var takeoff = 0
    /// Covers a page with its card's picture as it starts to grow.
    @State private var veil = 0.0
    /// Only the latest flight may tidy up after itself.
    @State private var flight = 0

    // Moving between neighbouring tabs along the bar.
    @State private var swipeX: CGFloat = 0
    @State private var isSwiping = false
    @State private var isDragging = false
    @State private var swipe = 0
    @State private var swipeLanded = 0
    @State private var swipeStart: CGFloat = 0
    @State private var onScreenX = OnScreen()
    @GestureState private var isFingerOnBar = false

    // Pulling search down.
    @State private var pull: CGFloat = 0
    @GestureState private var isFingerOnPanel = false

    @State private var offersCorrection = false
    @State private var holdsTaps = false
    @State private var hold = 0

    private enum Sheet: Identifiable {
        case history, settings, latest
        /// Carries its papers, so a refresh behind it changes nothing in it.
        case synthesis(SearchResponse)

        var id: String {
            switch self {
            case .history: return "history"
            case .settings: return "settings"
            case .latest: return "latest"
            case .synthesis: return "synthesis"
            }
        }
    }

    private static let gap: CGFloat = 14

    private var isHome: Bool { store.active == nil }
    private var showsPanel: Bool { !showsTabs && (isSearching || isHome) }
    private var results: SearchResponse? { store.active?.model?.results }

    /// How far the page has backed away for search: 1 is all the way. Pulling
    /// search down brings the page back with it.
    private var stepBack: CGFloat {
        guard showsPanel, !reduceMotion else { return 0 }
        return isHome ? 1 : 1 - min(max(pull / 260, 0), 1)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            SkyBackdrop()

            // Large text needs the room itself.
            if isHome, !showsTabs, !typeSize.isAccessibilitySize {
                HomeMark()
                    // A spelling correction would half cover it.
                    .opacity(offersCorrection ? 0 : 1)
                    .animation(Motion.release, value: offersCorrection)
                    .transition(.opacity)
            }

            GeometryReader { geometry in
                browser(CardLayout(geometry))
            }
            .ignoresSafeArea(.keyboard)

            if showsPanel {
                if !isHome { scrim }
                SearchPanel(query: $draft, isActive: sheet == nil) { search($0) }
                    .offset(y: pull)
                    // Large suggestions scroll, and a drag can't do both.
                    .highPriorityGesture(pullDown, including: typeSize.isAccessibilitySize ? .subviews : .all)
                    .transition(reduceMotion ? .opacity
                                             : .move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .allowsHitTesting(!holdsTaps)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .history:
                HistorySheet { openFromHistory($0) }
            case .settings:
                SettingsView()
            case .latest:
                LatestView()
            case .synthesis(let results):
                NavigationStack {
                    SummaryView(query: results.query, papers: results.papers)
                }
                .presentationCornerRadius(30)
            }
        }
        .sensoryFeedback(.selection, trigger: swipeLanded)
        .onAppear {
            store.context = context
            store.resume()
        }
        .onChange(of: scenePhase) {
            // Where each page is scrolled to is only written along with the rest.
            if scenePhase == .background { store.save() }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            store.letOthersSleep(keeping: 1)
            if !isOverviewBuilt { store.pictures.releaseAll() }
        }
        .onPreferenceChange(OffersCorrection.self) { offersCorrection = $0 }
        .onReceive(NotificationCenter.default.publisher(for: .savedResearchCleared)) { _ in
            store.pictures.removeAll()
        }
        #if DEBUG
        .task { await openLaunchQuery() }
        #endif
    }

    // MARK: Pages and cards

    private func browser(_ layout: CardLayout) -> some View {
        ZStack(alignment: .bottom) {
            if isOverviewBuilt {
                TabOverview(store: store, layout: layout, isSettled: isSettled,
                            frames: frames,
                            onPlaced: { cardPlaced($0) },
                            onOpen: { open($0) },
                            onClose: { close($0, thrown: $1) },
                            onCloseAll: closeAll,
                            onSettings: { present(.settings) })
                    .modifier(Camera(progress: showsTabs ? 1 : 0, card: flightFrame, layout: layout))
                    .opacity(showsTabs || flightFrame != nil ? 1 : 0)
                    .allowsHitTesting(showsTabs)
                    .accessibilityHidden(!showsTabs)
                    .onAppear { if isHome { leaveForTabs() } }
            }

            // Every page awake stays built, so going back to one is instant and
            // finds it as it was.
            ForEach(store.mounted) { page($0, layout) }

            // Only ever one bar: glass takes touches even when it can't be seen.
            if showsTabs {
                OverviewBar(onHistory: { present(.history) }, onNew: newTab, onDone: done)
                    .transition(.opacity)
                    .zIndex(2)
            } else if !isHome {
                bar
                    .allowsHitTesting(!showsPanel)
                    .accessibilityHidden(showsPanel)
                    .highPriorityGesture(swipeAlong(layout))
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            if isHome && !showsTabs {
                // Closer than the margin the controls keep from the edge.
                HStack(alignment: .top, spacing: -6) {
                    HomeControls(tabCount: store.tabs.count, onTabs: openTabs,
                                 onHistory: { present(.history) },
                                 onSettings: { present(.settings) })
                    Button { present(.latest) } label: { BarCircle(symbol: "newspaper") }
                        .buttonStyle(ChromePressStyle())
                        .accessibilityLabel("Latest papers")
                        .accessibilityIdentifier("home.latest")
                        .padding(.top, 4)
                        .padding(.trailing, 16)
                }
                .transition(.opacity)
            }
        }
        .onChange(of: takeoff) {
            fly {
                showsTabs = false
                veil = 0
            }
        }
        // The system can take a touch away without it ever ending.
        .onChange(of: isFingerOnBar) {
            if !isFingerOnBar, isDragging { land(on: nil, from: swipeX, by: 0, width: 1) }
        }
        .onChange(of: isFingerOnPanel) {
            if !isFingerOnPanel, showsPanel, pull != 0 {
                withAnimation(Motion.release) { pull = 0 }
            }
        }
    }

    /// The card to fly to. None when it isn't on screen, or when things
    /// shouldn't fly at all: the page then dissolves in place.
    private var flightFrame: CGRect? { reduceMotion ? nil : cardFrame }

    private func page(_ tab: BrowserTab, _ layout: CardLayout) -> some View {
        let isCurrent = tab.id == store.current.id
        let place = place(of: tab)
        let isShown = isCurrent ? !tab.question.isEmpty && !(showsTabs && (isSettled || flightFrame == nil))
                                : isSwiping && abs(place) == 1
        let isLive = isCurrent && !showsPanel && !showsTabs && !isHome
        let isWhole = stepBack == 0 && !isSwiping
        return TabPage(tab: tab, isLive: isLive, onAsk: { search($0) }, onPathChange: { store.save() })
            .overlay(alignment: .topLeading) {
                if isCurrent, isOverviewBuilt, flightFrame != nil {
                    CardFace(tab: tab, picture: store.pictures[tab.id], layout: layout)
                        .scaleEffect(1 / layout.scale, anchor: .topLeading)
                        .frame(width: layout.screen.width, alignment: .topLeading)
                        .offset(x: -layout.insets.leading)
                        .opacity(veil)
                        .allowsHitTesting(false)
                }
            }
            .modifier(Flight(progress: isCurrent && showsTabs ? 1 : 0, card: flightFrame,
                             layout: layout, radius: isWhole ? 0 : 44))
            .scaleEffect(1 - 0.08 * stepBack, anchor: .top)
            .modifier(Slide(x: CGFloat(place) * (layout.screen.width + Self.gap) + swipeX,
                            onScreen: isCurrent ? onScreenX : nil))
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isLive && !isSwiping)
            .zIndex(isCurrent ? 1 : 0)
    }

    /// How many tabs along from the one in front.
    private func place(of tab: BrowserTab) -> Int {
        guard let here = store.tabs.firstIndex(where: { $0.id == store.activeID }),
              let there = store.tabs.firstIndex(where: { $0.id == tab.id }) else { return 0 }
        return there - here
    }

    private var bar: some View {
        let paper = store.active?.path.last
        return BottomBar(isReading: paper != nil, tabCount: store.tabs.count,
                         onBack: back, onTabs: openTabs, onSearch: openSearch) {
            if let paper {
                if let url = paper.readingURL {
                    ReadPaperButton(url: url)
                        .transition(.opacity)
                }
            } else if let results {
                ShareResultsButton(page: SharedPage(results)) { BarCircle(symbol: "square.and.arrow.up") }
                    .accessibilityIdentifier("bar.share")
                    .transition(.opacity)
                if store.active?.model?.canSynthesize(results) == true {
                    SynthesizeButton { present(.synthesis(results)) }
                        .transition(.opacity)
                }
            }
        }
        .animation(Motion.release, value: paper?.id)
        .animation(Motion.release, value: results != nil)
    }

    // MARK: Taps

    /// Ignores touches while one tap changes what is under the finger, so a
    /// second tap in the same place can't press whatever has just arrived.
    private func holdTaps() {
        hold += 1
        holdsTaps = true
        let latest = hold
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            if latest == hold { holdsTaps = false }
        }
    }

    private func present(_ next: Sheet) {
        guard sheet == nil else { return }
        sheet = next
    }

    private func back() {
        guard let tab = store.active, !tab.path.isEmpty else { return }
        holdTaps()
        tab.path.removeLast()
    }

    // MARK: Search

    private var scrim: some View {
        Color.black.opacity(0.28 * (reduceMotion ? 1 : stepBack))
            .ignoresSafeArea()
            .onTapGesture { closeSearch() }
            .transition(.opacity)
            .accessibilityElement()
            .accessibilityLabel("Close search")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { closeSearch() }
            .accessibilityIdentifier("search.dismiss")
    }

    private func openSearch() {
        holdTaps()
        draft = ""
        pull = 0
        withAnimation(Motion.panel) { isSearching = true }
    }

    private func closeSearch() {
        holdTaps()
        withAnimation(Motion.panel) { isSearching = false }
    }

    private func search(_ question: String) {
        guard TabStore.canAsk(question) else { return }
        holdTaps()
        // Going to the tab that already has it leaves this one behind.
        if let tab = store.active, store.tab(asking: question) != nil { takePicture(of: tab) }
        withAnimation(Motion.panel) {
            store.ask(question)
            isSearching = false
        }
    }

    /// Search goes down with the finger and the page comes back up to meet it.
    /// At home there is nothing under it, so it only gives a little.
    private var pullDown: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($isFingerOnPanel) { _, isDown, _ in isDown = true }
            .onChanged { drag in
                let y = drag.translation.height
                pull = !isHome && y > 0 ? y : Self.give(y)
            }
            .onEnded { drag in
                let y = drag.translation.height
                let landing = y + drag.velocity.height * 0.15
                if !isHome, landing > 110 {
                    withAnimation(.interpolatingSpring(
                        duration: 0.35, bounce: 0,
                        initialVelocity: max(0, drag.velocity.height) / 400)) { isSearching = false }
                } else {
                    withAnimation(Motion.release) { pull = 0 }
                }
            }
    }

    /// Resistance: moves less the further it is pulled.
    private static func give(_ distance: CGFloat) -> CGFloat {
        let room: CGFloat = 60
        return distance * room / (abs(distance) + room * 2)
    }

    // MARK: Overview

    private func openTabs() {
        guard !showsTabs else { return }
        holdTaps()
        endSwipe()
        if let tab = store.active { takePicture(of: tab) }
        isSettled = false
        // Turned back on the way out: the cards are still there to go to.
        if isOverviewBuilt { return leaveForTabs() }
        store.putInOrder()
        veil = 0
        cardFrame = nil
        awaitsCard = true
        isOverviewBuilt = true
    }

    private func cardPlaced(_ tab: BrowserTab) {
        guard awaitsCard, tab.id == store.activeID else { return }
        cardFrame = frames.cards[tab.id]
        leaveForTabs()
    }

    private func leaveForTabs() {
        awaitsCard = false
        fly { showsTabs = true }
    }

    private func fly(_ change: () -> Void) {
        flight += 1
        let latest = flight
        withAnimation(Motion.panel, completionCriteria: .logicallyComplete, change) {
            guard latest == flight else { return }
            if showsTabs {
                isSettled = true
            } else {
                isOverviewBuilt = false
                cardFrame = nil
            }
        }
    }

    private func open(_ tab: BrowserTab) {
        guard showsTabs else { return }
        holdTaps()
        store.open(tab)
        returnToPage()
    }

    private func done() {
        guard showsTabs else { return }
        guard let tab = store.active else { return leaveForHome() }
        open(tab)
    }

    private func newTab() {
        guard showsTabs else { return }
        draft = ""
        leaveForHome()
    }

    private func leaveForHome() {
        holdTaps()
        // Search may last have been put away by pulling it down.
        pull = 0
        cardFrame = nil
        isSettled = false
        fly {
            store.goHome()
            showsTabs = false
        }
    }

    /// Puts the page exactly on its card first, and lets it go from there. A
    /// tab with no card in sight has nowhere to come from and fades in.
    private func returnToPage() {
        cardFrame = store.activeID.flatMap { frames.cards[$0] }
        if isSettled { veil = 1 }
        isSettled = false
        isSearching = false
        takeoff += 1
    }

    /// `thrown` is how a card left, if it wasn't by its close button. The button
    /// brings the next card's under the finger, where a second tap would press it.
    private func close(_ tab: BrowserTab, thrown: Animation?) {
        if thrown == nil { holdTaps() }
        withAnimation(thrown ?? Motion.release) { store.close(tab) }
        if store.tabs.isEmpty { newTab() }
    }

    private func closeAll() {
        withAnimation(Motion.release) { store.closeAll() }
        newTab()
    }

    private func openFromHistory(_ question: String) {
        sheet = nil
        holdTaps()
        if showsTabs {
            store.ask(question, inNewTab: true)
            returnToPage()
        } else {
            withAnimation(Motion.panel) {
                store.ask(question, inNewTab: true)
                isSearching = false
            }
        }
    }

    private func takePicture(of tab: BrowserTab) {
        guard let width = tab.pageView?.bounds.width else { return }
        store.pictures.take(of: tab, height: width * 1.25)
    }

    // MARK: Swiping along the bar

    private func swipeAlong(_ layout: CardLayout) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($isFingerOnBar) { _, isDown, _ in isDown = true }
            .onChanged { drag in
                if !isDragging {
                    // From wherever it is now, so a moving page can be caught.
                    swipeStart = onScreenX.x - drag.translation.width
                    isDragging = true
                    isSwiping = true
                }
                let x = swipeStart + drag.translation.width
                if let next = store.neighbour(x < 0 ? 1 : -1) {
                    store.peek(next)
                    swipeX = x
                } else {
                    swipeX = Self.give(x)
                }
            }
            .onEnded { drag in
                let velocity = drag.velocity.width
                let landing = swipeX + velocity * 0.15
                let width = layout.screen.width
                // Not half way: a thumb starting on the bar has little room to its left.
                // On iPad a quarter of the way would be further than a thumb moves.
                let enough = min(width * 0.25, 120)
                let step = landing < -enough ? 1 : landing > enough ? -1 : 0
                let next = step == 0 || swipeX * landing < 0 ? nil : store.neighbour(step)
                land(on: next, from: swipeX, by: velocity, width: width)
            }
    }

    private func land(on next: BrowserTab?, from x: CGFloat, by velocity: CGFloat, width: CGFloat) {
        isDragging = false
        swipe += 1
        let latest = swipe
        if next != nil, let tab = store.active { takePicture(of: tab) }
        let left = next == nil ? abs(x) : width - abs(x)
        withAnimation(.interpolatingSpring(duration: 0.38, bounce: 0,
                                           initialVelocity: abs(velocity) / max(left, 1)),
                      completionCriteria: .logicallyComplete) {
            if let next { store.open(next) }
            swipeX = 0
        } completion: {
            if latest == swipe, !isDragging { endSwipe() }
        }
        if next != nil { swipeLanded += 1 }
    }

    private func endSwipe() {
        isSwiping = false
        swipeX = 0
        store.letOthersSleep()
    }

    #if DEBUG
    /// Lets a debug build open straight into a given search, so the
    /// results/detail screens can be exercised without hand-driving the
    /// UI:  simctl launch <udid> com.sourced.app -SOURCED_LAUNCH_QUERY "…"
    /// Adding -SOURCED_LAUNCH_SUMMARY 1 opens the synthesis as well.
    private func openLaunchQuery() async {
        guard let seeded = UserDefaults.standard.string(forKey: "SOURCED_LAUNCH_QUERY"),
              !seeded.isEmpty else { return }
        store.ask(seeded, inNewTab: true)
        guard UserDefaults.standard.bool(forKey: "SOURCED_LAUNCH_SUMMARY") else { return }
        while !Task.isCancelled, store.active?.model?.state == .loading {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if let results { present(.synthesis(results)) }
    }
    #endif
}

// MARK: - Motion

/// Where a page is drawn right now, mid-animation included, so a finger can
/// catch it without a jump.
private final class OnScreen { var x: CGFloat = 0 }

private struct Slide: ViewModifier, Animatable {
    var x: CGFloat
    let onScreen: OnScreen?

    nonisolated var animatableData: CGFloat {
        get { x }
        set { x = newValue }
    }

    func body(content: Content) -> some View {
        onScreen?.x = x
        return content.offset(x: x)
    }
}

/// A page on its way to its card: shrinks towards it while its window closes
/// down to the part a card shows.
private struct Flight: ViewModifier {
    let progress: CGFloat
    let card: CGRect?
    let layout: CardLayout
    /// Corners while the page is moving for some other reason.
    let radius: CGFloat

    func body(content: Content) -> some View {
        let p = card == nil ? 0 : progress
        let card = card ?? .zero
        let left = layout.insets.leading
        content
            // By measure: a background told to ignore the safe area stops
            // reaching the edges as soon as the page moves off them.
            .background {
                Theme.paper.padding(EdgeInsets(top: -layout.insets.top, leading: -left,
                                               bottom: -layout.insets.bottom,
                                               trailing: -layout.insets.trailing))
            }
            .clipShape(PageWindow(progress: p, layout: layout, radius: radius))
            .scaleEffect(1 + (layout.scale - 1) * p, anchor: .topLeading)
            .offset(x: (card.minX + layout.scale * left) * p, y: card.minY * p)
    }
}

/// The visible part of a page: all of it, or the piece on its card.
private struct PageWindow: Shape {
    var progress: CGFloat
    let layout: CardLayout
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(progress, radius) }
        set { progress = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let screen = layout.screen, insets = layout.insets
        let bottom = screen.height + (screen.width * layout.aspect - screen.height) * progress
        let top = -insets.top * (1 - progress)
        let window = CGRect(x: -insets.leading, y: top, width: screen.width,
                            height: max(0, bottom - insets.top * (1 - progress) - top))
        // Round as soon as it moves: the screen it is leaving has round corners.
        let moving = CardLayout.radius / layout.scale * min(1, progress * 6)
        return Path(roundedRect: window, cornerRadius: max(moving, radius), style: .continuous)
    }
}

/// The overview seen from the page: so close that one card fills the screen.
/// Pulling back keeps that card exactly under the shrinking page.
private struct Camera: ViewModifier {
    let progress: CGFloat
    let card: CGRect?
    let layout: CardLayout

    func body(content: Content) -> some View {
        let away = card == nil ? 0 : 1 - progress
        let card = card ?? .zero
        let zoom = 1 / layout.scale
        content
            .scaleEffect(1 + (zoom - 1) * away, anchor: .topLeading)
            .offset(x: (-layout.insets.leading - card.minX * zoom) * away,
                    y: -card.minY * zoom * away)
    }
}

/// The mark in the open sky above search. It comes together when the app
/// opens, and after that is simply there.
private struct HomeMark: View {
    @MainActor private static var hasPlayed = false
    @State private var plays = !hasPlayed

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if plays { CapsuleMark(mode: .once, size: 60) } else { SourceMark(size: 60) }
            }
            .position(x: geo.size.width / 2, y: geo.size.height * 0.2)
        }
        .ignoresSafeArea(.keyboard)
        .allowsHitTesting(false)
        .onAppear { Self.hasPlayed = true }
    }
}
