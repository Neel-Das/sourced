import Foundation
import UIKit

/// The ChatGPT sign-in: exchanges, checks, stores, renews and revokes tokens.
///
/// An actor because refresh tokens work once. Two requests renewing at the same
/// time would use the same token twice, which OpenAI treats as theft and
/// answers by ending the session.
actor ChatGPTSession {
    private let store: CredentialStore
    private let http: ProviderHTTP
    private var refreshing: Task<ChatGPTRecord, Error>?
    /// Issued to a new registration that then failed. The next try uses it, so
    /// the app isn't registered twice.
    private var unusedClientID: String?
    private var isSigningOut = false
    /// Renewed, but the Keychain wouldn't take it. The stored refresh token is
    /// spent by then, so this copy is used until it can be saved.
    private var unsaved: ChatGPTRecord?
    private var configured: Configuration?

    init(store: CredentialStore, http: ProviderHTTP) {
        self.store = store
        self.http = http
    }

    // MARK: Records

    static func records(in store: CredentialStore) -> [ChatGPTRecord] {
        store.read(.chatGPT).flatMap { try? JSONDecoder().decode([ChatGPTRecord].self, from: $0) } ?? []
    }

    private var active: ChatGPTRecord? {
        if let unsaved { try? save(unsaved) }
        return unsaved ?? Self.records(in: store).first { $0.tokens != nil }
    }

    /// Replaces this account's record and leaves every other one alone.
    private func save(_ record: ChatGPTRecord) throws {
        let others = Self.records(in: store).filter { $0.clientID != record.clientID }
        try store.write(JSONEncoder().encode([record] + others), to: .chatGPT)
        unsaved = nil
    }

    func hostID() throws -> String {
        if let saved = store.read(.hostID) { return String(decoding: saved, as: UTF8.self) }
        let id = "urn:uuid:" + UUID().uuidString.lowercased()
        // Without a saved ID the next sign-in would look like another phone.
        try store.write(Data(id.utf8), to: .hostID)
        return id
    }

    // MARK: Signing in

    /// Good for one try. It may belong to an account the reader has since
    /// turned away from, and holding on to it would shut out every other.
    func takeUnusedClientID() -> String? {
        defer { unusedClientID = nil }
        return unusedClientID
    }

    /// Turns a checked callback into a stored account.
    func finish(_ attempt: SignInAttempt, callback: URLComponents) async throws -> ChatGPTRecord {
        let (code, clientID) = try attempt.accept(callback)
        if attempt.record == nil, attempt.issuedClientID == nil { unusedClientID = clientID }

        async let keys = keySet()
        let reply: TokenReply
        do {
            reply = try await token([
                ("grant_type", "authorization_code"), ("client_id", clientID), ("code", code),
                ("code_verifier", attempt.verifier),
                ("redirect_uri", attempt.redirect.absoluteString), ("resource", ChatGPT.resource),
            ])
        } catch is HTTPProblem { throw SignInError.refused }

        let idToken: String
        let person: IDToken
        do {
            guard let given = reply.id_token else { throw SignInError.invalidReply }
            idToken = given
            person = try IDToken(validating: given, keys: try await keys,
                                 clientID: clientID, nonce: attempt.nonce)
        } catch {
            await discard(reply, clientID: clientID)
            switch error {
            case is IDToken.Rejection: throw SignInError.invalidReply
            case is HTTPProblem, is DecodingError: throw SignInError.refused
            default: throw error
            }
        }

        if let known = attempt.record, known.subject != person.subject {
            await discard(reply, clientID: clientID)
            throw SignInError.differentAccount
        }

        var record = ChatGPTRecord(clientID: clientID, issuer: ChatGPT.issuer, subject: person.subject,
                                   email: person.email, idToken: idToken)
        let tokens = reply.tokens(replacing: nil)
        let allowed = tokens.scopes.contains(ChatGPT.planScope)
        if allowed { record.tokens = tokens } else { record.needsConsent = true }
        do { try save(record) } catch {
            await discard(reply, clientID: clientID)
            throw SignInError.notSaved
        }
        unusedClientID = nil
        guard allowed else {
            await discard(reply, clientID: clientID)
            throw SignInError.planUseOff
        }
        return record
    }

    /// Ends a session we were given but aren't going to use.
    private func discard(_ reply: TokenReply, clientID: String) async {
        if let refresh = reply.refresh_token { _ = try? await revoke(refresh, clientID: clientID) }
    }

    // MARK: Using it

    /// A token that will outlast the request about to use it. Pass the one that
    /// was just refused to insist on a different one.
    func accessToken(replacing refused: String? = nil) async throws -> String {
        guard !isSigningOut, let record = active, let tokens = record.tokens else {
            throw AIFailure(provider: .chatGPT, reason: .disconnected)
        }
        let isFresh = tokens.expiresAt.timeIntervalSinceNow > 300
        if isFresh, tokens.access != refused { return tokens.access }
        do {
            let renewed = try await refresh(record)
            return renewed.tokens?.access ?? tokens.access
        } catch let error as AIFailure {
            throw error
        } catch where !error.isCancellation && tokens.access != refused && tokens.expiresAt > .now {
            // Couldn't renew early, but this one still has a few minutes left.
            return tokens.access
        }
    }

    private func refresh(_ record: ChatGPTRecord) async throws -> ChatGPTRecord {
        if let refreshing { return try await refreshing.value }
        // Its own task: the new token has to be saved even if whoever asked for
        // it has since closed the page.
        let task = Task { try await renew(record) }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func renew(_ record: ChatGPTRecord) async throws -> ChatGPTRecord {
        let background = await BackgroundTime("Renewing ChatGPT sign-in")
        defer { Task { await background.end() } }
        guard let old = record.tokens, let refresh = old.refresh else {
            try endSession(record)
            throw AIFailure(provider: .chatGPT, reason: .disconnected)
        }
        var record = record
        do {
            let reply = try await token([
                ("grant_type", "refresh_token"), ("client_id", record.clientID),
                ("refresh_token", refresh), ("resource", ChatGPT.resource),
            ])
            record.tokens = reply.tokens(replacing: old)
        } catch let problem as HTTPProblem {
            guard Self.unusable.contains(problem.code ?? "") else { throw problem }
            try endSession(record)
            throw AIFailure(provider: .chatGPT, reason: .disconnected)
        }
        guard record.tokens?.scopes.contains(ChatGPT.planScope) == true else {
            record.needsConsent = true
            try endSession(record)
            throw AIFailure(provider: .chatGPT, reason: .disconnected)
        }
        do { try save(record) } catch { unsaved = record }
        return record
    }

    /// Codes that mean the refresh token is finished, not that something
    /// between here and OpenAI is having a bad day.
    private static let unusable: Set<String> = [
        "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
        "refresh_token_invalidated", "refresh_token_reused",
    ]

    private func endSession(_ record: ChatGPTRecord) throws {
        var record = record
        record.tokens = nil
        unsaved = nil
        try save(record)
    }

    // MARK: Signing out

    /// Forgets the tokens, then ends the session with OpenAI. In that order, so
    /// closing the app half way can't leave them on the phone. False if OpenAI
    /// couldn't be told.
    func signOut() async -> Bool {
        // Nothing may renew the session while it is being ended.
        isSigningOut = true
        defer { isSigningOut = false }
        guard var record = active else { return true }
        let background = await BackgroundTime("Disconnecting ChatGPT")
        defer { Task { await background.end() } }
        forget(record)
        // One being renewed right now is saved again when it arrives.
        if let refreshing {
            if let renewed = try? await refreshing.value { record = renewed }
            forget(record)
        }
        var isConfirmed = record.tokens?.refresh == nil
        if let refresh = record.tokens?.refresh {
            for wait in [0, 0.5, 1.5] where !isConfirmed {
                try? await Task.sleep(for: .seconds(wait))
                do {
                    try await revoke(refresh, clientID: record.clientID)
                    isConfirmed = true
                } catch let problem as HTTPProblem where problem.status < 500 { break
                } catch { continue }
            }
        }
        return isConfirmed
    }

    private func forget(_ record: ChatGPTRecord) {
        var record = record
        record.idToken = nil
        // If the record can't be rewritten, losing the registration is better
        // than keeping a token the reader asked us to drop.
        do { try endSession(record) } catch { store.delete(.chatGPT) }
    }

    private func revoke(_ refresh: String, clientID: String) async throws {
        let endpoint = try await configuration().revocation_endpoint
        guard let url = Self.trusted(endpoint) else { throw HTTPProblem(status: -1) }
        _ = try await http.data(for: ProviderHTTP.form(url, [
            ("token", refresh), ("token_type_hint", "refresh_token"), ("client_id", clientID),
        ]))
    }

    // MARK: OpenAI's endpoints

    private struct TokenReply: Decodable {
        let access_token: String
        var refresh_token: String?
        var id_token: String?
        var token_type: String?
        var expires_in: Double?
        var scope: String?

        func tokens(replacing old: ChatGPTRecord.Tokens?) -> ChatGPTRecord.Tokens {
            .init(access: access_token, refresh: refresh_token ?? old?.refresh,
                  type: token_type ?? "Bearer",
                  // Left out of a renewal, the permissions haven't changed.
                  scopes: scope.map { $0.split(separator: " ").map(String.init) } ?? old?.scopes ?? [],
                  savedAt: .now, expiresAt: .now.addingTimeInterval(expires_in ?? 3600))
        }
    }

    private struct Configuration: Decodable {
        let jwks_uri: String
        let revocation_endpoint: String
    }

    private func token(_ fields: [(String, String)]) async throws -> TokenReply {
        let data = try await http.data(for: ProviderHTTP.form(ChatGPT.token, fields))
        do { return try JSONDecoder().decode(TokenReply.self, from: data) }
        catch { throw HTTPProblem(status: 200, code: "unreadable") }
    }

    /// Looks up OpenAI's endpoints ahead of needing them. Doubles as a check
    /// that there is a connection at all.
    func prepare() async throws { _ = try await configuration() }

    private func configuration() async throws -> Configuration {
        if let configured { return configured }
        let request = URLRequest(url: ChatGPT.discovery, timeoutInterval: 20)
        let found = try JSONDecoder().decode(Configuration.self, from: await http.data(for: request))
        configured = found
        return found
    }

    private func keySet() async throws -> KeySet {
        guard let url = Self.trusted(try await configuration().jwks_uri) else {
            throw HTTPProblem(status: -1)
        }
        return try JSONDecoder().decode(
            KeySet.self, from: await http.data(for: URLRequest(url: url, timeoutInterval: 20)))
    }

    /// Tokens and trust only ever go to OpenAI over HTTPS, whatever a reply says.
    private static func trusted(_ address: String) -> URL? {
        guard let url = URL(string: address), url.scheme == "https", let host = url.host(),
              host == "openai.com" || host.hasSuffix(".openai.com") else { return nil }
        return url
    }
}

/// A little time to finish after the reader leaves the app.
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
