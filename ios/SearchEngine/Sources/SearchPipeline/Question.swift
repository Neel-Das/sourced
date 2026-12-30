import Foundation
import SearchModels

/// What is wrong with a typed question. The messages are shown as they are.
public enum QuestionError: LocalizedError, Equatable, Sendable {
    case tooLong, nothingToSearchFor

    public var errorDescription: String? {
        switch self {
        case .tooLong: "That question is too long. Keep it under \(longestQuestion) characters."
        case .nothingToSearchFor: "Type a few words to search for."
        }
    }
}

private let shortestQuestion = 3
private let longestQuestion = 300

/// Tidies a typed question, or throws what is wrong with it.
public func cleanedQuestion(_ value: String) throws -> String {
    let printable = value.unicodeScalars.map { $0.value < 0x20 || $0.value == 0x7F ? " " : $0 }
    let question = String(String.UnicodeScalarView(printable)).collapsingSpaces
    let letters = question.unicodeScalars
    if letters.count > longestQuestion { throw QuestionError.tooLong }
    guard letters.count >= shortestQuestion, letters.contains(where: \.isLetterOrNumber) else {
        throw QuestionError.nothingToSearchFor
    }
    return question
}

private extension Unicode.Scalar {
    var isLetterOrNumber: Bool {
        switch properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: properties.numericType != nil
        }
    }
}
