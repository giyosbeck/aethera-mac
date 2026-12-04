import AppKit
import CryptoKit
import Foundation
import Network

/// "Sign in with Google" for Gmail (owner 2026-11-13: "users don't need so much to configure — they can give just
/// their Google account"). OAuth 2.0 for installed apps: Google's page in the default browser (it refuses embedded web
/// views), a one-shot loopback redirect on 127.0.0.1, PKCE. Scope https://mail.google.com/ = IMAP/SMTP via XOAUTH2.
/// The client ID is the developer's (built in from `credentials`); users only pick their account.
enum GoogleAuth {
    enum Failure: Error, Equatable { case noClient, cancelled, denied, exchange, notSignedIn }

    static let scope = "https://mail.google.com/ email"
    static let refreshKey = "google.refresh_token"

    nonisolated static var client: (id: String, secret: String)? {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let id = info["AetheraGoogleClientID"] as? String, !id.isEmpty else { return nil }
        return (id, info["AetheraGoogleClientSecret"] as? String ?? "")
    }

    private struct Token: Sendable { let email: String; let value: String; let expires: Date }
    private nonisolated(unsafe) static var token: Token?
    private static let lock = NSLock()

    /// Opens Google's sign-in and waits for the answer (3 minutes at most). Returns the account's address.
    static func signIn() async throws -> String {
        guard let client else { throw Failure.noClient }
        let (verifier, challenge) = pkce()
        let state = UUID().uuidString
        let server = LoopbackServer()
        let port = try await server.start()
        let redirect = "http://127.0.0.1:\(port)"
        guard let url = authURL(clientID: client.id, redirect: redirect, challenge: challenge, state: state) else {
            throw Failure.exchange
        }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
        let query = try await server.waitForRedirect(timeout: 180)
        guard query["state"] == state else { throw Failure.denied }
        guard let code = query["code"] else { throw query["error"] == "access_denied" ? Failure.denied : Failure.cancelled }
        let json = try await post([
            "code": code, "client_id": client.id, "client_secret": client.secret, "redirect_uri": redirect,
            "grant_type": "authorization_code", "code_verifier": verifier,
        ])
        guard let access = json["access_token"] as? String, let refresh = json["refresh_token"] as? String,
              let email = (json["id_token"] as? String).flatMap(emailInIDToken) else { throw Failure.exchange }
        await Task.detached { SecretStore.set(refreshKey, refresh) }.value
        remember(Token(email: email, value: access, expires: .now.addingTimeInterval((json["expires_in"] as? Double ?? 3600) - 60)))
        return email
    }

    /// A valid access token for `email`, refreshed with the stored refresh token when it is about to expire.
    static func accessToken(for email: String) async throws -> String {
        if let t = current(), t.email == email, t.expires > .now { return t.value }
        guard let client else { throw Failure.noClient }
        guard let refresh = await Task.detached(operation: { SecretStore.get(refreshKey) }).value else { throw Failure.notSignedIn }
        let json = try await post(["client_id": client.id, "client_secret": client.secret, "refresh_token": refresh,
                                   "grant_type": "refresh_token"])
        guard let access = json["access_token"] as? String else { throw Failure.notSignedIn }
        remember(Token(email: email, value: access, expires: .now.addingTimeInterval((json["expires_in"] as? Double ?? 3600) - 60)))
        return access
    }

    static func signOut() {
        lock.withLock { token = nil }
        Task.detached { SecretStore.set(refreshKey, nil) }
    }

    // MARK: - Pieces (pure, tested)

    /// SASL XOAUTH2 for IMAP AUTHENTICATE and SMTP AUTH.
    nonisolated static func xoauth2(email: String, token: String) -> String {
        Data("user=\(email)\u{1}auth=Bearer \(token)\u{1}\u{1}".utf8).base64EncodedString()
    }

    nonisolated static func pkce() -> (verifier: String, challenge: String) {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = base64URL(Data(bytes))
        return (verifier, base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))))
    }

    nonisolated static func authURL(clientID: String, redirect: String, challenge: String, state: String) -> URL? {
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")
        c?.queryItems = [
            .init(name: "client_id", value: clientID), .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"), .init(name: "scope", value: scope),
            .init(name: "code_challenge", value: challenge), .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state), .init(name: "access_type", value: "offline"), .init(name: "prompt", value: "consent"),
        ]
        return c?.url
    }

    /// The `email` claim of Google's ID token (signature not needed: it came straight from Google over TLS).
    nonisolated static func emailInIDToken(_ jwt: String) -> String? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
        guard let data = Data(base64Encoded: b64),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return claims["email"] as? String
    }

    nonisolated static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func current() -> Token? { lock.withLock { token } }
    private static func remember(_ t: Token) { lock.withLock { token = t } }

    private static func post(_ form: [String: String]) async throws -> [String: Any] {
        guard let url = URL(string: "https://oauth2.googleapis.com/token") else { throw Failure.exchange }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = Data(form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&").utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.exchange }
        return json
    }
}

/// One redirect, then gone: listens on 127.0.0.1 (never the network), answers a small page, hands back the query.
final class LoopbackServer: @unchecked Sendable {
    private var listener: NWListener?
    private var waiter: CheckedContinuation<[String: String], Error>?
    private let lock = NSLock()

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let l = try NWListener(using: params)
        listener = l
        l.newConnectionHandler = { [weak self] c in self?.handle(c) }
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<UInt16, Error>) in
            let once = OnceFlag()
            l.stateUpdateHandler = { state in
                switch state {
                case .ready: if let p = l.port?.rawValue, once.first() { c.resume(returning: p) }
                case .failed(let e): if once.first() { c.resume(throwing: e) }
                default: break
                }
            }
            l.start(queue: .global(qos: .userInitiated))
        }
    }

    func waitForRedirect(timeout: Double) async throws -> [String: String] {
        defer { listener?.cancel() }
        return try await withCheckedThrowingContinuation { c in
            lock.withLock { waiter = c }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.finish(.failure(GoogleAuth.Failure.cancelled))
            }
        }
    }

    private func handle(_ c: NWConnection) {
        c.start(queue: .global(qos: .userInitiated))
        c.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, _, _ in
            let request = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let target = request.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let items = URLComponents(string: "http://127.0.0.1" + target)?.queryItems ?? []
            let query = Dictionary(items.compactMap { i in i.value.map { (i.name, $0) } }, uniquingKeysWith: { a, _ in a })
            guard query["code"] != nil || query["error"] != nil else { c.cancel(); return }  // e.g. /favicon.ico
            let page = "<html><body style=\"font-family:-apple-system;padding:40px\"><h2>Aethera is connected to Gmail.</h2>"
                + "<p>You can close this tab.</p></body></html>"
            let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\n"
                + "Connection: close\r\n\r\n" + page
            c.send(content: Data(reply.utf8), completion: .contentProcessed { _ in c.cancel() })
            self?.finish(.success(query))
        }
    }

    private func finish(_ result: Result<[String: String], Error>) {
        let w: CheckedContinuation<[String: String], Error>? = lock.withLock {
            let w = waiter
            waiter = nil
            return w
        }
        w?.resume(with: result)
    }

}

/// True exactly once (a continuation must be resumed once).
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    func first() -> Bool { lock.withLock { defer { used = true }; return !used } }
}
