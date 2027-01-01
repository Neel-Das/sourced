import Foundation

/// One string per sentence. A full stop only ends one before a space and a
/// capital, digit or bracket, and not after "vs." or "e.g.".
func sentences(in text: String) -> [String] {
    let letters = Array(text)
    var found: [String] = [], start = 0, index = 0
    while index < letters.count {
        defer { index += 1 }
        guard ".!?".contains(letters[index]) else { continue }
        var end = index + 1
        while end < letters.count, ")]\"\u{201D}'".contains(letters[end]) { end += 1 }
        guard end < letters.count, letters[end].isWhitespace else { continue }
        guard let next = letters[end...].firstIndex(where: { !$0.isWhitespace }) else { break }
        let opens = letters[next].isUppercase || letters[next].isNumber || "([\"\u{201C}".contains(letters[next])
        guard opens, !isAbbreviation(letters[start..<index], beforeNumber: letters[next].isNumber) else { continue }
        found.append(String(letters[start..<end]))
        start = next
        index = next - 1
    }
    if start < letters.count { found.append(String(letters[start...])) }
    return found.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
}

private func isAbbreviation(_ before: ArraySlice<Character>, beforeNumber: Bool) -> Bool {
    // "P = . 05" has nothing but a sign before the point.
    guard let last = before.last, !last.isWhitespace, !"=<>\u{2264}\u{2265}".contains(last) else { return true }
    let word = String(before.reversed().prefix { !$0.isWhitespace && !"([".contains($0) }.reversed()).lowercased()
    if ["vs", "e.g", "i.e", "al", "approx", "ca", "cf", "dr", "st", "resp", "viz", "subsp", "var"].contains(word) { return true }
    return beforeNumber && ["no", "nos", "fig", "figs", "p", "vol", "ref"].contains(word)
}

/// How many people took part, or nil when the sentences don't plainly say.
func participants(in sentences: [String]) -> Int? {
    // Who was randomized or enrolled comes first. Who finished is a fallback.
    for context in [joined, studied, finished] {
        for sentence in sentences {
            let text = plainText(sentence)
            if let count = count(in: text, context: context) { return count }
        }
    }
    return nil
}

private let joined = #"\b(?:randomi[sz]ed|randomly|allocated|assigned|enrol+ed|recruited|participated|took part|total of|in total|were included|(?:conducted|performed|carried out) (?:on|in|with|among))\b"#
private let studied = #"\b(?:trial|study|studied|cross-?over|double-blind\w*|placebo|received|included|sample|divided)\b"#
private let finished = #"\b(?:completed|completers|analy[sz]ed|finished)\b"#

private let people = "(?:participants|patients|adults|women|men|subjects|volunteers|individuals|people|persons|children|adolescents|students|athletes|players|males|females|outpatients|inpatients|seniors|residents|cyclists|runners|workers|nurses|infants|survivors|boys|girls|veterans|soldiers|elders|insomniacs|users|smokers|employees|cases)"
private let numberWord = "(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fourty|fifty|sixty|seventy|eighty|ninety|hundred|thousand)"
private let number = #"\d{1,3}(?:[, ]\d{3})+|\d+|\#(numberWord)(?:(?:[ -]|,? and )\#(numberWord))*"#
/// Between a number and its people, these mean it counted something else.
private let otherUnit = #"(?:years?|yrs?|y|year-old|years-old|weeks?|months?|days?|hours?|h|min|minutes|mg|g|kg|mcg|iu|ml|percent|of|groups?|arms?|times|cent(?:er|re)s?|sites?|hospitals?|clinics?|trials?|studies|to|or|per|in|with|from|for|vs|versus|were|was|who|whom|than|by|pairs|placebo|controls?|each)\b"#

private func count(in text: String, context: String) -> Int? {
    let whole = text as NSString
    let pattern = #"(?<![\d.,±<>≥≤=/a-z+-])(?<![<>≥≤=±] )(?<count>\#(number))(?![\d%./]|-\d|,\d)(?:,? (?!\#(otherUnit))[a-z][a-z0-9'/()-]*){0,6}?,? \#(people)\b"#
    for match in matches(pattern, in: text) {
        let range = match.range(withName: "count")
        guard let value = printedNumber( whole.substring(with: range)), plausible(value) else { continue }
        let before = whole.substring(to: range.location)
        let after = whole.substring(from: match.range.upperBound)
        if before.has(#"(?:aged|ages?|over|under|above|below|than|to|least|since|until|day|week|type|stage|grade|groups? of|(?<!, )and) $"#),
           !before.has(#"(?:total|assigned) (?:of|to) $"#) { continue }
        // A bare year: "in 2019 adults were ...".
        if (1900...2099).contains(value), !whole.substring(with: range).contains(",") { continue }
        // One arm's share, or those who left.
        if after.has(#"^ (?:each|per|in each|in the|in (?:both|either)|(?:were )?(?:assigned |allocated |randomi[sz]ed )?to (?:the )?(?:placebo|control)|withdrew|dropped|were (?:excluded|lost|screened|assessed|approached|invited))"#)
            || clause(around: match.range, in: whole).has(#"\b(?:each (?:group|arm)|per (?:group|arm)|withdrew|dropped out|excluded|screen\w+|eligib\w+|lost to|worldwide|million)\b"#) { continue }
        guard text.has(context) else { continue }
        // "32 women and 8 men" is forty people.
        if let other = matches(#"^ and (\#(number)) (?:women|men|males|females|boys|girls)\b"#, in: after).first,
           let more = printedNumber( (after as NSString).substring(with: other.range(at: 1))) { return value + more }
        return value
    }
    // "Healthy adults (n = 46)", when it is the only such count here.
    let counts = matches(#"\bn ?= ?(?<count>\d{1,3}(?:[, ]\d{3})+|\d+)(?![\d%.]| ?/| (?:each|per|in each)\b)"#, in: text)
    guard counts.count == 1, text.has(context), !text.has(#"\b(?:withdrew|dropped|excluded|screen\w+|lost to)\b"#),
          let value = printedNumber( whole.substring(with: counts[0].range(withName: "count"))), plausible(value)
    else { return nil }
    let lead = whole.substring(to: counts[0].range.location)
    guard lead.has(#"\b\#(people)\b[^.;,]{0,60}$"#),
          !lead.has(#"\b(?:group|arm|placebo|control|received|receive|either|assigned to)\b[^.;,]{0,40}$"#) else { return nil }
    return value
}

private func plausible(_ count: Int) -> Bool { (6...200_000).contains(count) }

private func clause(around range: NSRange, in text: NSString) -> String {
    let breaks = CharacterSet(charactersIn: ",;:")
    let before = text.rangeOfCharacter(from: breaks, options: .backwards, range: NSRange(location: 0, length: range.location))
    let after = text.rangeOfCharacter(from: breaks, range: NSRange(location: range.upperBound, length: text.length - range.upperBound))
    let start = before.location == NSNotFound ? 0 : before.upperBound
    let end = after.location == NSNotFound ? text.length : after.location
    return text.substring(with: NSRange(location: start, length: end - start))
}

/// "46", "1,200" or "one hundred and twenty".
func printedNumber(_ text: String) -> Int? {
    if text.first?.isNumber == true { return Int(text.filter(\.isNumber)) }
    let small = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
                 "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
                 "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fourty": 40,
                 "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]
    var total = 0, part = 0
    for word in text.split(whereSeparator: { " -,".contains($0) }) where word != "and" {
        switch word {
        case "hundred": part = max(part, 1) * 100
        case "thousand": total += max(part, 1) * 1000; part = 0
        default:
            guard let next = small[String(word)] else { return nil }
            // "twenty thirty" is two numbers, not one.
            if part % 100 != 0, !(part % 100 >= 20 && part % 10 == 0 && next < 10) { return nil }
            part += next
        }
    }
    return total + part
}

func matches(_ pattern: String, in text: String) -> [NSTextCheckingResult] {
    // Patterns are written here, so a bad one is a mistake tests catch.
    guard let pattern = try? NSRegularExpression(pattern: pattern) else { assertionFailure(pattern); return [] }
    return pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
}
