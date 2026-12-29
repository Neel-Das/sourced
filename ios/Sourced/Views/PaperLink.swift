import SafariServices
import SwiftUI

extension Paper {
    /// The best place to read it: the free copy when there is one, otherwise
    /// the publisher's page.
    var readingURL: URL? {
        [openAccess ? openAccessURL : nil, url]
            .compactMap { $0.flatMap { URL(string: $0) } }
            .first { ["http", "https"].contains($0.scheme?.lowercased()) }
    }
}

/// Opens the paper itself without leaving the app.
struct ReadPaperButton: View {
    let url: URL
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            Label("Read paper", systemImage: "book")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityIdentifier("bar.read")
        .sheet(isPresented: $isOpen) {
            WebPage(url: url)
                .ignoresSafeArea()
                .presentationCornerRadius(30)
        }
    }
}

private struct WebPage: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
