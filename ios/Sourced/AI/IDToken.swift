import Foundation
import Security

/// OpenAI's published signing keys.
struct KeySet: Decodable, Sendable {
    struct Key: Decodable, Sendable {
        let kty: String
        var kid: String?
        var use: String?
        var n: String?
        var e: String?
    }
    let keys: [Key]
}

/// Who signed in, taken from an ID token only after every check has passed.
struct IDToken: Equatable, Sendable {
    let subject: String
    let email: String?

    enum Rejection: Error, Equatable {
        case malformed, unknownKey, badSignature, wrongIssuer, wrongAudience, expired, wrongNonce
    }

    init(validating token: String, keys: KeySet, clientID: String, nonce: String,
         now: Date = .now) throws {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let head = Data(base64URL: String(parts[0])),
              let body = Data(base64URL: String(parts[1])),
              let signature = Data(base64URL: String(parts[2])),
              let header = try? JSONDecoder().decode(Header.self, from: head),
              // Fixed here, never taken from the token: a token must not get
              // to choose how it is checked.
              header.alg == "RS256" else { throw Rejection.malformed }

        let candidates = keys.keys.filter {
            $0.kty == "RSA" && ($0.use ?? "sig") == "sig" && (header.kid == nil || $0.kid == header.kid)
        }
        guard !candidates.isEmpty else { throw Rejection.unknownKey }
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        guard candidates.contains(where: { $0.verifies(signature, of: signed) }) else {
            throw Rejection.badSignature
        }

        guard let claims = try? JSONDecoder().decode(Claims.self, from: body) else {
            throw Rejection.malformed
        }
        guard claims.iss == ChatGPT.issuer else { throw Rejection.wrongIssuer }
        guard claims.aud.contains(clientID),
              claims.aud.count == 1 || claims.azp == clientID else { throw Rejection.wrongAudience }
        // A minute's grace, for a phone clock that runs slightly fast.
        guard Date(timeIntervalSince1970: claims.exp) > now.addingTimeInterval(-60) else {
            throw Rejection.expired
        }
        guard claims.nonce == nonce else { throw Rejection.wrongNonce }
        guard !claims.sub.isEmpty else { throw Rejection.malformed }
        subject = claims.sub
        email = claims.email
    }

    private struct Header: Decodable {
        let alg: String
        var kid: String?
    }

    private struct Claims: Decodable {
        let iss: String
        let sub: String
        let aud: [String]
        let exp: Double
        let azp: String?
        let nonce: String?
        let email: String?

        enum CodingKeys: String, CodingKey { case iss, sub, aud, exp, azp, nonce, email }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            iss = try c.decode(String.self, forKey: .iss)
            sub = try c.decode(String.self, forKey: .sub)
            exp = try c.decode(Double.self, forKey: .exp)
            // One audience may be written as plain text rather than a list.
            aud = try (try? c.decode([String].self, forKey: .aud)) ?? [c.decode(String.self, forKey: .aud)]
            azp = try c.decodeIfPresent(String.self, forKey: .azp)
            nonce = try c.decodeIfPresent(String.self, forKey: .nonce)
            email = try c.decodeIfPresent(String.self, forKey: .email)
        }
    }
}

private extension KeySet.Key {
    func verifies(_ signature: Data, of message: Data) -> Bool {
        guard let n, let e, let modulus = Data(base64URL: n), let exponent = Data(base64URL: e)
        else { return false }
        let der = Self.tagged(0x30, Self.integer(modulus) + Self.integer(exponent))
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                           kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let key = SecKeyCreateWithData(der as CFData, attributes as CFDictionary, nil),
              SecKeyGetBlockSize(key) >= 256 else { return false }
        return SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                                     message as CFData, signature as CFData, nil)
    }

    /// The Security framework wants a key in DER, where JWKS gives bare numbers.
    static func integer(_ value: Data) -> Data {
        let digits = Data(value.drop { $0 == 0 })
        // A leading high bit would read as a minus sign.
        return tagged(0x02, (digits.first ?? 0) >= 0x80 ? Data([0]) + digits : digits)
    }

    static func tagged(_ tag: UInt8, _ content: Data) -> Data {
        var length = Data()
        if content.count < 0x80 {
            length.append(UInt8(content.count))
        } else {
            var count = content.count
            var digits = Data()
            while count > 0 { digits.insert(UInt8(count & 0xff), at: 0); count >>= 8 }
            length.append(0x80 | UInt8(digits.count))
            length += digits
        }
        return Data([tag]) + length + content
    }
}
