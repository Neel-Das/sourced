import Foundation

/// A question put right, in pieces so the changed words can stand out.
struct SpellingCorrection: Equatable {
    struct Piece: Equatable {
        var text: String
        var isChanged = false
    }

    let pieces: [Piece]

    var question: String { pieces.map(\.text).joined() }

    /// The pieces to show. A long question is cut down to the changed words and
    /// a little either side: they are what there is to agree to.
    func excerpt(longest: Int = 80) -> [Piece] {
        guard question.count > longest else { return pieces }
        var shown: [Piece] = []
        for (index, piece) in pieces.enumerated() {
            if piece.isChanged {
                shown.append(piece)
                continue
            }
            let words = piece.text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
            // A piece touching a change starts or ends in the space between them.
            let after = index == 0 ? 0 : 3, before = index == pieces.count - 1 ? 0 : 3
            guard words.count > after + before + 1 else {
                shown.append(piece)
                continue
            }
            let head = words.prefix(after).joined(separator: " ")
            let tail = words.suffix(before).joined(separator: " ")
            shown.append(Piece(text: head + (after > 0 ? " …" : "…") + (before > 0 ? " " + tail : "")))
        }
        return shown
    }
}
