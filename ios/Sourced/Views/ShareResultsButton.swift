import SwiftUI

/// Sends results as a web page. See `SharedPage`.
struct ShareResultsButton<Label: View>: View {
    let page: SharedPage
    @ViewBuilder let label: () -> Label

    var body: some View {
        ShareLink(item: page, preview: SharePreview(page.question.sentenceCased), label: label)
            .accessibilityLabel("Share results")
    }
}
