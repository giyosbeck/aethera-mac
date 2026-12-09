import Foundation
import Observation
@preconcurrency import TDLibKit

/// Telegram, full version: the owner's own account through TDLib (official library, Boost license). He registers an
/// api_id at my.telegram.org and logs in once by scanning a QR code with his phone; the session lives in Application
/// Support, its key in the Keychain. Gives Telegram's own contacts (Mac Contacts was empty — owner 2026-11-13 11:06),
/// sending, and reading new messages. Telegram's API terms: the app says it uses the Telegram API, its name has no
/// "Telegram", nothing is sent without the owner's knowledge (every send needs his yes), read status is kept honest
/// (messages read aloud are marked read), and message text is read out word for word — never given to the model.
/// The one exception is the Claude bridge (TelegramBridge, off by default): the owner asked for it so Claude Code
/// could read his groups (2026-12-09); it never marks anything read and sends only after he says yes to Claude.
@MainActor
@Observable
final class TelegramService {
    enum State: Equatable {
        /// This build has no app keys (developer: TELEGRAM_API_ID / TELEGRAM_API_HASH in `credentials`).
        case notConfigured
        case disconnected
        case connecting
        /// Telegram asks how to log in: QR code or phone number.
        case chooseLogin
        /// Scan this tg://login link as a QR code (Telegram on the phone → Settings → Devices → Link Desktop Device).
        case waitQR(String)
        case waitCode
        case waitPassword(hint: String)
        case ready(name: String)
        case failed(String)
    }

    static let shared = TelegramService()
    private(set) var state: State = .notConfigured
    @ObservationIgnored private var manager: TDLibClientManager?
    @ObservationIgnored private(set) var client: TDLibClient?
    /// Read once, off the main thread (see `connect`): a Keychain read can wait for the owner to answer a macOS
    /// prompt, and on the main thread that froze the notch and Aethera at launch (2026-11-13 16:35).
    @ObservationIgnored private var keys: (id: Int, hash: String)?
    @ObservationIgnored private var databaseKeyData = Data()

    nonisolated static let apiIDKey = "telegram.api_id"
    nonisolated static let apiHashKey = "telegram.api_hash"
    nonisolated static let dbKey = "telegram.db_key"

    var isReady: Bool { if case .ready = state { true } else { false } }

    /// Bumped when TDLib reports a change (a new message, a read, an edit): the Telegram page reloads what it shows
    /// instead of polling (owner 2026-11-26). `chatRevision` counts per chat.
    private(set) var listRevision = 0
    private(set) var chatRevision: [Int64: Int] = [:]
    @ObservationIgnored var forumCache: [Int64: Bool] = [:]
    @ObservationIgnored var senderCache: [Int64: Sender] = [:]
    /// What was shown last, per chat / topic: a chat opened again appears at once, then refreshes (owner 2026-11-26:
    /// "it came up slowly").
    @ObservationIgnored var chatsShown: [ChatItem] = []
    @ObservationIgnored var messagesShown: [String: [ChatMessage]] = [:]
    @ObservationIgnored var topicsShown: [Int64: [TopicItem]] = [:]
    @ObservationIgnored private var listPending = false
    @ObservationIgnored private var chatsPending: Set<Int64> = []

    /// Busy groups send updates many times a second; the page reloads at most every `listEvery` / `chatEvery`.
    /// Restarting a reload on every update meant it never finished while a group was busy.
    nonisolated static let listEvery: Duration = .milliseconds(1500)
    nonisolated static let chatEvery: Duration = .milliseconds(400)

    func changed(_ chat: Int64) {
        if !listPending {
            listPending = true
            Task {
                try? await Task.sleep(for: Self.listEvery)
                listPending = false
                listRevision += 1
            }
        }
        if !chatsPending.contains(chat) {
            chatsPending.insert(chat)
            Task {
                try? await Task.sleep(for: Self.chatEvery)
                chatsPending.remove(chat)
                chatRevision[chat, default: 0] += 1
            }
        }
    }

    nonisolated static func shownKey(chat: Int64, topic: Int?) -> String { "\(chat):\(topic ?? 0)" }

    /// The chat an update changes, for the updates the page shows.
    nonisolated static func changedChat(_ update: Update) -> Int64? {
        switch update {
        case .updateNewMessage(let u): u.message.chatId
        case .updateChatLastMessage(let u): u.chatId
        case .updateChatReadInbox(let u): u.chatId
        case .updateMessageContent(let u): u.chatId
        case .updateDeleteMessages(let u): u.fromCache ? nil : u.chatId
        case .updateMessageSendSucceeded(let u): u.message.chatId
        default: nil
        }
    }

    /// The APP's Telegram keys — one pair for every user, registered once by the developer at my.telegram.org (that is
    /// how every Telegram client works; users only log in). Built in from `credentials` by scripts/build.sh; a
    /// developer may also enter them in Settings (Keychain) before a build has them.
    nonisolated static var builtInKeys: (id: Int, hash: String)? {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let id = (info["AetheraTelegramAPIID"] as? String).flatMap(Int.init), let hash = info["AetheraTelegramAPIHash"] as? String,
              !hash.isEmpty else { return nil }
        return (id, hash)
    }

    /// Telegram's secrets, from the one Keychain item (SecretStore). May wait on a macOS prompt: never on main.
    struct Secrets: Sendable {
        var id: Int?
        var hash: String?
        var db: String
    }

    nonisolated static func loadSecrets() -> Secrets {
        let db = SecretStore.get("telegram.db_key") ?? {
            var bytes = [UInt8](repeating: 0, count: 32)
            _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            let key = Data(bytes).base64EncodedString()
            SecretStore.set("telegram.db_key", key)
            return key
        }()
        return Secrets(id: SecretStore.get("telegram.api_id").flatMap(Int.init), hash: SecretStore.get("telegram.api_hash"), db: db)
    }

    nonisolated static func storeSecrets(_ s: Secrets) {
        SecretStore.set("telegram.api_id", s.id.map(String.init))
        SecretStore.set("telegram.api_hash", s.hash)
        SecretStore.set("telegram.db_key", s.db)
    }

    /// Built-in keys, else the Keychain — may block on a macOS prompt: never call on the main thread.
    nonisolated static var appKeys: (id: Int, hash: String)? {
        if let built = builtInKeys { return built }
        let s = loadSecrets()
        guard let id = s.id, let hash = s.hash, !hash.isEmpty else { return nil }
        return (id, hash)
    }

    nonisolated static var hasKeys: Bool { appKeys != nil }

    /// A session from an earlier login exists — connect at launch without asking.
    nonisolated static var hasSession: Bool { FileManager.default.fileExists(atPath: databaseDirectory.path) }

    nonisolated static var databaseDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/telegram", isDirectory: true)
    }

    init() {
        // Built-in keys only here (no Keychain on the main thread); Keychain keys show up once `connect` read them.
        state = Self.initialState(hasKeys: Self.builtInKeys != nil || Self.hasSession)
    }

    nonisolated static func initialState(hasKeys: Bool) -> State { hasKeys ? .disconnected : .notConfigured }

    /// Developer only (Settings, before the build carries the keys): keys go to the Keychain, then the login starts.
    func save(apiID: String, apiHash: String) {
        let id = apiID.trimmingCharacters(in: .whitespaces), hash = apiHash.trimmingCharacters(in: .whitespaces)
        guard Int(id) != nil, hash.count >= 16 else {
            state = .failed(String(localized: "api_id must be a number and api_hash the long code from my.telegram.org."))
            return
        }
        Task {
            await Task.detached {  // Keychain writes can wait on a macOS prompt too
                var s = Self.loadSecrets()
                s.id = Int(id)
                s.hash = hash
                Self.storeSecrets(s)
            }.value
            connect()
        }
    }

    /// Connected when Telegram is actually used (a command, the Telegram page) — not at every launch, so a test
    /// build's Keychain prompt shows up only then. Waits up to `timeout` for the session to be ready.
    func ensureConnected(timeout: Double = 8) async -> Bool {
        if isReady { return true }
        guard Self.hasSession || Self.builtInKeys != nil else { return false }
        connect()
        let end = Date.now.addingTimeInterval(timeout)
        while !isReady, Date.now < end {
            if case .failed = state { return false }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return isReady
    }

    /// Before quitting: TDLib saves and closes (at most `timeout`), so the app can exit without its receive thread.
    func shutdown(timeout: Double = 2) async {
        guard let manager else { return }
        nonisolated(unsafe) let m = manager
        _ = await withCheckedContinuation { (done: CheckedContinuation<Bool?, Never>) in
            let once = ResumeOnce<Bool>(done)
            DispatchQueue.global().async { m.closeClients(); once.resume(true) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { once.resume(false) }
        }
    }

    /// At launch (if keys exist) and after saving them. An existing session goes straight to ready.
    func connect() {
        guard client == nil, state != .connecting else { return }
        state = .connecting
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> ((id: Int, hash: String), Data)? in
                let s = Self.loadSecrets()  // one Keychain item: at most one prompt
                let keys = Self.builtInKeys ?? s.id.flatMap { id in s.hash.map { (id, $0) } }
                guard let keys, let db = Data(base64Encoded: s.db) else { return nil }
                return (keys, db)
            }.value
            guard let found else { state = .notConfigured; return }
            keys = found.0
            databaseKeyData = found.1
            start()
        }
    }

    private func start() {
        guard client == nil else { return }
        // One manager for the app's whole life: each one runs its own td_receive loop, which TDLib allows on a
        // single thread only. A new manager after a close started a second loop while the old one was still inside
        // td_receive (up to 10 s) — the crash in MpscPollableQueue::reader_wait_nonblock, 9 times 2026-11-13…15.
        let manager = self.manager ?? TDLibClientManager()
        self.manager = manager
        // TDLib calls this on its own thread. Without @Sendable the closure inherited this class's main-actor
        // isolation and Swift's runtime check stopped the app on the first update ("Connect Telegram" crashed,
        // owner 2026-11-13 16:26). It only decodes here and hops to the main actor for the state.
        client = manager.createClient { @Sendable data, client in
            guard let update = try? client.decoder.decode(Update.self, from: data) else { return }
            if case .updateAuthorizationState(let u) = update {
                let auth = u.authorizationState
                Task { @MainActor in TelegramService.shared.handle(auth) }
            } else {
                if let sent = SendWatch.outcome(of: update) {  // a send confirmed or refused (TelegramBridge waits)
                    Task { @MainActor in SendWatch.shared.finish(old: sent.old, sent.outcome) }
                }
                if let chat = TelegramService.changedChat(update) {
                    Task { @MainActor in TelegramService.shared.changed(chat) }
                }
            }
        }
    }

    private func handle(_ auth: AuthorizationState) {
        guard let client else { return }
        switch auth {
        case .authorizationStateWaitTdlibParameters:
            let id = keys?.id ?? 0
            let hash = keys?.hash ?? ""
            let key = databaseKeyData
            try? FileManager.default.createDirectory(at: Self.databaseDirectory, withIntermediateDirectories: true)
            Task {
                do {
                    _ = try await client.setTdlibParameters(
                        apiHash: hash, apiId: id, applicationVersion: "0.1", databaseDirectory: Self.databaseDirectory.path,
                        databaseEncryptionKey: key, deviceModel: "Mac", filesDirectory: nil, systemLanguageCode: "en",
                        systemVersion: ProcessInfo.processInfo.operatingSystemVersionString, useChatInfoDatabase: true,
                        useFileDatabase: false, useMessageDatabase: true, useSecretChats: false, useTestDc: false)
                } catch {
                    state = .failed(String(localized: "Telegram didn't accept the api_id / api_hash."))
                }
            }
        case .authorizationStateWaitPhoneNumber:
            state = .chooseLogin
        case .authorizationStateWaitCode:
            state = .waitCode
        case .authorizationStateWaitOtherDeviceConfirmation(let s):
            state = .waitQR(s.link)
        case .authorizationStateWaitPassword(let s):
            state = .waitPassword(hint: s.passwordHint)
        case .authorizationStateReady:
            Task {
                let me = try? await client.getMe()
                state = .ready(name: [me?.firstName, me?.lastName].compactMap { $0 }.filter { !$0.isEmpty }
                    .joined(separator: " "))
                Log.assistant.notice("telegram connected")
                await trimMediaCache()  // downloaded media kept to 2 GB
            }
        case .authorizationStateClosed:
            self.client = nil  // the manager stays (see start)
            state = keys != nil ? .disconnected : .notConfigured
        default:
            break
        }
    }

    /// Login by QR: the phone scans it (like Telegram Desktop).
    func startQR() {
        guard let client else { return }
        Task { _ = try? await client.requestQrCodeAuthentication(otherUserIds: nil) }
    }

    /// Login by phone number: Telegram sends a code to the Telegram app on the phone (or by SMS).
    func submitPhone(_ phone: String) {
        guard let client else { return }
        let digits = "+" + phone.filter(\.isNumber)
        Task {
            do { _ = try await client.setAuthenticationPhoneNumber(phoneNumber: digits, settings: nil) } catch {
                state = .failed(String(localized: "Telegram didn't accept that phone number."))
            }
        }
    }

    func submitCode(_ code: String) {
        guard let client else { return }
        Task {
            do { _ = try await client.checkAuthenticationCode(code: code.filter(\.isNumber)) } catch {
                state = .failed(String(localized: "That code was not accepted. Try Connect again."))
            }
        }
    }

    func submitPassword(_ password: String) {
        guard let client else { return }
        Task {
            do { _ = try await client.checkAuthenticationPassword(password: password) } catch {
                state = .failed(String(localized: "That password was not accepted. Try Connect again."))
            }
        }
    }

    /// Logs this Mac out of Telegram and forgets the session (the app keys stay).
    func logOut() {
        let c = client
        Task { _ = try? await c?.logOut() }
        try? FileManager.default.removeItem(at: Self.databaseDirectory)
        state = keys != nil || Self.builtInKeys != nil ? .disconnected : .notConfigured
    }


    // MARK: - Contacts, sending, reading

    struct Person: Equatable, Sendable {
        let id: Int64
        let name: String
    }

    enum Match: Equatable, Sendable {
        case one(Person)
        case several([String])
        case none
    }

    /// A contact by a spoken name: as said, the Russian base form ("Саиде" → "Саида"), and the other alphabet
    /// ("Саида" ↔ "Saida"). Several equally good matches are never guessed between.
    func findContact(_ spoken: String) async -> Match {
        guard let client, isReady else { return .none }
        var found: [Int64: Person] = [:]
        for q in Self.queries(for: spoken) {
            if let users = try? await client.searchContacts(limit: 5, query: q) {
                for id in users.userIds where found[id] == nil {
                    if let u = try? await client.getUser(userId: id) {
                        found[id] = Person(id: id, name: [u.firstName, u.lastName].filter { !$0.isEmpty }.joined(separator: " "))
                    }
                }
            }
            // The chat list too, by the name the owner gave the chat ("Nilufar Qizim" — not a contact name).
            if let chats = try? await client.searchChats(limit: 5, query: q, typeFilter: nil) {
                for id in chats.chatIds {
                    guard let chat = try? await client.getChat(chatId: id), case .chatTypePrivate(let p) = chat.type,
                          found[p.userId] == nil else { continue }
                    found[p.userId] = Person(id: p.userId, name: chat.title)
                }
            }
            if !found.isEmpty { break }
        }
        return Self.pick(Array(found.values), spoken: spoken)
    }

    /// Family words → how such a chat is usually named (owner 2026-11-13: "my daughter" is "Nilufar Qizim").
    nonisolated static let relations: [(said: String, names: [String])] = [
        (#"daughter|дочь|дочк|дочер|qizim|qiziм|qizimga"#, ["qizim", "дочь", "дочка", "doch", "daughter"]),
        (#"\bson\b|сын|o'?g'?lim|o'?gli|ogl"#, ["o'g'lim", "oglim", "сын", "сынок", "son"]),
        (#"\bmom\b|mother|\bmum\b|мам|\bona\b|onam|oyim|ойим"#, ["oyim", "onam", "ойим", "мама", "mom"]),
        (#"\bdad\b|father|пап|отец|отцу|dadam|otam"#, ["dadam", "otam", "папа", "dad"]),
        (#"\bwife\b|жен[аеу]|xotinim|ayolim"#, ["xotinim", "ayolim", "жена", "wife"]),
        (#"husband|муж|erim"#, ["erim", "муж", "husband"]),
        (#"brother|брат|akam|ukam"#, ["akam", "ukam", "брат", "brother"]),
        (#"sister|сестр|opam|singlim"#, ["opam", "singlim", "сестра", "sister"]),
    ]

    nonisolated static func relationNames(_ spoken: String) -> [String] {
        let s = spoken.lowercased()
        return relations.first { s.range(of: $0.said, options: .regularExpression) != nil }?.names ?? []
    }

    nonisolated static func queries(for spoken: String) -> [String] {
        var out: [String] = relationNames(spoken)
        for form in ContactsLookup.nameVariants(spoken) {
            out.append(form)
            out.append(Transliteration.toLatin(form))
            out.append(Transliteration.toCyrillic(form))
        }
        var seen = Set<String>()
        return out.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// One match → it; several → the one whose first name is exactly the spoken base form, else ask.
    nonisolated static func pick(_ people: [Person], spoken: String) -> Match {
        if people.isEmpty { return .none }
        if people.count == 1 { return .one(people[0]) }
        let forms = Set(queries(for: spoken).map { $0.lowercased() })
        let exact = people.filter { forms.contains(($0.name.split(separator: " ").first.map(String.init) ?? "").lowercased()) }
        return exact.count == 1 ? .one(exact[0]) : .several(people.map(\.name).sorted())
    }

    func send(_ text: String, to person: Person) async -> String {
        guard let client, isReady else { return "Telegram isn't connected." }
        do {
            let chat = try await client.createPrivateChat(force: false, userId: person.id)
            let content = InputMessageContent.inputMessageText(
                InputMessageText(clearDraft: true, linkPreviewOptions: nil, text: FormattedText(entities: [], text: text)))
            _ = try await client.sendMessage(chatId: chat.id, inputMessageContent: content, options: nil,
                                             replyMarkup: nil, replyTo: nil, topicId: nil)
            return "Sent the Telegram message to \(person.name)."
        } catch {
            return "Telegram didn't send the message to \(person.name)."
        }
    }

    /// The newest messages from a person, word for word, then marked read (they were read to the owner).
    /// Chats with unread messages, in Telegram's order — names only, never the texts. Muted chats and channels are left
    /// out: the briefing is about people waiting for him.
    func unreadChats(limit: Int = 30) async -> [String] {
        guard let client, isReady else { return [] }
        _ = try? await client.loadChats(chatList: .chatListMain, limit: limit)  // "all loaded" comes back as an error
        guard let ids = try? await client.getChats(chatList: .chatListMain, limit: limit).chatIds else { return [] }
        var names: [String] = []
        for id in ids {
            guard let chat = try? await client.getChat(chatId: id), chat.unreadCount > 0,
                  chat.notificationSettings.muteFor == 0 else { continue }
            if case .chatTypeSupergroup(let group) = chat.type, group.isChannel { continue }
            names.append(chat.title)
        }
        return names
    }

    func latest(from person: Person, limit: Int = 3) async -> String {
        guard let client, isReady else { return "Telegram isn't connected." }
        do {
            let chat = try await client.createPrivateChat(force: false, userId: person.id)
            var messages: [Message] = []
            // TDLib often answers the first history request with one message from its cache — ask again.
            for _ in 0..<2 where messages.count < limit {
                let page = try await client.getChatHistory(chatId: chat.id, fromMessageId: 0, limit: 10, offset: 0,
                                                           onlyLocal: false)
                messages = page.messages ?? []
            }
            let incoming = messages.filter { !$0.isOutgoing }.prefix(limit)
            let texts = incoming.compactMap { m -> String? in
                if case .messageText(let t) = m.content { return t.text.text }
                return nil
            }
            guard !texts.isEmpty else { return "No new text messages from \(person.name)." }
            _ = try? await client.viewMessages(chatId: chat.id, forceRead: true, messageIds: incoming.map(\.id),
                                               source: .messageSourceChatHistory)
            return "\(person.name) wrote: " + texts.reversed().joined(separator: " … ")
        } catch {
            return "Couldn't read the chat with \(person.name)."
        }
    }
}

/// Russian ↔ Latin names, just enough to find "Саида" saved as "Saida" and "Akmal" said as "Акмаль".
enum Transliteration {
    private static let cyr: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "yo", "ж": "zh", "з": "z", "и": "i", "й": "y",
        "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f",
        "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sch", "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya",
    ]

    static func toLatin(_ s: String) -> String {
        let out = s.lowercased().map { cyr[$0] ?? String($0) }.joined()
        return out.prefix(1).uppercased() + out.dropFirst()
    }

    static func toCyrillic(_ s: String) -> String {
        var t = s.lowercased()
        for (lat, c) in [("sch", "щ"), ("zh", "ж"), ("kh", "х"), ("ts", "ц"), ("ch", "ч"), ("sh", "ш"), ("yu", "ю"),
                         ("ya", "я"), ("yo", "ё")] { t = t.replacingOccurrences(of: lat, with: c) }
        let single: [Character: String] = ["a": "а", "b": "б", "v": "в", "g": "г", "d": "д", "e": "е", "z": "з", "i": "и",
                                           "y": "й", "k": "к", "l": "л", "m": "м", "n": "н", "o": "о", "p": "п", "r": "р",
                                           "s": "с", "t": "т", "u": "у", "f": "ф", "h": "х", "c": "к", "j": "дж", "q": "к",
                                           "x": "кс", "w": "в"]
        let out = t.map { single[$0] ?? String($0) }.joined()
        return out.prefix(1).uppercased() + out.dropFirst()
    }
}
