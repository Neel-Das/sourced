import SwiftUI

/// Page colour for reading a paper.
enum ReaderTheme: String, CaseIterable, Identifiable {
    case automatic, cream, rose, mist, night
    var id: String { rawValue }

    var name: String { rawValue.capitalized }

    var background: Color {
        switch self {
        case .automatic: return Theme.paper
        case .cream: return Color(red: 0.98, green: 0.95, blue: 0.88)
        case .rose: return Color(red: 0.99, green: 0.93, blue: 0.93)
        case .mist: return Color(red: 0.92, green: 0.95, blue: 0.98)
        case .night: return .black
        }
    }

    /// Fixed for the coloured pages, so their text keeps its contrast when
    /// the phone is in the other appearance.
    var scheme: ColorScheme? {
        switch self {
        case .automatic: return nil
        case .cream, .rose, .mist: return .light
        case .night: return .dark
        }
    }
}

/// Puts a page on the reader's chosen colour.
struct ReaderPage: ViewModifier {
    @AppStorage("readerTheme") private var theme: ReaderTheme = .automatic
    @Environment(\.colorScheme) private var system

    func body(content: Content) -> some View {
        content
            .statusBarBacking(theme.background)
            .background(theme.background.ignoresSafeArea())
            .environment(\.colorScheme, theme.scheme ?? system)
            .animation(Motion.state, value: theme)
    }
}

/// Page colour and the paper's own links, from the bar.
struct ReaderMenu: View {
    let paper: Paper
    @AppStorage("readerTheme") private var theme: ReaderTheme = .automatic

    var body: some View {
        Menu {
            if let link = paper.url, let url = URL(string: link) {
                Link(destination: url) { Label("Publisher site", systemImage: "arrow.up.right") }
                ShareLink(item: url)
            }
            Picker("Page colour", selection: $theme) {
                ForEach(ReaderTheme.allCases) { Text($0.name).tag($0) }
            }
        } label: {
            BarCircle(symbol: "textformat.size")
        }
        .accessibilityLabel("Reading options")
        .accessibilityIdentifier("bar.reader")
    }
}
