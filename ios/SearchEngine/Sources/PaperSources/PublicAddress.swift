import Foundation

/// Whether a link leads out to the internet. PDF links come from other people
/// and can redirect anywhere, including to a router or another device on the
/// reader's network.
func isPublicAddress(_ url: URL) async -> Bool {
    guard ["http", "https"].contains(url.scheme?.lowercased()),
          let host = url.host(percentEncoded: false).nonEmpty else { return false }
    // The lookup blocks, so it gets a thread of its own.
    return await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            let addresses = lookUp(host)
            continuation.resume(returning: !addresses.isEmpty && addresses.allSatisfy(isPublic))
        }
    }
}

/// Every address a name has, as raw bytes: 4 for IPv4, 16 for IPv6.
private func lookUp(_ host: String) -> [[UInt8]] {
    var hints = addrinfo()
    hints.ai_socktype = SOCK_STREAM
    var first: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, nil, &hints, &first) == 0 else { return [] }
    defer { freeaddrinfo(first) }

    return sequence(first: first, next: { $0?.pointee.ai_next }).compactMap { entry in
        guard let entry = entry?.pointee, let address = entry.ai_addr else { return nil }
        switch entry.ai_family {
        case AF_INET:
            return address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) }
            }
        case AF_INET6:
            return address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) }
            }
        default:
            return []
        }
    }
}

func isPublic(_ address: [UInt8]) -> Bool {
    switch address.count {
    case 4: return !reservedIPv4.contains { matches(address, $0.0, bits: $0.1) }
    case 16:
        // An IPv4 address in IPv6 clothing. The second is how a phone on an
        // IPv6-only mobile network reaches every IPv4 site.
        let wrappers: [[UInt8]] = [[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff],
                                   [0, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0]]
        if wrappers.contains(Array(address.prefix(12))) { return isPublic(Array(address.suffix(4))) }
        // Only 2000::/3 is handed out for the internet.
        return matches(address, [0x20], bits: 3)
            && !reservedIPv6.contains { matches(address, $0.0, bits: $0.1) }
    default: return false
    }
}

private let reservedIPv4: [([UInt8], Int)] = [
    ([0], 8), ([10], 8), ([100, 64], 10), ([127], 8), ([169, 254], 16), ([172, 16], 12),
    ([192, 0, 0], 24), ([192, 0, 2], 24), ([192, 168], 16), ([198, 18], 15),
    ([198, 51, 100], 24), ([203, 0, 113], 24), ([224], 3),
]

private let reservedIPv6: [([UInt8], Int)] = [
    ([0x20, 0x01, 0x00], 23), ([0x20, 0x01, 0x0d, 0xb8], 32), ([0x20, 0x02], 16), ([0x3f, 0xff, 0x00], 20),
]

private func matches(_ address: [UInt8], _ prefix: [UInt8], bits: Int) -> Bool {
    (0..<bits).allSatisfy { bit in
        let mask = UInt8(0x80) >> (bit % 8)
        let wanted = bit / 8 < prefix.count ? prefix[bit / 8] : 0
        return address[bit / 8] & mask == wanted & mask
    }
}
