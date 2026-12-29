import AuthenticationServices
import UIKit

/// The browser a sign-in happens in. A protocol so tests can play its part.
@MainActor
protocol SignInBrowser: AnyObject {
    /// `onClose` runs if the reader closes it, or it never opens.
    func open(_ url: URL, onClose: @escaping @MainActor () -> Void)
    func close()
}

/// The system's own sign-in sheet, which shares Safari's logins and which the
/// app can't look inside.
@MainActor
final class SystemBrowser: NSObject, SignInBrowser, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func open(_ url: URL, onClose: @escaping @MainActor () -> Void) {
        // No callback scheme: the reply comes to our listener, not to a URL.
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { _, _ in
            Task { @MainActor in onClose() }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.session = session
        if !session.start() { onClose() }
    }

    func close() {
        session?.cancel()
        session = nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.keyWindow ?? ASPresentationAnchor()
    }
}

/// One trip to the browser and back.
@MainActor
final class ChatGPTSignIn {
    private let session: ChatGPTSession
    private let browser: SignInBrowser
    private let port: UInt16
    private let timeout: Duration
    private var waiting: CheckedContinuation<URLComponents, Error>?
    private var outcome: Result<URLComponents, Error>?

    init(session: ChatGPTSession, browser: SignInBrowser, port: UInt16 = 1455,
         timeout: Duration = .seconds(600)) {
        self.session = session
        self.browser = browser
        self.port = port
        self.timeout = timeout
    }

    /// Signs in to a saved account, or registers a new one.
    func run(_ record: ChatGPTRecord?) async throws -> ChatGPTRecord {
        let hostID: String
        do { hostID = try await session.hostID() } catch { throw SignInError.notSaved }
        let state = SignInAttempt.random()
        let listener = LoopbackListener(path: "/auth/callback", isReply: { reply in
            reply.queryItems?.contains(URLQueryItem(name: "state", value: state)) == true
        }, onCallback: { [weak self] callback in
            Task { @MainActor in self?.settle(.success(callback)) }
        })
        defer { listener.stop() }
        let redirect: URL
        do { redirect = try await listener.start(preferredPort: port) }
        catch { throw SignInError.noListener }

        let attempt = SignInAttempt(hostID: hostID, redirect: redirect, record: record,
                                    issuedClientID: record == nil ? await session.takeUnusedClientID() : nil,
                                    state: state)
        let callback = try await reply(to: attempt.url, keepingOpen: listener)
        // The reader may leave as soon as the browser closes; the code in hand
        // works once, so see it through in a task nobody else can cancel.
        let background = BackgroundTime("Finishing ChatGPT sign-in")
        defer { background.end() }
        do {
            return try await Task { try await session.finish(attempt, callback: callback) }.value
        } catch let error as URLError where error.code != .cancelled {
            throw SignInError.offline
        }
    }

    private func reply(to url: URL, keepingOpen listener: LoopbackListener) async throws -> URLComponents {
        let watch = BackgroundWatch(listener)
        let timer = Task { [timeout] in
            try await Task.sleep(for: timeout)
            settle(.failure(SignInError.timedOut))
        }
        // With no connection, say so rather than leave a blank browser open.
        let check = Task {
            do { try await session.prepare() }
            catch let error as URLError where error.code == .notConnectedToInternet {
                settle(.failure(SignInError.offline))
            }
        }
        defer {
            timer.cancel()
            check.cancel()
            watch.stop()
            browser.close()
        }
        return try await withTaskCancellationHandler {
            browser.open(url) { [weak self] in self?.settle(.failure(SignInError.cancelled)) }
            return try await withCheckedThrowingContinuation { continuation in
                if let outcome { continuation.resume(with: outcome) } else { waiting = continuation }
            }
        } onCancel: {
            Task { @MainActor in self.settle(.failure(SignInError.cancelled)) }
        }
    }

    /// The first thing to happen decides. Closing the browser ourselves also
    /// reports a close, which by then no longer matters.
    private func settle(_ result: Result<URLComponents, Error>) {
        guard outcome == nil else { return }
        outcome = result
        waiting?.resume(with: result)
        waiting = nil
    }
}

/// Keeps the listener answering while the reader is in a password manager or
/// reading a code from a message, and reopens it if iOS closed it meanwhile.
@MainActor
private final class BackgroundWatch {
    private var background: BackgroundTime?
    private var observers: [NSObjectProtocol] = []

    init(_ listener: LoopbackListener) {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                               object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.background = BackgroundTime("ChatGPT sign-in") }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification,
                               object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.background?.end()
                    self?.background = nil
                }
                Task { await listener.reopen() }
            },
        ]
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        background?.end()
    }
}
