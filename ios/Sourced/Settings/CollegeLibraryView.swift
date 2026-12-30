import SwiftUI

/// Picking the library to read through. Shown in Settings and from a paper.
struct CollegeLibraryView: View {
    @ObservedObject var preferences: Preferences = .shared
    /// Called once one is chosen, to leave the page.
    let onPick: () -> Void

    @State private var sought = ""

    var body: some View {
        let found = CollegeLibrary.matching(sought)
        List {
            Group {
                if sought.isBlank {
                    Text("Read papers your college pays for. You sign in on your library's own page, and Sourced never sees your password.")
                        .bodyText()
                        .foregroundStyle(Theme.muted)
                        .padding(.bottom, 12)
                    if let chosen = preferences.library {
                        row(chosen, isChosen: true)
                        Button("Stop using this library") { preferences.library = nil }
                            .metaText(17)
                            .foregroundStyle(Theme.score(0))
                            .frame(minHeight: 44)
                            .buttonStyle(RowPressStyle())
                            .accessibilityIdentifier("library.remove")
                            .padding(.bottom, 12)
                    }
                }
                NavigationLink {
                    LibraryLinkView(preferences: preferences, onPick: onPick)
                } label: {
                    Text(found.isEmpty ? "No match. Add your library's link" : "Not listed? Add your library's link")
                        .metaText(17)
                        .foregroundStyle(Theme.link)
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("library.addLink")
                ForEach(found) { library in
                    if library != preferences.library || !sought.isBlank {
                        row(library, isChosen: library == preferences.library)
                    }
                }
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(.init(top: 0, leading: Theme.margin, bottom: 0, trailing: Theme.margin))
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .background(Theme.paper.ignoresSafeArea())
        .searchable(text: $sought, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search colleges")
        .autocorrectionDisabled()
        .navigationTitle("College library")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ library: CollegeLibrary, isChosen: Bool) -> some View {
        Button {
            preferences.library = library
            onPick()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(library.name)
                        .metaText(17)
                        .foregroundStyle(Theme.ink)
                    if library.host != library.name {
                        Text(library.host)
                            .metaText()
                            .foregroundStyle(Theme.muted)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if isChosen {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier(isChosen ? "library.chosen" : "library.row")
    }
}

/// For a library that isn't in the list.
private struct LibraryLinkView: View {
    @ObservedObject var preferences: Preferences
    let onPick: () -> Void

    @State private var link = ""
    @State private var isWrong = false
    @FocusState private var isTyping: Bool

    var body: some View {
        SettingsPage(title: "Library link") {
            Text("On your library's website, copy the link to any journal or database, and paste it here. It should have \"url=\" in the middle, like this:\n\nproxy.college.edu/login?url=…")
                .bodyText()
                .foregroundStyle(Theme.muted)
            VStack(alignment: .leading, spacing: 12) {
                TextField("https://", text: $link)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.done)
                    .focused($isTyping)
                    .onSubmit(add)
                    .metaText(17)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .background(Theme.tile, in: Capsule())
                    .accessibilityLabel("Library link")
                    .accessibilityIdentifier("library.link")
                if isWrong {
                    Text("That link won't work here. It needs to start with https:// and have \"url=\" in it.")
                        .metaText(15)
                        .foregroundStyle(Theme.score(0))
                        .accessibilityIdentifier("library.problem")
                }
                Button("Add library", action: add)
                    .buttonStyle(PillButtonStyle())
                    .disabled(link.isBlank)
                    .accessibilityIdentifier("library.add")
            }
        }
        .onAppear { isTyping = true }
        .onChange(of: link) { isWrong = false }
    }

    private func add() {
        guard let library = CollegeLibrary(pasted: link) else { return isWrong = true }
        preferences.library = library
        onPick()
    }
}
