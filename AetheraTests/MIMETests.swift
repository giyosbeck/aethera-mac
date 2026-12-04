import Foundation
import Testing
@testable import Aethera

/// Gmail read directly (IMAP): mails arrive encoded; Aethera must read them as people do — Russian and Uzbek too.
struct MIMETests {
    @Test("Encoded subjects decode, base64 and quoted-printable, any charset")
    func words() {
        #expect(MIME.decodeWords("=?UTF-8?B?0J/RgNC40LLQtdGC?= world") == "Привет world")
        #expect(MIME.decodeWords("=?utf-8?Q?Review_of_your_=D0=A0=D0=B0=D1=81=D1=85=D0=BE=D0=B4=D1=8B?=") == "Review of your Расходы")
        #expect(MIME.decodeWords("=?UTF-8?B?0J/RgA==?= =?UTF-8?B?0LjQstC10YI=?=") == "Привет")
    }

    @Test("Multipart mail: the plain-text part is read and decoded")
    func multipart() {
        let raw = "From: a@b.c\r\nContent-Type: multipart/alternative; boundary=\"XX\"\r\n\r\n--XX\r\n"
            + "Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n"
            + "Salom =D0=94=D0=B0=D0=B4=D0=B0, meeting at 3\r\n--XX\r\nContent-Type: text/html\r\n\r\n<b>html</b>\r\n--XX--\r\n"
        #expect(MIME.text(ofMessage: raw) == "Salom Дада, meeting at 3")
    }

    @Test("HTML-only mail becomes text without tags or scripts")
    func html() {
        let raw = "Content-Type: text/html; charset=utf-8\r\n\r\n<html><style>p{}</style><p>Hello&nbsp;<b>world</b></p><script>x()</script></html>"
        #expect(MIME.text(ofMessage: raw) == "Hello world")
    }

    @Test("Base64 body in another charset (KOI8-R)")
    func charset() {
        let koi = "Привет".data(using: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.KOI8_R.rawValue))))!
        let raw = "Content-Type: text/plain; charset=koi8-r\r\nContent-Transfer-Encoding: base64\r\n\r\n" + koi.base64EncodedString()
        #expect(MIME.text(ofMessage: raw) == "Привет")
    }
}

/// IMAP replies: completion detection, literals, search results, All Mail, senders — pure parsing.
struct IMAPParsingTests {
    @Test("A command is complete only at its own tagged line")
    func tagged() {
        let partial = Data("* 3 EXISTS\r\n* OK [UIDVALIDITY 1]\r\n".utf8)
        #expect(IMAPClient.tagged("AE2", in: partial) == nil)
        let done = Data("* 3 EXISTS\r\nAE2 OK [READ-WRITE] Success\r\n".utf8)
        #expect(IMAPClient.tagged("AE2", in: done) == done.count)
        #expect(IMAPClient.number(before: " EXISTS", in: done) == 3)
    }

    @Test("The mail itself is the {n} literal, byte-exact (Cyrillic is 2 bytes a letter)")
    func literal() {
        let body = Data("Subject: Привет\r\n\r\nтекст".utf8)
        let reply = Data("* 1 FETCH (FLAGS (\\Seen) BODY[]<0> {\(body.count)}\r\n".utf8) + body + Data(")\r\nAE5 OK\r\n".utf8)
        #expect(IMAPClient.literal(in: reply) == body)
    }

    @Test("Search results, the All Mail folder in any language, sender name and address")
    func parts() {
        #expect(IMAPClient.searchResults(Data("* SEARCH 12 5 40\r\nAE3 OK\r\n".utf8)) == [5, 12, 40])
        let list = Data("* LIST (\\HasNoChildren) \"/\" \"INBOX\"\r\n* LIST (\\All \\HasNoChildren) \"/\" \"[Gmail]/&BBIEQQRP- &BD8EPgRHBEIEMA-\"\r\n".utf8)
        #expect(IMAPClient.allMailbox(in: list) == "[Gmail]/&BBIEQQRP- &BD8EPgRHBEIEMA-")
        #expect(IMAPClient.sender("\"Anvar Savdo\" <anvar@x.uz>") == "Anvar Savdo")
        #expect(IMAPClient.address("\"Anvar Savdo\" <anvar@x.uz>") == "anvar@x.uz")
        #expect(IMAPClient.address("noreply@apple.com") == "noreply@apple.com")
    }

    @Test("An outgoing mail is UTF-8 with an encoded subject and a base64 body")
    func outgoing() {
        let m = SMTPClient.message(from: "me@gmail.com", to: "a@b.uz", subject: "Салом", body: "Ertaga soat 3 da.")
        #expect(m.contains("Subject: =?UTF-8?B?") && m.contains("charset=utf-8") && !m.contains("Ertaga"))
    }

    @Test("'Find the App Store email' is a mail search even without saying Gmail")
    func voice() {
        let r = RuleRouter.route("find the app store email")
        #expect(r == Intent(tool: .mailReadLatest, args: ["app store"]), "routed: \(String(describing: r))")
    }
}

/// Google sign-in pieces: PKCE, the sign-in address, the account in Google's ID token, XOAUTH2.
struct GoogleAuthTests {
    @Test("PKCE challenge is the SHA-256 of the verifier, URL-safe, no padding")
    func pkce() {
        let (v, c) = GoogleAuth.pkce()
        #expect(v.count >= 43 && !c.contains("=") && !c.contains("+") && !c.contains("/") && v != c)
    }

    @Test("The sign-in address asks for Gmail access, offline, with PKCE and our loopback redirect")
    func url() {
        let u = GoogleAuth.authURL(clientID: "id.apps.googleusercontent.com", redirect: "http://127.0.0.1:5000",
                                   challenge: "abc", state: "s1")?.absoluteString ?? ""
        #expect(u.hasPrefix("https://accounts.google.com/o/oauth2/v2/auth?"))
        #expect(u.contains("code_challenge_method=S256") && u.contains("access_type=offline") && u.contains("mail.google.com"))
        #expect(u.contains("redirect_uri=http://127.0.0.1:5000"))
    }

    @Test("The account address comes from the ID token's claims")
    func idToken() {
        let claims = GoogleAuth.base64URL(Data(#"{"email":"owner@gmail.com","email_verified":true}"#.utf8))
        #expect(GoogleAuth.emailInIDToken("e30.\(claims).sig") == "owner@gmail.com")
        #expect(GoogleAuth.emailInIDToken("garbage") == nil)
    }

    @Test("XOAUTH2 is user, bearer token, separated by ^A")
    func xoauth2() {
        let decoded = String(decoding: Data(base64Encoded: GoogleAuth.xoauth2(email: "a@b.c", token: "T")) ?? Data(), as: UTF8.self)
        #expect(decoded == "user=a@b.c\u{1}auth=Bearer T\u{1}\u{1}")
    }
}
