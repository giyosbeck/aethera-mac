import Foundation

/// Gmail without the browser (owner 2026-11-13: "for Gmail do direct connection"): IMAP to read and search, SMTP to
/// send, with a Google app password. The address lives in UserDefaults, the app password in the one Keychain item.
/// Faster than the Gmail page (well under a second vs 3–12 s) and not broken by Gmail's page changes.
enum GmailDirect {
    static let userKey = "gmail.user"
    static let passwordKey = "gmail.app_password"
    /// "google" = signed in with Google (OAuth); otherwise the app password.
    static let methodKey = "gmail.method"

    @MainActor static var user: String? { UserDefaults.standard.string(forKey: userKey) }
    @MainActor static var isSetUp: Bool { user != nil }

    /// Logs in once to check; on success keeps the address and the app password. nil = connected, else why not.
    static func connect(user: String, password: String) async -> String? {
        let u = user.trimmingCharacters(in: .whitespaces), p = password.replacingOccurrences(of: " ", with: "")
        guard u.contains("@"), p.count >= 16 else { return String(localized: "Enter your Gmail address and the 16-letter app password.") }
        let imap = IMAPClient()
        do { try await imap.login(.password(email: u, password: p)) } catch {
            await imap.logout()
            return String(localized: "Gmail didn't accept that. Check the address and create a new app password.")
        }
        await imap.logout()
        await Task.detached { SecretStore.set(passwordKey, p) }.value
        await MainActor.run {
            UserDefaults.standard.set(u, forKey: userKey)
            UserDefaults.standard.set("password", forKey: methodKey)
        }
        return nil
    }

    /// "Sign in with Google": the account picker in the browser, then Gmail is connected. nil = done, else why not.
    static func signInWithGoogle() async -> String? {
        do {
            let email = try await GoogleAuth.signIn()
            await MainActor.run {
                UserDefaults.standard.set(email, forKey: userKey)
                UserDefaults.standard.set("google", forKey: methodKey)
            }
            return nil
        } catch GoogleAuth.Failure.noClient {
            return String(localized: "Google sign-in isn't set up in this build yet (the developer's Google client ID is missing).")
        } catch GoogleAuth.Failure.denied {
            return String(localized: "Google sign-in was cancelled.")
        } catch {
            return String(localized: "Google sign-in didn't finish. Try again.")
        }
    }

    static var googleAvailable: Bool { GoogleAuth.client != nil }

    @MainActor static func disconnect() {
        UserDefaults.standard.removeObject(forKey: userKey)
        UserDefaults.standard.removeObject(forKey: methodKey)
        GoogleAuth.signOut()
        Task.detached { SecretStore.set(passwordKey, nil) }
    }

    /// The newest mails, as facts for the answer model (sender, subject, unread, the start of the text).
    static func latest(_ count: Int = 3) async -> String {
        await withSession { imap in
            let mails = try await imap.latest(count)
            return mails.isEmpty ? "The Gmail inbox is empty." : "Newest in Gmail: " + facts(mails)
        }
    }

    static func search(_ query: String, count: Int = 3) async -> String {
        await withSession { imap in
            let mails = try await imap.search(query, count: count)
            return mails.isEmpty ? "Nothing in Gmail matches \"\(query)\"." : "In Gmail for \"\(query)\": " + facts(mails)
        }
    }

    /// The person's address from the owner's own mail ("email Anvar" — Mac Contacts are empty): newest from:/to:.
    static func address(of person: String) async -> (name: String, address: String)? {
        guard let auth = await auth() else { return nil }
        let imap = IMAPClient()
        defer { Task { await imap.logout() } }
        guard (try? await imap.login(auth)) != nil else { return nil }
        for q in ["from:\(person)", "to:\(person)"] {
            if let m = try? await imap.search(q, count: 1).first, !m.address.isEmpty, m.address.lowercased() != auth.email.lowercased() {
                return (m.from.isEmpty ? person : m.from, m.address)
            }
        }
        return nil
    }

    static func send(to: String, text: String) async -> String {
        guard let auth = await auth() else { return "Gmail isn't connected; nothing was sent." }
        let subject = String(text.split(whereSeparator: { ".!?\n".contains($0) }).first ?? Substring(text)).prefix(60)
        do {
            try await SMTPClient.send(auth: auth, to: to, subject: String(subject), body: text)
            return "Sent the email to \(to)."
        } catch {
            return "Gmail didn't send the email to \(to)."
        }
    }

    /// For the window's Mail page: the newest mails, or a search. nil = not connected / unreachable.
    static func mails(search query: String? = nil, count: Int = 15) async -> [IMAPClient.Mail]? {
        guard let auth = await auth() else { return nil }
        let imap = IMAPClient()
        defer { Task { await imap.logout() } }
        guard (try? await imap.login(auth)) != nil else { return nil }
        if let query, !query.isEmpty { return try? await imap.search(query, count: count) }
        return try? await imap.latest(count)
    }

    /// Unread mail in the inbox: how many, and who the newest three are from — for the briefing (no text).
    static func unread() async -> (count: Int, from: [String])? {
        guard let auth = await auth() else { return nil }
        let imap = IMAPClient()
        defer { Task { await imap.logout() } }
        let query = "in:inbox is:unread"
        guard (try? await imap.login(auth)) != nil, let n = try? await imap.count(query) else { return nil }
        let newest = n > 0 ? ((try? await imap.search(query, count: 3)) ?? []) : []
        var from: [String] = []
        for m in newest {
            let name = m.from.replacingOccurrences(of: #"\s*<[^>]*>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            if !name.isEmpty, !from.contains(name) { from.append(name) }
        }
        return (n, from)
    }

    nonisolated static func facts(_ mails: [IMAPClient.Mail]) -> String {
        mails.map { m in
            let preview = m.text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).prefix(280)
            return "\(m.from) — \(m.subject)\(m.unread ? " (unread)" : "")" + (preview.isEmpty ? "" : ": \(preview)")
        }.joined(separator: "; ") + "."
    }

    private static func auth() async -> MailAuth? {
        guard let (user, method) = await MainActor.run(body: {
            Self.user.map { ($0, UserDefaults.standard.string(forKey: methodKey) ?? "password") }
        }) else { return nil }
        if method == "google" {
            guard let token = try? await GoogleAuth.accessToken(for: user) else { return nil }
            return .google(email: user, token: token)
        }
        guard let password = await Task.detached(operation: { SecretStore.get(passwordKey) }).value else { return nil }
        return .password(email: user, password: password)
    }

    private static func withSession(_ work: (IMAPClient) async throws -> String) async -> String {
        guard let auth = await auth() else { return "Gmail isn't connected yet (Aethera window → Mail)." }
        let imap = IMAPClient()
        do {
            try await imap.login(auth)
            let out = try await work(imap)
            await imap.logout()
            return out
        } catch {
            await imap.logout()
            return "Couldn't reach Gmail right now."
        }
    }
}
