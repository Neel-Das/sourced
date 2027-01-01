@testable import EvidenceMap
import Testing

private let words = WordPieces(vocabulary: "[PAD]\n[UNK]\n[CLS]\n[SEP]\n[MASK]\nsleep\n##ing\ndid\nnot\n.\n;\nzinc\ncafe")!

@Test func wordsAreSplitIntoKnownPieces() {
    #expect(words.pieces("Sleeping did NOT.") == [5, 6, 7, 8, 9])
    #expect(words.pieces("Café") == [12], "accents are dropped")
    #expect(words.pieces("sleepy") == [1], "part of a word isn't enough")
}

@Test func longAbstractsKeepTheirEnd() {
    let input = words.input(treatment: "zinc", outcome: "sleep", abstract: "did did did not sleep", length: 9)
    #expect(input.ids == [2, 11, 10, 5, 3, 7, 8, 5, 3])
    #expect(input.isAbstract == [0, 0, 0, 0, 0, 1, 1, 1, 1])
    #expect(input.count == 9)
}

@Test func shortAbstractsArePadded() {
    let input = words.input(treatment: "zinc", outcome: "sleep", abstract: "not", length: 9)
    #expect(input.ids == [2, 11, 10, 5, 3, 8, 3, 0, 0])
    #expect(input.isAbstract == [0, 0, 0, 0, 0, 1, 1, 0, 0])
    #expect(input.count == 7)
}
