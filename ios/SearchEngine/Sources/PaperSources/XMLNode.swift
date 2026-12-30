import Foundation

/// A small XML tree. Text is kept the way Python's ElementTree keeps it (what
/// comes before the first child, and what follows each element) because the
/// parsing rules here were worked out against that.
final class XMLNode {
    let name: String
    let attributes: [String: String]
    private(set) var children: [XMLNode] = []
    /// Up to the first child element.
    fileprivate(set) var text = ""
    /// After this element, up to the next one.
    fileprivate(set) var tail = ""

    fileprivate init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    fileprivate func add(_ child: XMLNode) { children.append(child) }

    /// Everything inside, in order, so "H<sub>2</sub>O" reads "H2O".
    var allText: String { children.reduce(text) { $0 + $1.allText + $1.tail } }

    /// Everything below this element, in document order.
    var descendants: [XMLNode] { children.flatMap { [$0] + $0.descendants } }

    func children(_ name: String) -> [XMLNode] { children.filter { $0.name == name } }

    /// The first element name may be at any depth; each one after it must be
    /// a direct child of the one before.
    func all(_ path: String...) -> [XMLNode] { all(path) }
    func first(_ path: String...) -> XMLNode? { all(path).first }

    private func all(_ path: [String]) -> [XMLNode] {
        path.dropFirst().reduce(descendants.filter { $0.name == path[0] }) { found, name in
            found.flatMap { $0.children(name) }
        }
    }

    /// The root element.
    static func parse(_ data: Data) throws -> XMLNode {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = builder
        guard parser.parse(), let root = builder.root else { throw PaperSourceError.unreadable }
        return root
    }
}

private final class Builder: NSObject, XMLParserDelegate {
    var root: XMLNode?
    private var open: [XMLNode] = []
    private var lastClosed: XMLNode?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        let node = XMLNode(name: name, attributes: attributes)
        if let parent = open.last { parent.add(node) } else { root = node }
        open.append(node)
        lastClosed = nil
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                qualifiedName: String?) {
        lastClosed = open.popLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        // One run of text arrives in pieces, split at entities.
        if let lastClosed { lastClosed.tail += string } else { open.last?.text += string }
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        self.parser(parser, foundCharacters: String(decoding: block, as: UTF8.self))
    }
}
