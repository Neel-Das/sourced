import SwiftUI

/// The pieces that float above content: backdrop, glass, and the bottom bar.

/// The out-of-focus sky behind search: indigo overhead, violet to one side,
/// a warm glow low down. Drawn rather than shipped as an image so it suits
/// every screen size.
struct SkyBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                LinearGradient(colors: [Color(red: 0.44, green: 0.03, blue: 0.24),
                                        Color(red: 0.56, green: 0.08, blue: 0.24),
                                        Color(red: 0.58, green: 0.10, blue: 0.29)],
                               startPoint: .topLeading, endPoint: .bottom)
                Glow(color: Color(red: 0.64, green: 0.15, blue: 0.34), size: w * 1.7)
                    .position(x: w * 1.05, y: h * 0.16)
                Glow(color: Color(red: 0.73, green: 0.24, blue: 0.05), size: w * 1.5)
                    .position(x: w * 0.05, y: h * 0.62)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// The search panel's surface: the same sky a shade lighter. Solid, so it
/// looks the same over the home screen as over a page.
struct PanelBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                LinearGradient(colors: [Color(red: 0.54, green: 0.15, blue: 0.26),
                                        Color(red: 0.46, green: 0.12, blue: 0.20)],
                               startPoint: .top, endPoint: .bottom)
                Glow(color: Color(red: 0.67, green: 0.24, blue: 0.10), size: w * 1.5)
                    .position(x: 0, y: h * 0.42)
            }
        }
    }
}

/// A soft round light that fades to nothing at its edge.
private struct Glow: View {
    let color: Color
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: size / 2))
            .frame(width: size, height: size)
    }
}

extension View {
    /// System glass where it exists, a frosted stand-in before iOS 26.
    @ViewBuilder
    func floatingGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay(shape.stroke(Theme.rule.opacity(0.6), lineWidth: Theme.hairline))
                .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
        }
    }

    /// Fills behind the clock, so text scrolling up doesn't collide with it.
    func statusBarBacking(_ color: Color) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 0)
                .background(color, ignoresSafeAreaEdges: .top)
        }
    }
}

/// A round control in the floating bar.
struct BarCircle: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Theme.ink)
            .frame(width: Theme.barHeight, height: Theme.barHeight)
            .contentShape(Circle())
            .floatingGlass(in: Circle())
    }
}

/// Two overlapping pages would say "copies"; a number in a square is what
/// browsers taught everyone to read as open tabs.
struct TabCount: View {
    let count: Int

    var body: some View {
        Text(count < 100 ? "\(count)" : "99")
            .font(.system(size: 12, weight: .bold))
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(count)))
            .foregroundStyle(Theme.ink)
            .frame(width: 22, height: 22)
            .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .strokeBorder(Theme.ink, lineWidth: 1.8))
            .animation(Motion.release, value: count)
    }
}

/// Opens the tab overview.
struct TabsButton: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TabCount(count: count)
                .frame(width: Theme.barHeight, height: Theme.barHeight)
                .contentShape(Circle())
                .floatingGlass(in: Circle())
        }
        .buttonStyle(ChromePressStyle())
        .accessibilityLabel("Tabs")
        .accessibilityValue("\(count) open")
    }
}

/// The app's main navigation: back, open tabs, search, and the one action that
/// makes sense here. It stays put while pages move beneath it, so search is
/// always under the same thumb.
struct BottomBar<Trailing: View>: View {
    let isReading: Bool
    let tabCount: Int
    let onBack: () -> Void
    let onTabs: () -> Void
    let onSearch: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            if isReading {
                Button(action: onBack) { BarCircle(symbol: "chevron.left") }
                    .accessibilityLabel("Back")
                    .accessibilityIdentifier("bar.leading")
                    .transition(.opacity)
            }

            TabsButton(count: tabCount, action: onTabs)
                .accessibilityIdentifier("bar.tabs")

            Button(action: onSearch) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    // Gives up width first when the bar is full.
                    .frame(minWidth: Theme.barHeight, maxWidth: 104)
                    .frame(height: Theme.barHeight)
                    .contentShape(Capsule())
                    .floatingGlass(in: Capsule())
            }
            .accessibilityLabel("Search")
            .accessibilityIdentifier("bar.search")

            trailing()
                .fixedSize()
        }
        .buttonStyle(ChromePressStyle())
        .padding(.horizontal, 12)
        .padding(.bottom, Theme.barMargin)
        .frame(maxWidth: .infinity)
    }
}

/// What home needs besides search, kept to the corners so the sky stays clear.
struct HomeControls: View {
    let tabCount: Int
    let onTabs: () -> Void
    let onHistory: () -> Void
    let onSettings: () -> Void

    var body: some View {
        HStack {
            // Nothing open, nothing to go to.
            if tabCount > 0 {
                TabsButton(count: tabCount, action: onTabs)
                    .accessibilityIdentifier("home.tabs")
            }
            Spacer()
            HStack(spacing: 0) {
                icon("clock", "History", action: onHistory)
                    .accessibilityIdentifier("home.history")
                icon("gearshape", "Settings", action: onSettings)
                    .accessibilityIdentifier("home.settings")
            }
            .padding(.horizontal, 4)
            .floatingGlass(in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private func icon(_ symbol: String, _ label: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Theme.ink)
                .frame(width: 46, height: Theme.barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(ChromePressStyle())
        .accessibilityLabel(label)
    }
}

extension Theme {
    /// Between the floating bar and the bottom of the screen.
    static let barMargin: CGFloat = 6
}

/// Press feedback for floating controls.
struct ChromePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(Motion.press(configuration.isPressed), value: configuration.isPressed)
    }
}

/// The solid pill: one per screen, for the thing most worth doing there.
struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.paper)
            .padding(.horizontal, 20)
            .frame(minHeight: 48)
            .background(Theme.ink, in: Capsule())
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.press(configuration.isPressed), value: configuration.isPressed)
    }
}

/// Two thoughts in one headline: the first in ink, the second stepping back.
/// While work is under way the second line shimmers, then becomes the answer
/// in place, so a page never swaps out from under its own title.
struct Headline: View {
    let primary: String
    let secondary: String
    var isWorking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(primary)
                .foregroundStyle(Theme.ink)
            ZStack(alignment: .topLeading) {
                Text(secondary)
                    .foregroundStyle(Theme.muted)
                    .shimmering(isWorking)
                    .id(secondary)
                    .transition(.opacity)
            }
        }
        .titleText()
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
