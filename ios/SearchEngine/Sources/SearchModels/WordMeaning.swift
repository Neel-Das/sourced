/// What PubMed takes part of a question to mean: "teenagers" is its subject
/// "Adolescent", and "ozempic" its substance "semaglutide".
public struct WordMeaning: Equatable, Sendable {
    /// The words as asked.
    public var words: String
    /// Every name for it, lowercase, the words themselves included.
    public var names: [String]
    /// PubMed's own headings for it, lowercase. Papers are filed under these.
    /// Empty for a word that isn't a subject, like "usage".
    public var headings: [String]

    public init(words: String, names: [String], headings: [String]) {
        self.words = words
        self.names = names
        self.headings = headings
    }
}
