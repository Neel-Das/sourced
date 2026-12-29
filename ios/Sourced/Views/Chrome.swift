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
                LinearGradient(colors: [Color(red: 0.13, green: 0.01, blue: 0.44),
                                        Color(red: 0.21, green: 0.04, blue: 0.44),
                                        Color(red: 0.24, green: 0.15, blue: 0.42)],
                               startPoint: .topLeading, endPoint: .bottom)
                Glow(color: Color(red: 0.38, green: 0.27, blue: 0.52), size: w * 1.7)
                    .position(x: w * 1.05, y: h * 0.16)
                Glow(color: Color(red: 0.52, green: 0.13, blue: 0.34), size: w * 1.5)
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
                LinearGradient(colors: [Color(red: 0.33, green: 0.21, blue: 0.48),
                                        Color(red: 0.25, green: 0.20, blue: 0.46)],
                               startPoint: .top, endPoint: .bottom)
                Glow(color: Color(red: 0.55, green: 0.17, blue: 0.36), size: w * 1.5)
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

/// The app's only navigation: where you were, search, and the one action that
/// makes sense here. It stays put while pages move beneath it, so search is
/// always under the same thumb.
struct BottomBar<Trailing: View>: View {
    let isReading: Bool
    let onLeading: () -> Void
    let onSearch: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onLeading) {
                BarCircle(symbol: isReading ? "chevron.left" : "square.on.square")
            }
            .accessibilityLabel(isReading ? "Back" : "History")
            .accessibilityIdentifier("bar.leading")

            Button(action: onSearch) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 104, height: Theme.barHeight)
                    .contentShape(Capsule())
                    .floatingGlass(in: Capsule())
            }
            .accessibilityLabel("Search")
            .accessibilityIdentifier("bar.search")

            trailing()
        }
        .buttonStyle(ChromePressStyle())
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
    }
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
