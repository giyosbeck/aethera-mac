import AppKit
import EventKit

/// Reminders and Calendar through EventKit (in-process, ~5–30 ms; Google Calendar works too once the Google
/// account is added in System Settings → Internet Accounts).
@MainActor
final class PIMActions {
    private let store = EKEventStore()

    enum Failure: Error { case noAccess }

    func createReminder(title: String, due: Date?) async throws {
        guard try await store.requestFullAccessToReminders() else { throw Failure.noAccess }
        let r = EKReminder(eventStore: store)
        r.title = title
        r.calendar = store.defaultCalendarForNewReminders()
        if let due {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            r.addAlarm(EKAlarm(absoluteDate: due))
        }
        try store.save(r, commit: true)
    }

    /// One-hour event in the default calendar.
    func createEvent(title: String, start: Date) async throws {
        guard try await store.requestFullAccessToEvents() else { throw Failure.noAccess }
        let e = EKEvent(eventStore: store)
        e.title = title
        e.startDate = start
        e.endDate = start.addingTimeInterval(3600)
        e.calendar = store.defaultCalendarForNewEvents
        try store.save(e, span: .thisEvent, commit: true)
    }

    /// Reminders not done that are due today or earlier (overdue too) — titles only, for the briefing.
    func remindersDue(by day: Date) async throws -> [String] {
        guard Permissions.granted(.reminders) else { throw Failure.noAccess }
        let cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: day)) ?? day
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        return await withCheckedContinuation { cont in
            // EventKit calls back on its own queue: without @Sendable the closure inherits the class's
            // MainActor isolation and Swift 6 traps there (crash 2026-11-17, morning briefing at launch).
            store.fetchReminders(matching: predicate) { @Sendable items in
                cont.resume(returning: (items ?? []).compactMap(\.title).filter { !$0.isEmpty })
            }
        }
    }

    func events(on day: Date) async throws -> [(time: String, title: String)] {
        guard try await store.requestFullAccessToEvents() else { throw Failure.noAccess }
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        let end = cal.date(byAdding: .day, value: 1, to: start)!
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        return store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .map { (time: $0.isAllDay ? "—" : fmt.string(from: $0.startDate), title: $0.title ?? "") }
    }

    static func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// "today", "завтра", "пятница", "monday" → a calendar day.
enum DayParser {
    private static let weekdays: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
        "воскресенье": 1, "понедельник": 2, "вторник": 3, "среда": 4, "среду": 4, "четверг": 5, "пятница": 6,
        "пятницу": 6, "суббота": 7, "субботу": 7,
    ]

    static func day(_ raw: String, now: Date = .now, calendar: Calendar = .current) -> Date {
        let s = raw.lowercased()
        if s.contains("послезавтра") || s.contains("day after tomorrow") {
            return calendar.date(byAdding: .day, value: 2, to: now)!
        }
        if s.contains("tomorrow") || s.contains("завтра") { return calendar.date(byAdding: .day, value: 1, to: now)! }
        if let (_, wd) = weekdays.first(where: { s.contains($0.key) }) {
            let today = calendar.component(.weekday, from: now)
            return calendar.date(byAdding: .day, value: (wd - today + 7) % 7, to: now)!
        }
        return now
    }
}
