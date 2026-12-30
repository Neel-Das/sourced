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

/// "Read paper" for a page outside the tabs, whose bar has it otherwise.
struct ReadingBar: ViewModifier {
    let paper: Paper

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if let url = paper.readingURL {
                ReadPaperButton(url: url).padding(.bottom, Theme.barMargin)
            }
        }
    }
}

/// Under a paper that isn't free: opens it through the reader's college
/// library, or offers to set one up.
struct LibraryButton: View {
    let paper: Paper
    @ObservedObject private var preferences: Preferences = .shared
    @State private var isOpen = false
    @State private var isPicking = false

    var body: some View {
        if paper.needsLibrary {
            let link = preferences.library?.link(to: paper)
            Button { if link == nil { isPicking = true } else { isOpen = true } } label: {
                Label(link == nil ? "In college? Read it through your library" : "Read through my library",
                      systemImage: "building.columns")
                    .metaText(15, weight: .medium)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(Theme.link)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityIdentifier(link == nil ? "paper.pickLibrary" : "paper.library")
            .sheet(isPresented: $isOpen) {
                if let link {
                    WebPage(url: link)
                        .ignoresSafeArea()
                        .presentationCornerRadius(30)
                }
            }
            .sheet(isPresented: $isPicking) {
                NavigationStack {
                    CollegeLibraryView { isPicking = false }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { CloseButton { isPicking = false } }
                        }
                }
                .presentationCornerRadius(30)
            }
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
