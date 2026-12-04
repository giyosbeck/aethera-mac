import Foundation

/// Sends one plain-text mail through Gmail (smtp.gmail.com:465, TLS, AUTH PLAIN with the app password).
enum SMTPClient {
    static func send(auth: MailAuth, to: String, subject: String, body: String) async throws {
        let user = auth.email
        let conn = MailConnection(host: "smtp.gmail.com", port: 465)
        try await conn.open()
        defer { Task { await conn.close() } }
        try await expect(conn, "220")
        try await conn.send("EHLO aethera.local\r\n")
        try await expect(conn, "250")
        switch auth {
        case .google(let email, let token): try await conn.send("AUTH XOAUTH2 \(GoogleAuth.xoauth2(email: email, token: token))\r\n")
        case .password(let email, let password):
            try await conn.send("AUTH PLAIN \(Data("\u{0}\(email)\u{0}\(password)".utf8).base64EncodedString())\r\n")
        }
        try await expect(conn, "235", failure: "login")
        try await conn.send("MAIL FROM:<\(user)>\r\n")
        try await expect(conn, "250")
        try await conn.send("RCPT TO:<\(to)>\r\n")
        try await expect(conn, "250", failure: "recipient")
        try await conn.send("DATA\r\n")
        try await expect(conn, "354")
        try await conn.send(message(from: user, to: to, subject: subject, body: body) + "\r\n.\r\n")
        try await expect(conn, "250", failure: "rejected")
        try? await conn.send("QUIT\r\n")
    }

    /// RFC 5322 text: UTF-8, base64 body, encoded subject; lines starting with "." can't end the DATA early.
    static func message(from: String, to: String, subject: String, body: String) -> String {
        let encodedSubject = "=?UTF-8?B?\(Data(subject.utf8).base64EncodedString())?="
        let b64 = Data(body.utf8).base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
        return ["From: <\(from)>", "To: <\(to)>", "Subject: \(encodedSubject)", "MIME-Version: 1.0",
                "Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: base64", "", b64].joined(separator: "\r\n")
    }

    /// The reply's last line ("250 OK" after "250-…" lines) must start with `code`.
    private static func expect(_ conn: MailConnection, _ code: String, failure: String? = nil) async throws {
        let reply = try await conn.read { data in
            let text = String(decoding: data, as: UTF8.self)
            let lines = text.components(separatedBy: "\r\n")
            guard text.hasSuffix("\r\n"), let last = lines.dropLast().last, last.count >= 4,
                  last[last.index(last.startIndex, offsetBy: 3)] == " " else { return nil }
            return data.count
        }
        let text = String(decoding: reply, as: UTF8.self)
        let last = text.components(separatedBy: "\r\n").dropLast().last ?? ""
        guard last.hasPrefix(code) else { throw MailConnection.Failure.server(failure ?? code) }
    }
}
