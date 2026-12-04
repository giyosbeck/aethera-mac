import Foundation

/// What the Dictations page shows at the top: how much was dictated, how fast, how much typing it saved, the run of
/// days in a row, and where. Computed from the event log in code (idea from Coucou's dictation hub; own code).
struct DictationStats: Equatable, Sendable {
    /// One dictation, as the log keeps it. `words` is 0 when the Data setting keeps no text.
    struct Row: Equatable, Sendable {
        let date: Date
        let words: Int
        let audioMs: Int
        let app: String?
    }

    struct AppCount: Equatable, Sendable {
        let app: String
        let count: Int
    }

    var dictations = 0
    var words = 0
    var wordsToday = 0
    /// Speaking speed: words per minute of recorded audio.
    var wordsPerMinute = 0
    /// Typing the same words at `typingWPM`, minus the time spent speaking them.
    var minutesSaved = 0
    /// Days in a row with at least one dictation, up to today (or yesterday, so a streak isn't lost before noon).
    var streakDays = 0
    var topApps: [AppCount] = []

    /// An average typist; the saved time is an estimate and the page says so.
    static let typingWPM = 40.0

    static func compute(_ rows: [Row], now: Date = .now, calendar: Calendar = .current) -> DictationStats {
        var s = DictationStats()
        s.dictations = rows.count
        s.words = rows.reduce(0) { $0 + $1.words }
        s.wordsToday = rows.filter { calendar.isDate($0.date, inSameDayAs: now) }.reduce(0) { $0 + $1.words }
        // Speed only from dictations whose text was kept: audio without words would pull it to zero.
        let spoken = rows.filter { $0.words > 0 }
        let audioMinutes = Double(spoken.reduce(0) { $0 + $1.audioMs }) / 60_000
        if audioMinutes > 0 { s.wordsPerMinute = Int((Double(s.words) / audioMinutes).rounded()) }
        s.minutesSaved = max(0, Int((Double(s.words) / typingWPM - audioMinutes).rounded()))
        s.streakDays = streak(Set(rows.map { calendar.startOfDay(for: $0.date) }), now: now, calendar: calendar)
        var counts: [String: Int] = [:]
        for r in rows { if let app = r.app, !app.isEmpty { counts[app, default: 0] += 1 } }
        s.topApps = counts.map { AppCount(app: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.app < $1.app }
            .prefix(5).map { $0 }
        return s
    }

    private static func streak(_ days: Set<Date>, now: Date, calendar: Calendar) -> Int {
        var day = calendar.startOfDay(for: now)
        if !days.contains(day) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day), days.contains(yesterday) else {
                return 0
            }
            day = yesterday
        }
        var n = 0
        while days.contains(day) {
            n += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = previous
        }
        return n
    }

    /// Words as the page counts them (any run of letters or digits between spaces).
    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    /// Dictations whose text or app name contains the query, ignoring case and accents (ё/е, oʻ/o').
    static func matches(_ d: EventLog.Dictation, query: String, appName: String?) -> Bool {
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return true }
        return fold(d.text).contains(q) || appName.map { fold($0).contains(q) } == true
    }

    static func fold(_ s: String) -> String { TextFold.fold(s) }
}
