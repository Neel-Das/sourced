import SwiftUI

/// Asks before anything goes to an AI company: who gets it, what they get and
/// when. Apple requires this (5.1.2(i)), and a health question can be personal.
/// Asked once for each company, and again if the reader disconnects it.
struct AIPermissionView: View {
    let recipient: AIRecipient
    let onAllow: () -> Void
    let onDecline: () -> Void

    private var others: String { recipient.name == recipient.owner ? "" : ", which runs \(recipient.name)" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Headline(primary: "Send this to \(recipient.owner)?",
                         secondary: "\(recipient.name) needs it to write for you.")

                VStack(alignment: .leading, spacing: 18) {
                    item("text.bubble", "For a synthesis",
                         "Your question, with the titles, details and abstracts of the papers found.")
                    item("doc.text", "Each time you open a paper",
                         "Its title and abstract, or parts of its full text.")
                    item("arrow.up.right", "Straight to \(recipient.owner)\(others)",
                         "It goes from this phone under your own account, so they can tell it's yours. Their terms apply.")
                    if let warning = recipient.warning {
                        item("exclamationmark.triangle", "Before you agree", warning)
                            .accessibilityIdentifier("ai.permission.warning")
                    }
                }

                Text("Health questions can be personal, so leave out names and private details. "
                     + "To take this back, disconnect it in Settings, AI.")
                    .metaText()
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 8) {
                    FlowRow(spacing: 10) {
                        Button("Allow", action: onAllow)
                            .buttonStyle(PillButtonStyle())
                            .accessibilityHint("Sends this to \(recipient.owner)")
                            .accessibilityIdentifier("ai.permission.allow")
                        Button("Don't allow", action: onDecline)
                            .buttonStyle(GlassPillStyle())
                            .accessibilityIdentifier("ai.permission.decline")
                    }
                    if let page = recipient.privacyPage {
                        Link(destination: page) {
                            Text("\(recipient.owner)'s privacy policy")
                                .metaText(15, weight: .medium)
                                .foregroundStyle(.tint)
                                .multilineTextAlignment(.leading)
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("ai.permission.privacy")
                    }
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.paper.ignoresSafeArea())
    }

    private func item(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(Theme.muted)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .metaText(17, weight: .medium)
                    .foregroundStyle(Theme.ink)
                Text(detail)
                    .metaText(15)
                    .foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
