import Foundation
import Network

/// A one-request web server on this phone that only this phone can reach. The
/// browser hands the sign-in result back by loading a page from it.
final class LoopbackListener: @unchecked Sendable {
    struct Unavailable: Error {}

    private let path: String
    private let isReply: @Sendable (URLComponents) -> Bool
    private let onCallback: @Sendable (URLComponents) -> Void
    /// Every property below is touched only on this queue.
    private let queue = DispatchQueue(label: "com.sourced.app.sign-in")
    private var listener: NWListener?
    /// Oldest first.
    private var connections: [NWConnection] = []
    private var port: NWEndpoint.Port?
    private var isFinished = false

    private static let maxRequest = 16_384
    private static let maxConnections = 8

    /// Any page or app on this phone can knock, so only what `isReply` accepts
    /// counts as the answer. Everything else is turned away and the wait goes on.
    init(path: String, isReply: @escaping @Sendable (URLComponents) -> Bool = { _ in true },
         onCallback: @escaping @Sendable (URLComponents) -> Void) {
        self.path = path
        self.isReply = isReply
        self.onCallback = onCallback
    }

    /// Opens on the preferred port, or any free one if that is taken.
    func start(preferredPort: UInt16) async throws -> URL {
        let port: UInt16
        do { port = try await open(on: NWEndpoint.Port(rawValue: preferredPort) ?? .any, reuse: false) }
        catch { port = try await open(on: .any, reuse: false) }
        return URL(string: "http://127.0.0.1:\(port)\(path)")!
    }

    /// iOS closes sockets while an app is suspended, for example during a trip
    /// to a password manager. The address is already in the browser, so the
    /// same port has to be opened again.
    func reopen() async {
        // A reply that arrived meanwhile may be waiting in the old socket, so
        // give it a moment to come through first.
        try? await Task.sleep(for: .milliseconds(300))
        let port: NWEndpoint.Port? = await withCheckedContinuation { done in
            queue.async { [self] in
                guard !isFinished else { return done.resume(returning: nil) }
                listener?.cancel()
                listener = nil
                connections.forEach { $0.cancel() }
                connections = []
                done.resume(returning: self.port)
            }
        }
        guard let port else { return }
        for _ in 0..<10 {
            if (try? await open(on: port, reuse: true)) != nil { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func stop() {
        queue.async { [self] in
            // Already answered: let the page finish sending.
            guard !isFinished else { return }
            isFinished = true
            listener?.cancel()
            listener = nil
            connections.forEach { $0.cancel() }
            connections = []
        }
    }

    private func open(on port: NWEndpoint.Port, reuse: Bool) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        parameters.allowLocalEndpointReuse = reuse
        let listener = try NWListener(using: parameters)
        return try await withCheckedThrowingContinuation { done in
            queue.async { [self] in
                guard !isFinished else { return done.resume(throwing: Unavailable()) }
                var isWaiting = true
                listener.newConnectionHandler = { [weak self] in self?.accept($0) }
                listener.stateUpdateHandler = { [weak self] state in
                    guard isWaiting else { return }
                    switch state {
                    case .ready:
                        isWaiting = false
                        guard let self, !self.isFinished, let port = listener.port else {
                            listener.cancel()
                            return done.resume(throwing: Unavailable())
                        }
                        self.listener = listener
                        self.port = port
                        done.resume(returning: port.rawValue)
                    case .failed, .waiting, .cancelled:
                        isWaiting = false
                        listener.cancel()
                        done.resume(throwing: Unavailable())
                    default: break
                    }
                }
                listener.start(queue: queue)
            }
        }
    }

    private func accept(_ connection: NWConnection) {
        guard !isFinished else { return connection.cancel() }
        // Browsers hold spare connections open. The newest is the likeliest to
        // carry the reply, so the oldest makes way for it.
        if connections.count >= Self.maxConnections { connections.removeFirst().cancel() }
        connections.append(connection)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            switch state {
            case .failed, .cancelled: self?.connections.removeAll { $0 === connection }
            default: break
            }
        }
        connection.start(queue: queue)
        read(connection, so: Data())
    }

    private func read(_ connection: NWConnection, so received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.maxRequest) {
            [weak self] data, _, isComplete, error in
            guard let self, !self.isFinished else { return connection.cancel() }
            let received = received + (data ?? Data())
            if received.range(of: Data("\r\n\r\n".utf8)) != nil {
                self.answer(connection, String(decoding: received, as: UTF8.self))
            } else if isComplete || error != nil || received.count >= Self.maxRequest {
                connection.cancel()
            } else {
                self.read(connection, so: received)
            }
        }
    }

    private func answer(_ connection: NWConnection, _ request: String) {
        let line = request.prefix { !$0.isNewline }.split(separator: " ")
        guard line.count == 3, line[0] == "GET",
              let target = URLComponents(string: String(line[1])), target.path == path, isReply(target) else {
            // Browsers also ask for an icon. That isn't the sign-in.
            return send("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                        to: connection)
        }
        isFinished = true
        listener?.cancel()
        listener = nil
        connections.filter { $0 !== connection }.forEach { $0.cancel() }
        let page = Self.page
        send("""
            HTTP/1.1 200 OK\r
            Content-Type: text/html; charset=utf-8\r
            Content-Length: \(page.utf8.count)\r
            Cache-Control: no-store\r
            Referrer-Policy: no-referrer\r
            Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r
            Connection: close\r
            \r
            \(page)
            """, to: connection)
        onCallback(target)
    }

    private func send(_ text: String, to connection: NWConnection) {
        connection.send(content: Data(text.utf8), contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }

    /// Says nothing about success: the app hasn't checked the reply yet.
    private static let page = """
        <!doctype html><html lang="en"><meta charset="utf-8">\
        <meta name="viewport" content="width=device-width,initial-scale=1"><title>Sourced</title>\
        <style>body{margin:0;min-height:100vh;display:grid;place-content:center;text-align:center;\
        padding:24px;box-sizing:border-box;color:#fff;font:17px -apple-system,sans-serif;\
        background:linear-gradient(160deg,#210370,#360a70 55%,#3d266b)}\
        h1{font-size:28px;font-weight:600;letter-spacing:-.025em;margin:0 0 6px}\
        p{margin:0;opacity:.65}</style>\
        <h1>Back to Sourced</h1><p>You can close this page.</p></html>
        """
}
