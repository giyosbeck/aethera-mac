import Foundation

/// F3 "morning briefing" (plan 2026-11-12, built 2026-11-14): the day in a few lines — calendar, reminders due,
/// unread Telegram chats and mail, weather. Assembled in code from what the apps report, never by the model, so
/// nothing is invented; and only names and counts — no message text (Telegram texts never reach the model or the log).
struct Briefing: Equatable, Sendable {
    struct Event: Equatable, Sendable { var time: String; var title: String }

    var events: [Event] = []
    /// nil: no access to that app (it is left out rather than said as "nothing").
    var reminders: [String]?
    var telegram: [String]?
    var mail: (count: Int, from: [String])?
    var weather: String?

    static func == (a: Briefing, b: Briefing) -> Bool {
        a.events == b.events && a.reminders == b.reminders && a.telegram == b.telegram
            && a.mail?.count == b.mail?.count && a.mail?.from == b.mail?.from && a.weather == b.weather
    }

    /// The spoken briefing, short: a greeting, then one sentence per app that has something to say.
    func spoken(_ l: SpokenLanguage, now: Date = .now) -> String {
        let ru = l == .russian
        let hour = Calendar.current.component(.hour, from: now)
        var parts = [ru ? (hour < 12 ? "Доброе утро." : hour < 18 ? "Добрый день." : "Добрый вечер.")
                        : (hour < 12 ? "Good morning." : hour < 18 ? "Good afternoon." : "Good evening.")]
        if events.isEmpty {
            parts.append(ru ? "Встреч на сегодня нет." : "Nothing on your calendar today.")
        } else {
            let first = events[0]
            let at = first.time == "—" ? "" : (ru ? " в \(first.time)" : " at \(first.time)")
            parts.append(ru ? "Сегодня \(Self.count(events.count, "встреча", "встречи", "встреч")), первая\(at): \(first.title)."
                            : "\(Self.count(events.count, "event", "events")) today — the first\(at): \(first.title).")
        }
        if let reminders, !reminders.isEmpty {
            let names = Self.list(reminders)
            parts.append(ru ? "\(Self.count(reminders.count, "напоминание", "напоминания", "напоминаний")) на сегодня: \(names)."
                            : "\(Self.count(reminders.count, "reminder", "reminders")) due: \(names).")
        }
        if let telegram, !telegram.isEmpty {
            let names = Self.list(telegram)
            parts.append(ru ? "В Telegram \(Self.count(telegram.count, "непрочитанный чат", "непрочитанных чата", "непрочитанных чатов")): \(names)."
                            : "Telegram: \(Self.count(telegram.count, "unread chat", "unread chats")) — \(names).")
        }
        if let mail, mail.count > 0 {
            let from = mail.from.isEmpty ? "" : (ru ? ", от: " : ", from ") + Self.list(mail.from)
            parts.append(ru ? "В почте \(Self.count(mail.count, "непрочитанное письмо", "непрочитанных письма", "непрочитанных писем"))\(from)."
                            : "Gmail: \(Self.count(mail.count, "unread email", "unread emails"))\(from).")
        }
        if let weather, !weather.isEmpty { parts.append(weather) }
        return parts.joined(separator: " ")
    }

    /// The closed notch's one line: "3 events · 2 reminders · 4 chats · 5 emails".
    var notchLine: String {
        var items = [Self.count(events.count, "event", "events")]
        if let r = reminders, !r.isEmpty { items.append(Self.count(r.count, "reminder", "reminders")) }
        if let t = telegram, !t.isEmpty { items.append(Self.count(t.count, "chat", "chats")) }
        if let m = mail, m.count > 0 { items.append(Self.count(m.count, "email", "emails")) }
        return items.joined(separator: " · ")
    }

    /// Up to three names, then "and N more" — a briefing, not a reading.
    nonisolated static func list(_ names: [String]) -> String {
        let shown = names.prefix(3).joined(separator: ", ")
        return names.count > 3 ? "\(shown) +\(names.count - 3)" : shown
    }

    nonisolated static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    /// Russian plural: 1 встреча, 2 встречи, 5 встреч, 21 встреча, 12 встреч.
    nonisolated static func count(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let (d, dd) = (n % 10, n % 100)
        let word = d == 1 && dd != 11 ? one : (2...4).contains(d) && !(12...14).contains(dd) ? few : many
        return "\(n) \(word)"
    }
}

extension Briefing {
    /// What each app reports right now. Only apps already allowed or connected are asked — a briefing never opens a
    /// permission prompt or a login. `accounts: false` (self-tests): no Telegram (a second TDLib on his database is
    /// unsafe) and no Gmail (a Keychain prompt for the test build).
    @MainActor
    static func collect(language l: SpokenLanguage, now: Date = .now, accounts: Bool = true) async -> Briefing {
        var b = Briefing()
        let pim = PIMActions()
        if Permissions.granted(.calendar), let events = try? await pim.events(on: now) {
            b.events = events.map { Event(time: $0.time, title: $0.title) }
        }
        if Permissions.granted(.reminders) { b.reminders = (try? await pim.remindersDue(by: now)) ?? [] }
        if accounts, TelegramService.hasSession, await TelegramService.shared.ensureConnected() {
            b.telegram = await TelegramService.shared.unreadChats()
        }
        if accounts, GmailDirect.isSetUp { b.mail = await GmailDirect.unread() }
        let location = LocationProvider.shared
        let loc = await location.location() ?? LocationProvider.tashkent
        if let report = try? await WeatherService.fetch(loc) {
            let city = await location.cityName(for: loc, language: l) ?? (l == .russian ? "Ташкенте" : "Tashkent")
            b.weather = WeatherService.sentence(report, day: 0, city: city, l)
        }
        return b
    }
}
