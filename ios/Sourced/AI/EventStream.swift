import Foundation

/// Reads server-sent events one byte at a time, so it doesn't matter where the
/// network cuts them. `URLSession`'s own `lines` drops the blank lines that
/// mark where one event ends.
struct EventStreamParser {
    private var line: [UInt8] = []
    private var data: [UInt8]?
    private var lastWasReturn = false

    /// The event's data, once the blank line that ends it arrives. An event
    /// still open when the connection drops is never delivered.
    mutating func feed(_ byte: UInt8) -> Data? {
        defer { lastWasReturn = byte == 13 }
        switch byte {
        case 10 where lastWasReturn: return nil
        case 10, 13: return endLine()
        default:
            line.append(byte)
            return nil
        }
    }

    private mutating func endLine() -> Data? {
        defer { line.removeAll(keepingCapacity: true) }
        if line.isEmpty {
            defer { data = nil }
            return data.map { Data($0) }
        }
        let field = Array("data:".utf8)
        guard line.starts(with: field) else { return nil }
        var value = line.dropFirst(field.count)
        if value.first == 32 { value = value.dropFirst() }
        data = data.map { $0 + [10] + value } ?? Array(value)
        return nil
    }
}
