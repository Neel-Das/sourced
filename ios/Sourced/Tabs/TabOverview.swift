import SwiftUI
import UIKit

/// Where cards go, worked out from the screen so the page and its card agree.
struct CardLayout: Equatable {
    /// The whole screen, and how much of its edges the system keeps.
    let screen: CGSize
    let insets: EdgeInsets

    static let spacing: CGFloat = 16
    static let radius: CGFloat = 20

    init(_ geometry: GeometryProxy) {
        insets = geometry.safeAreaInsets
        screen = CGSize(width: geometry.size.width + insets.leading + insets.trailing,
                        height: geometry.size.height + insets.top + insets.bottom)
    }

    private var room: CGFloat {
        screen.width - insets.leading - insets.trailing - Theme.margin * 2
    }

    /// Two on a phone, more where they fit.
    var columns: Int { max(2, Int((room + Self.spacing) / (220 + Self.spacing))) }

    var cardWidth: CGFloat {
        max(1, (room - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    /// How tall a card is for its width: the top of the page, not all of it.
    var aspect: CGFloat {
        guard screen.width > 0 else { return 1 }
        return min(1.25, max(0.4, (screen.height - insets.top) / screen.width))
    }

    var cardHeight: CGFloat { cardWidth * aspect }
    /// Page to card.
    var scale: CGFloat { screen.width > 0 ? cardWidth / screen.width : 1 }
}

/// Where each card is right now. Read when something takes off or a finger
/// lands, so not worth redrawing for.
@MainActor
final class CardFrames {
    var cards: [UUID: CGRect] = [:]
}

/// Every open tab as a card, on the sky.
struct TabOverview: View {
    let store: TabStore
    let layout: CardLayout
    /// False while a page is on its way in or out.
    let isSettled: Bool
    let frames: CardFrames
    /// Told each time a card is given its place.
    let onPlaced: (BrowserTab) -> Void
    let onOpen: (BrowserTab) -> Void
    /// With how it was thrown, or nil from its close button.
    let onClose: (BrowserTab, Animation?) -> Void
    let onCloseAll: () -> Void
    let onSettings: () -> Void

    static let space = "tab-overview"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swiped: UUID?
    @State private var swipeX: CGFloat = 0
    @State private var asksToCloseAll = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                grid
                if store.tabs.count > 1 { closeAll }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, Theme.barHeight + 28)
            .background(SidewaysPan(onBegan: beginSwipe, onChanged: { swipeX = $0 },
                                    onEnded: endSwipe))
        }
        .scrollDisabled(!isSettled)
        // Cards fade out before they reach the clock.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .bottom)
                    .frame(height: max(layout.insets.top, 12))
                Color.black
            }
            .ignoresSafeArea()
        }
        .coordinateSpace(.named(Self.space))
    }

    private var header: some View {
        HStack {
            Text("\(store.tabs.count) tab\(store.tabs.count == 1 ? "" : "s")")
                .titleText()
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText(value: Double(store.tabs.count)))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("tabs.title")
            Spacer()
            Button(action: onSettings) { BarCircle(symbol: "gearshape") }
                .buttonStyle(ChromePressStyle())
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("tabs.settings")
        }
        .padding(.top, 8)
        .padding(.bottom, 16)
    }

    private var grid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: CardLayout.spacing,
                                                     alignment: .top),
                                 count: layout.columns),
                  spacing: 20) {
            ForEach(Array(store.tabs.enumerated()), id: \.element.id) { index, tab in
                card(tab, number: index + 1)
            }
        }
    }

    private func card(_ tab: BrowserTab, number: Int) -> some View {
        let x = swiped == tab.id ? swipeX : 0
        return TabCard(tab: tab, picture: store.pictures[tab.id], layout: layout, number: number,
                       showsClose: isSettled,
                       onFrame: { frame in
                           frames.cards[tab.id] = frame
                           onPlaced(tab)
                       },
                       onOpen: { onOpen(tab) }, onClose: { onClose(tab, nil) })
            .offset(x: x)
            .opacity(1 - min(abs(x) / layout.screen.width, 0.7))
            .zIndex(swiped == tab.id ? 1 : 0)
            // Thrown cards carry on the way they were going; others step back.
            .transition(reduceMotion || x == 0
                ? .opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.9))
                : .offset(x: x > 0 ? layout.screen.width : -layout.screen.width)
                    .combined(with: .opacity))
            .task { await store.pictures.load(tab.id) }
            .onDisappear {
                frames.cards[tab.id] = nil
                store.pictures.release(tab.id)
            }
    }

    private var closeAll: some View {
        Button("Close all tabs") { asksToCloseAll = true }
            .metaText(15, weight: .medium)
            .foregroundStyle(Theme.muted)
            .frame(minHeight: 44)
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
            .buttonStyle(ChromePressStyle())
            .accessibilityIdentifier("tabs.closeAll")
            .padding(.top, 20)
            .confirmationDialog("Close all \(store.tabs.count) tabs?", isPresented: $asksToCloseAll,
                                titleVisibility: .visible) {
                Button("Close all tabs", role: .destructive, action: onCloseAll)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your questions stay in History.")
            }
    }

    // MARK: Swiping a card away

    private func beginSwipe(at point: CGPoint) -> Bool {
        guard isSettled, let hit = frames.cards.first(where: { $0.value.contains(point) })
        else { return false }
        swiped = hit.key
        swipeX = 0
        return true
    }

    private func endSwipe(_ x: CGFloat, _ velocity: CGFloat, _ wasCancelled: Bool) {
        // Where the finger was sending it, not only where it let go.
        let landing = x + velocity * 0.15
        let leaves = !wasCancelled && abs(landing) > layout.cardWidth * 0.6 && landing * x > 0
        guard leaves, let tab = store.tabs.first(where: { $0.id == swiped }) else {
            withAnimation(.interpolatingSpring(duration: 0.35, bounce: 0.12,
                                               initialVelocity: x == 0 ? 0 : -velocity / x)) {
                swipeX = 0
            }
            return
        }
        onClose(tab, .interpolatingSpring(duration: 0.4, bounce: 0,
                                          initialVelocity: abs(velocity) / layout.screen.width))
    }
}

/// A tab in the overview: the top of its page, then the question.
private struct TabCard: View {
    let tab: BrowserTab
    let picture: UIImage?
    let layout: CardLayout
    let number: Int
    let showsClose: Bool
    let onFrame: (CGRect) -> Void
    let onOpen: () -> Void
    let onClose: () -> Void

    private let shape = RoundedRectangle(cornerRadius: CardLayout.radius, style: .continuous)

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 9) {
                CardFace(tab: tab, picture: picture, layout: layout)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: Theme.hairline))
                    .onGeometryChange(for: CGRect.self) {
                        $0.frame(in: .named(TabOverview.space))
                    } action: { onFrame($0) }
                Text(tab.question.sentenceCased)
                    .metaText(14, weight: .medium)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromePressStyle())
        .accessibilityLabel(tab.question.sentenceCased)
        .accessibilityHint("Opens this tab")
        .accessibilityIdentifier("tab.\(number)")
        .overlay(alignment: .topTrailing) { close }
    }

    private var close: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Color(white: 0.28).opacity(0.94), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(ChromePressStyle())
        .opacity(showsClose ? 1 : 0)
        .animation(Motion.release, value: showsClose)
        .accessibilityLabel("Close tab, \(tab.question)")
        .accessibilityIdentifier("tab.\(number).close")
    }
}

/// The top of a page, small. A picture of it where there is one, otherwise the
/// same page drawn from the copy on this phone.
struct CardFace: View {
    let tab: BrowserTab
    let picture: UIImage?
    let layout: CardLayout

    @State private var saved: SearchResponse?

    private var response: SearchResponse? { tab.model?.results ?? saved }

    var body: some View {
        Color.clear
            .overlay(alignment: .topLeading) {
                if let picture {
                    Image(uiImage: picture)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: layout.cardWidth, height: layout.cardHeight, alignment: .top)
                } else {
                    drawn
                        .frame(width: layout.screen.width, alignment: .topLeading)
                        .scaleEffect(layout.scale, anchor: .topLeading)
                }
            }
            .frame(width: layout.cardWidth, height: layout.cardHeight, alignment: .topLeading)
            .background(Theme.paper)
            .clipped()
            .accessibilityHidden(true)
            .task(id: "\(picture == nil) \(tab.question)") {
                guard picture == nil, tab.model?.results == nil else { return }
                let question = tab.question
                saved = await Task.detached { Library.shared.search(for: question) }.value
            }
    }

    private var drawn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Headline(primary: tab.question.sentenceCased, secondary: "")
                .padding(.horizontal, Theme.margin)
                .padding(.top, 20)
                .padding(.bottom, 14)
            ForEach(response?.papers.prefix(3) ?? []) { PaperRow(paper: $0) }
        }
        .dynamicTypeSize(.large)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The overview's own bar, sitting where the page's bar was.
struct OverviewBar: View {
    let onHistory: () -> Void
    let onNew: () -> Void
    let onDone: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onHistory) { BarCircle(symbol: "clock") }
                .buttonStyle(ChromePressStyle())
                .accessibilityLabel("History")
                .accessibilityIdentifier("tabs.history")
            Button(action: onNew) {
                Label("New tab", systemImage: "plus")
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
            }
            .buttonStyle(PillButtonStyle())
            .accessibilityIdentifier("tabs.new")
            Button(action: onDone) {
                Text("Done")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 20)
                    .frame(height: Theme.barHeight)
                    .contentShape(Capsule())
                    .floatingGlass(in: Capsule())
            }
            .buttonStyle(ChromePressStyle())
            .accessibilityIdentifier("tabs.done")
        }
        .padding(.bottom, Theme.barMargin)
        .frame(maxWidth: .infinity)
    }
}

/// Sideways drags on the cards. Done in UIKit because a SwiftUI drag inside a
/// scroll view stops it scrolling; here an up-or-down drag is turned away
/// immediately and the scroll view never notices.
private struct SidewaysPan: UIViewRepresentable {
    /// Whether there is something to drag at that point.
    let onBegan: (CGPoint) -> Bool
    let onChanged: (CGFloat) -> Void
    let onEnded: (_ x: CGFloat, _ velocity: CGFloat, _ wasCancelled: Bool) -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) { view.handlers = self }

    static func dismantleUIView(_ view: Anchor, coordinator: ()) {
        view.pan.view?.removeGestureRecognizer(view.pan)
    }

    final class Anchor: UIView, UIGestureRecognizerDelegate {
        var handlers: SidewaysPan?
        lazy var pan: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(moved))
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            return pan
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, pan.view == nil else { return }
            var view = superview
            while let next = view, !(next is UIScrollView) { view = next.superview }
            view?.addGestureRecognizer(pan)
        }

        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard gesture === pan, let scroll = pan.view as? UIScrollView else { return true }
            let velocity = pan.velocity(in: scroll)
            guard abs(velocity.x) > abs(velocity.y) else { return false }
            // Card frames are measured from the visible top of the scroll view.
            var point = pan.location(in: nil)
            let start = pan.translation(in: nil)
            let origin = scroll.convert(scroll.bounds, to: nil).origin
            point.x -= start.x + origin.x + scroll.safeAreaInsets.left
            point.y -= start.y + origin.y + scroll.safeAreaInsets.top
            return handlers?.onBegan(point) ?? false
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other === (pan.view as? UIScrollView)?.panGestureRecognizer
        }

        @objc private func moved() {
            let x = pan.translation(in: nil).x
            switch pan.state {
            case .began, .changed: handlers?.onChanged(x)
            case .ended: handlers?.onEnded(x, pan.velocity(in: nil).x, false)
            case .cancelled, .failed: handlers?.onEnded(x, 0, true)
            default: break
            }
        }
    }
}
