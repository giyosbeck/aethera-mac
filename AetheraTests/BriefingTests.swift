import Foundation
import Testing
@testable import Aethera

/// F3 morning briefing (plan 2026-11-12): built in code from what the apps report — names and counts only, never a
/// message text, never invented — and short.
@Suite("Morning briefing")
struct BriefingTests {
    private var morning: Date { Calendar.current.date(bySettingHour: 8, minute: 30, second: 0, of: .now) ?? .now }

    private var sample: Briefing {
        Briefing(events: [.init(time: "10:00", title: "Call with Bridge II"), .init(time: "15:00", title: "Team")],
                 reminders: ["Pay rent"], telegram: ["Ali", "Mom", "Bridge II", "Jasur"],
                 mail: (count: 5, from: ["Uzum", "Payme"]), weather: "Tashkent: 4°, cloudy.")
    }

    @Test("English: a greeting, then one sentence per app with something to say; names capped at three")
    func english() {
        let s = sample.spoken(.english, now: morning)
        #expect(s.hasPrefix("Good morning."))
        #expect(s.contains("2 events today — the first at 10:00: Call with Bridge II."))
        #expect(s.contains("1 reminder due: Pay rent."))
        #expect(s.contains("Telegram: 4 unread chats — Ali, Mom, Bridge II +1."))
        #expect(s.contains("Gmail: 5 unread emails, from Uzum, Payme."))
        #expect(s.hasSuffix("Tashkent: 4°, cloudy."))
    }

    @Test("Russian: real plural forms")
    func russian() {
        let s = sample.spoken(.russian, now: morning)
        #expect(s.hasPrefix("Доброе утро."))
        #expect(s.contains("Сегодня 2 встречи, первая в 10:00: Call with Bridge II."))
        #expect(s.contains("1 напоминание на сегодня"))
        #expect(s.contains("В Telegram 4 непрочитанных чата"))
        #expect(s.contains("В почте 5 непрочитанных писем"))
        #expect(Briefing.count(21, "встреча", "встречи", "встреч") == "21 встреча")
        #expect(Briefing.count(12, "встреча", "встречи", "встреч") == "12 встреч")
        #expect(Briefing.count(22, "встреча", "встречи", "встреч") == "22 встречи")
    }

    @Test("An app without access is left out, not said as 'nothing'; an empty day says so")
    func missing() {
        let s = Briefing(events: [], reminders: nil, telegram: nil, mail: nil, weather: nil).spoken(.english, now: morning)
        #expect(s == "Good morning. Nothing on your calendar today.")
        #expect(sample.notchLine == "2 events · 1 reminder · 4 chats · 5 emails")
    }

    @Test("Asked for the day it routes to the briefing; a calendar question stays the calendar")
    func routing() {
        for s in ["What's my day like today?", "Brief me", "Give me my morning briefing", "Брифинг", "Что у меня сегодня",
                  "Какой у меня день сегодня"] {
            #expect(RuleRouter.route(s)?.tool == .briefing, "\(s)")
        }
        #expect(RuleRouter.route("What's on my calendar tomorrow?")?.tool == .calendarQuery)
        #expect(RuleRouter.route("What's the weather today?")?.tool == .weather)
    }

    @Test("Only in the morning, on by default in the notch")
    @MainActor func morningOnly() throws {
        let cal = Calendar.current
        #expect(AssistantController.isMorning(try #require(cal.date(bySettingHour: 7, minute: 0, second: 0, of: .now))))
        #expect(!AssistantController.isMorning(try #require(cal.date(bySettingHour: 14, minute: 0, second: 0, of: .now))))
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AppSettings(defaults: defaults).morningBriefing == .notch)
    }
}
