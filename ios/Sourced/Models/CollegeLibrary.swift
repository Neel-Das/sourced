import Foundation

/// A library that opens journals it pays for, once its reader signs in on the
/// library's own page. Sourced only makes the link; it never sees the sign-in.
struct CollegeLibrary: Codable, Hashable, Identifiable, Sendable {
    var name: String
    /// The library's link, with `$@` where the paper's address goes.
    var template: String
    var country = ""

    var id: String { template }
    /// Shown under the name, so a reader can tell it is their own library's.
    var host: String { URL(string: template.replacing("$@", with: ""))?.host() ?? "" }

    /// Where to read a paper through this library. Goes by its DOI, which leads
    /// to the publisher; a PubMed page has nothing for a library to unlock.
    func link(to paper: Paper) -> URL? {
        guard let doi = paper.libraryDOI else { return nil }
        // "?" and "#" would end the address early, and older journals use "<".
        let allowed = CharacterSet(charactersIn: "/:;()._-").union(.asciiLetters)
        guard let escaped = doi.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        var address = "https://doi.org/" + escaped
        // These read the address as one value. The rest take it as it is, to the end.
        if template.contains("qurl=") || template.contains("openathens.net") || !template.hasSuffix("$@") {
            address = address.addingPercentEncoding(withAllowedCharacters: .asciiLetters.union(.init(charactersIn: "-._~"))) ?? address
        }
        return URL(string: template.replacing("$@", with: address))
    }
}

extension CollegeLibrary {
    /// From a link copied off a library's site, such as
    /// "https://proxy.college.edu/login?url=https://www.jstor.org".
    init?(pasted text: String) {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = link.range(of: "[?&]q?url=", options: [.regularExpression, .caseInsensitive]),
              let library = URL(string: String(link[..<start.upperBound])),
              ["http", "https"].contains(library.scheme?.lowercased()),
              let host = library.host(), host.contains("."), library.user() == nil
        else { return nil }
        self.init(name: host, template: library.absoluteString + "$@")
    }

    /// Libraries that reached a sign-in page when the list was made.
    static let all: [CollegeLibrary] = {
        struct File: Decodable { let libraries: [[String]] }
        guard let url = Bundle.main.url(forResource: "Libraries", withExtension: "json"),
              let file = try? JSONDecoder().decode(File.self, from: Data(contentsOf: url)) else { return [] }
        return file.libraries.filter { $0.count == 3 }
            .map { CollegeLibrary(name: $0[0], template: $0[1], country: $0[2]) }
    }()

    /// Everything that fits what was typed, closest first. "ucla" and "mit"
    /// are found by the web address, since few names spell them out.
    static func matching(_ typed: String, in libraries: [CollegeLibrary] = all) -> [CollegeLibrary] {
        let words = typed.searchWords
        guard !words.isEmpty else { return libraries }
        var close: [CollegeLibrary] = [], loose: [CollegeLibrary] = []
        for library in libraries {
            let parts = (library.name + " " + library.host).searchWords
            if words.allSatisfy({ word in parts.contains { $0.hasPrefix(word) } }) {
                // A whole word beats the start of one: "mit" before "Mitchell".
                if words.allSatisfy(parts.contains) { close.append(library) } else { loose.append(library) }
            }
        }
        return close + loose
    }
}

extension Paper {
    fileprivate var libraryDOI: String? {
        guard let doi = doi?.trimmingCharacters(in: .whitespacesAndNewlines), doi.hasPrefix("10.") else { return nil }
        return doi
    }

    /// Whether a library could help: it isn't free, and there is a link to try.
    var needsLibrary: Bool { !openAccess && libraryDOI != nil }
}

private extension String {
    /// Lowercase, without accents or punctuation.
    var searchWords: [String] {
        folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: .alphanumerics.inverted).filter { !$0.isEmpty }
    }
}

private extension CharacterSet {
    static let asciiLetters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
}
