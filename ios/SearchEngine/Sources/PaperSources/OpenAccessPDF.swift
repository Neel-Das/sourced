import Foundation
import PDFKit

/// Reads an open-access PDF, for papers Europe PMC has no copy of.
///
/// Requests go out as themselves. A publisher that refuses an automated request
/// has refused it, and the reader gets the abstract. In practice the large
/// publishers mostly refuse and small open journals don't.
struct OpenAccessPDF {
    /// Bigger than this is usually a supplement or a whole issue.
    static let largestFile = 12 * 1024 * 1024
    /// Longer than this is a book or a thesis.
    static let mostPages = 60
    static let mostRedirects = 5

    let http: HTTPClient
    var largestFile = Self.largestFile
    var isPublic: @Sendable (URL) async -> Bool = isPublicAddress

    func fullText(at address: String, limit: Int) async throws -> String? {
        guard let url = URL(string: address), let data = try await download(url) else { return nil }
        // No headings, no text: the whole paper would include its introduction
        // and references, which are other people's findings.
        return await assemble(Self.sections(in: Self.text(of: data)), limit: limit).nonEmpty
    }

    /// Follows redirects by hand, to check where each one leads.
    func download(_ start: URL) async throws -> Data? {
        var url = start
        for _ in 0...Self.mostRedirects {
            guard await isPublic(url) else { return nil }
            let request = URLRequest(url: url, timeoutInterval: http.timeout)
            let (bytes, answer) = try await http.session.bytes(for: request, delegate: StayPut())
            defer { bytes.task.cancel() }
            guard let response = answer as? HTTPURLResponse else { return nil }

            if [301, 302, 303, 307, 308].contains(response.statusCode),
               let location = response.value(forHTTPHeaderField: "Location") {
                guard let next = URL(string: location, relativeTo: url)?.absoluteURL else { return nil }
                url = next
                continue
            }
            guard response.statusCode == 200, response.expectedContentLength <= Int64(largestFile)
            else { return nil }

            var data = Data()
            data.reserveCapacity(max(0, Int(response.expectedContentLength)))
            for try await byte in bytes {
                data.append(byte)
                // The size sent ahead can be missing or wrong.
                if data.count > largestFile { return nil }
            }
            let type = response.value(forHTTPHeaderField: "Content-Type") ?? ""
            return Self.looksLikePDF(data, type: type) ? data : nil
        }
        return nil
    }

    /// Publishers often answer with a "just a moment" page at a .pdf address,
    /// and that page is not the paper.
    static func looksLikePDF(_ data: Data, type: String) -> Bool {
        let start = data.prefix(64).drop { [0x20, 0x09, 0x0a, 0x0b, 0x0c, 0x0d].contains($0) }
        return start.starts(with: Array("%PDF".utf8)) && !type.lowercased().contains("html")
    }

    // MARK: Text

    /// One PDF at a time, on a thread nothing else is waiting for: a long
    /// paper takes seconds.
    private static let queue = DispatchQueue(label: "sourced.pdf", qos: .userInitiated)

    static func text(of data: Data) async -> String {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: extractText(data)) }
        }
    }

    private static func extractText(_ data: Data) -> String {
        guard let document = PDFDocument(data: data), !document.isEncrypted else { return "" }
        return (0..<min(document.pageCount, mostPages)).map { index in
            // Pages hold on to a lot of memory until they are let go.
            autoreleasepool { document.page(at: index).map(readingOrder) ?? "" }
        }.joined(separator: "\n")
    }

    /// A page's text. PDFKit gives two headings that sit side by side one after
    /// the other, then both their columns, so the conclusion would be taken for
    /// the acknowledgments next to it. Those columns are put under their own.
    private static func readingOrder(_ page: PDFPage) -> String {
        guard let text = page.string else { return "" }
        let source = text as NSString
        let lines = lineRanges(of: source)
        func box(_ line: NSRange) -> CGRect { page.selection(for: line)?.bounds(for: page) ?? .null }

        let isHeading = lines.map { !matches(heading, source.substring(with: $0)).isEmpty }
        for index in lines.indices.dropLast() where isHeading[index] && isHeading[index + 1] {
            let pair = [lines[index], lines[index + 1]].sorted { box($0).minX < box($1).minX }
            let left = box(pair[0]), right = box(pair[1])
            // Level with each other, and further apart than two words.
            guard right.minX - left.maxX > 20, left.minY < right.maxY, right.minY < left.maxY
            else { continue }

            let gap = (left.maxX + right.minX) / 2
            // Down to the first line that runs across both columns.
            let columns = lines[(index + 2)...].prefix { box($0).minX > gap || box($0).maxX < right.minX }
            let ordered = lines[..<index] + [pair[0]] + columns.filter { box($0).minX <= gap }
                + [pair[1]] + columns.filter { box($0).minX > gap } + lines[columns.endIndex...]
            return ordered.map { source.substring(with: $0).trimmed }.joined(separator: "\n")
        }
        return text
    }

    /// Each line, with two headings PDFKit ran together counted as two.
    private static func lineRanges(of source: NSString) -> [NSRange] {
        var lines: [NSRange] = []
        var start = 0
        while start < source.length {
            let line = source.lineRange(for: NSRange(location: start, length: 0))
            if let pair = matches(twoHeadings, source.substring(with: line)).first {
                lines += [1, 2].map { group in
                    NSRange(location: start + pair.range(at: group).location, length: pair.range(at: group).length)
                }
            } else {
                lines.append(line)
            }
            start = NSMaxRange(line)
        }
        return lines
    }

    private static let number = #"(?:\d+(?:\.\d+)*[.)]?[ \t]*)?"#
    private static let name = #"(?:abstract|introduction|background|methods?|materials?(?:[ \t]and[ \t]methods?)?"#
        + #"|results?(?:[ \t]and[ \t]discussion)?|discussions?|conclusions?|limitations?"#
        + #"|acknowledge?ments?|references|bibliography|funding"#
        + #"|conflicts?[ \t]of[ \t]interest|competing[ \t]interests?)"#

    /// A heading is a short line of its own naming a section, perhaps numbered.
    /// It must be the whole line, or a sentence about "our results" would count.
    private static let heading = lineRegex(#"\#(number)(\#(name))[ \t]*:?"#)
    private static let twoHeadings = lineRegex(#"(\#(number)\#(name):?)[ \t]+(\#(number)\#(name):?)"#)

    private static func lineRegex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: #"^[ \t]*"# + pattern + #"[ \t]*$"#,
                                 options: [.caseInsensitive, .anchorsMatchLines, .useUnixLineSeparators])
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> [NSTextCheckingResult] {
        regex.matches(in: text, range: NSRange(location: 0, length: text.utf16.count))
    }

    static func sections(in text: String) -> [PaperSection] {
        let source = text as NSString
        let marks = matches(heading, text)
        return marks.enumerated().compactMap { index, mark in
            let title = source.substring(with: mark.range(at: 1)).trimmed
            guard let rank = sectionRank(title) else { return nil }
            let start = NSMaxRange(mark.range)
            let end = index + 1 < marks.count ? marks[index + 1].range.location : source.length
            let body = dehyphenated(source.substring(with: NSRange(location: start, length: end - start))).collapsed
            // Shorter is usually a running header or a table of contents.
            return body.length > 120 ? PaperSection(rank: rank, title: title, text: body) : nil
        }
    }
}

/// Hands redirects back instead of following them.
private final class StayPut: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}
