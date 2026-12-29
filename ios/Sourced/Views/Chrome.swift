import SwiftUI

/// The pieces that float above content: backdrop, glass, and the bottom bar.

/// The calm, out-of-focus sky behind search. Drawn rather than shipped as an
/// image so it suits both appearances and every screen size.
struct SkyBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                LinearGradient(colors: base, startPoint: .top, endPoint: .bottom)
                glow(warm, size: w * 1.1)
                    .position(x: w * 0.85, y: h * 0.42)
                glow(cool, size: w * 1.3)
                    .position(x: w * 0.1, y: h * 0.18)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func glow(_ color: Color, size: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [color, color.opacity(0)],
                                 center: .center, startRadius: 0, endRadius: size / 2))
            .frame(width: size, height: size)
    }

    private var base: [Color] {
        scheme == .dark
            ? [Color(white: 0.02), Color(red: 0.07, green: 0.08, blue: 0.11)]
            : [Color(red: 0.55, green: 0.66, blue: 0.80),
               Color(red: 0.74, green: 0.79, blue: 0.88),
               Color(red: 0.90, green: 0.86, blue: 0.90)]
    }
    private var warm: Color {
        scheme == .dark ? Color(red: 0.24, green: 0.19, blue: 0.24).opacity(0.7)
                        : Color(red: 0.95, green: 0.82, blue: 0.82).opacity(0.75)
    }
    private var cool: Color {
        scheme == .dark ? Color(red: 0.12, green: 0.16, blue: 0.24).opacity(0.7)
                        : Color(red: 0.66, green: 0.78, blue: 0.93).opacity(0.8)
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
struct Headline: View {
    let primary: String
    let secondary: String
    /// Gives the second part its own line, for a first part that is someone's
    /// words and may not end in punctuation.
    var breaks = false
    @ScaledMetric(relativeTo: .title) private var size: CGFloat = 28

    var body: some View {
        (Text(primary).foregroundStyle(Theme.ink)
            + Text(breaks ? "\n" : " ")
            + Text(secondary).foregroundStyle(Theme.muted))
            .font(.system(size: size, weight: .semibold))
            .tracking(size * -0.025)
            .lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A small rounded tile holding a symbol, leading a row.
struct IconTile: View {
    let symbol: String
    var tint: Color = Theme.muted

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 28, height: 28)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}
