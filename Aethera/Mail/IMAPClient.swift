import Foundation

/// How Aethera logs in to Gmail: Google sign-in (OAuth token, XOAUTH2) or an app password.
enum MailAuth: Sendable {
    case google(email: String, token: String)
    case password(email: String, password: String)

    var email: String {
        switch self {
        case .google(let e, _), .password(let e, _): e
        }
    }
}

/// The few IMAP commands Aethera needs on Gmail: log in with an app password, read the newest mails, search with
/// Gmail's own search (X-GM-RAW), fetch a mail. One mail per FETCH keeps the reply parsing trivial.
actor IMAPClient {
    struct Mail: Sendable, Equatable {
        let from: String
        var address: String = ""
        let subject: String
        let date: String
        let unread: Bool
        let text: String
    }

    private let conn = MailConnection(host: "imap.gmail.com", port: 993)
    private var tag = 0

    func login(_ auth: MailAuth) async throws {
        try await conn.open()
        _ = try await conn.read { Self.lineEnd($0) }  // greeting
        switch auth {
        case .google(let email, let token):
            _ = try await run("AUTHENTICATE XOAUTH2 \(GoogleAuth.xoauth2(email: email, token: token))")
        case .password(let email, let password):
            _ = try await run("LOGIN \(Self.quoted(email)) \(Self.quoted(password))")
        }
    }

    func logout() async {
        _ = try? await run("LOGOUT")
        await conn.close()
    }

    /// The newest `count` mails of the inbox, newest first.
    func latest(_ count: Int = 3) async throws -> [Mail] {
        let reply = try await run("SELECT INBOX")
        guard let exists = Self.number(before: " EXISTS", in: reply), exists > 0 else { return [] }
        return try await fetch(sequence: (max(1, exists - count + 1)...exists).reversed().map { $0 }, uid: false)
    }

    /// Gmail's own search over all mail ("from:anvar", "app store", Russian too), newest first.
    func search(_ query: String, count: Int = 3) async throws -> [Mail] {
        let uids = try await searchUIDs(query)
        return try await fetch(sequence: Array(uids.suffix(count).reversed()), uid: true)
    }

    /// How many mails match a Gmail search — UIDs only, nothing fetched (the briefing's unread count).
    func count(_ query: String) async throws -> Int { try await searchUIDs(query).count }

    private func searchUIDs(_ query: String) async throws -> [Int] {
        let list = try await run("LIST \"\" \"*\"")
        let all = Self.allMailbox(in: list) ?? "INBOX"
        _ = try await run("SELECT \(Self.quoted(all))")
        let bytes = Data(query.utf8)
        let reply = try await run("UID SEARCH CHARSET UTF-8 X-GM-RAW {\(bytes.count)}", literal: bytes)
        return Self.searchResults(reply)
    }

    private func fetch(sequence: [Int], uid: Bool) async throws -> [Mail] {
        var mails: [Mail] = []
        for n in sequence {
            let reply = try await run("\(uid ? "UID " : "")FETCH \(n) (FLAGS BODY.PEEK[]<0.12000>)")
            guard let raw = Self.literal(in: reply) else { continue }
            let text = String(decoding: raw, as: UTF8.self)
            let h = MIME.headers(MIME.split(text).0)
            let flags = String(decoding: reply.prefix(300), as: UTF8.self)
            mails.append(Mail(from: Self.sender(MIME.decodeWords(h["from"] ?? "")), address: Self.address(h["from"] ?? ""),
                              subject: MIME.decodeWords(h["subject"] ?? ""),
                              date: h["date"] ?? "", unread: !flags.contains("\\Seen"),
                              text: MIME.text(ofMessage: text, limit: 1500)))
        }
        return mails
    }

    // MARK: - Protocol

    private func run(_ command: String, literal: Data? = nil) async throws -> Data {
        tag += 1
        let t = "AE\(tag)"
        if let literal {
            try await conn.send("\(t) \(command)\r\n")
            _ = try await conn.read { Self.continuation($0) }  // "+ go ahead"
            try await conn.send(literal + Data("\r\n".utf8))
        } else {
            try await conn.send("\(t) \(command)\r\n")
        }
        let reply = try await conn.read { Self.tagged(t, in: $0) }
        let last = String(decoding: reply.suffix(200), as: UTF8.self)
        guard last.contains("\(t) OK") else {
            throw MailConnection.Failure.server(command.hasPrefix("LOGIN") || command.hasPrefix("AUTH") ? "login" : String(command.prefix(12)))
        }
        return reply
    }

    nonisolated static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Bytes up to the end of the line that starts with `tag ` (the command's completion).
    nonisolated static func tagged(_ tag: String, in data: Data) -> Int? {
        let marker = Data(("\r\n" + tag + " ").utf8)
        let start: Int?
        if data.starts(with: Data((tag + " ").utf8)) { start = 0 }
        else { start = data.range(of: marker).map { $0.lowerBound + 2 } }
        guard let s = start, let end = data.range(of: Data("\r\n".utf8), in: s..<data.count) else { return nil }
        return end.upperBound
    }

    nonisolated static func lineEnd(_ data: Data) -> Int? { data.range(of: Data("\r\n".utf8))?.upperBound }

    nonisolated static func continuation(_ data: Data) -> Int? {
        guard let r = data.range(of: Data("+".utf8)), r.lowerBound == 0 || data[r.lowerBound - 1] == 10 else { return nil }
        return data.range(of: Data("\r\n".utf8), in: r.lowerBound..<data.count)?.upperBound
    }

    /// The first {n} literal's bytes.
    nonisolated static func literal(in data: Data) -> Data? {
        guard let open = data.range(of: Data("{".utf8)), let close = data.range(of: Data("}\r\n".utf8), in: open.upperBound..<data.count),
              let n = Int(String(decoding: data[open.upperBound..<close.lowerBound], as: UTF8.self)) else { return nil }
        let start = close.upperBound
        return data.subdata(in: start..<min(data.count, start + n))
    }

    nonisolated static func number(before word: String, in data: Data) -> Int? {
        let text = String(decoding: data, as: UTF8.self)
        guard let r = text.range(of: #"\* (\d+)\#(word)"#, options: .regularExpression) else { return nil }
        return Int(text[r].dropFirst(2).prefix { $0.isNumber })
    }

    nonisolated static func searchResults(_ data: Data) -> [Int] {
        let text = String(decoding: data, as: UTF8.self)
        return text.components(separatedBy: "\r\n").filter { $0.hasPrefix("* SEARCH") }
            .flatMap { $0.dropFirst(8).split(separator: " ").compactMap { Int($0) } }.sorted()
    }

    /// The All Mail folder, whatever its name in the account's language ("[Gmail]/All Mail", "[Gmail]/Вся почта").
    nonisolated static func allMailbox(in data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self)
        guard let line = text.components(separatedBy: "\r\n").first(where: { $0.contains("\\All") }),
              let r = line.range(of: #""[^"]*"$"#, options: .regularExpression) else { return nil }
        return String(line[r].dropFirst().dropLast())
    }

    /// "Anvar Savdo <anvar@x.uz>" → "anvar@x.uz".
    nonisolated static func address(_ from: String) -> String {
        if let r = from.range(of: #"<[^>]+@[^>]+>"#, options: .regularExpression) { return String(from[r].dropFirst().dropLast()) }
        return from.range(of: #"[^\s<>"]+@[^\s<>"]+"#, options: .regularExpression).map { String(from[$0]) } ?? ""
    }

    /// "Anvar Savdo <anvar@x.uz>" → "Anvar Savdo"; a bare address stays.
    nonisolated static func sender(_ from: String) -> String {
        let name = from.split(separator: "<").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) } ?? from
        return name.isEmpty ? from.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")) : name
    }
}
