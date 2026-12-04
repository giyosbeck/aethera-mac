import Foundation

/// Turns the router's spoken-time strings ("17:00", "tomorrow 09:00", "завтра в 9", "через час", "5 pm")
/// into dates, and durations ("10 min", "пять минут") into seconds. RU + EN, deterministic — no model.
enum TimeParser {
    private static let numberWords: [String: Int] = [
        "one": 1, "a": 1, "an": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30, "forty five": 45, "half": 30,
        "один": 1, "одну": 1, "одна": 1, "два": 2, "две": 2, "три": 3, "четыре": 4, "пять": 5, "шесть": 6,
        "семь": 7, "восемь": 8, "девять": 9, "десять": 10, "пятнадцать": 15, "двадцать": 20, "тридцать": 30,
        "полчаса": 30, "сорок пять": 45,
    ]

    /// Seconds in a duration like "10 min", "30 sec", "1 hour", "пять минут", "полчаса". Nil if no unit found.
    static func duration(_ raw: String) -> TimeInterval? {
        let s = normalized(raw)
        if s.contains("полчаса") || s.contains("half an hour") { return 1800 }
        let unit: TimeInterval
        if s.range(of: #"(sec|секунд|сек\b)"#, options: .regularExpression) != nil { unit = 1 }
        else if s.range(of: #"(hour|час)"#, options: .regularExpression) != nil { unit = 3600 }
        else if s.range(of: #"(min|минут|мин\b)"#, options: .regularExpression) != nil { unit = 60 }
        else { return nil }
        return Double(firstNumber(in: s) ?? 1) * unit
    }

    /// Due date for a reminder/event. `now` is injected so tests are deterministic. Nil when nothing parses.
    static func date(_ raw: String, now: Date = .now, calendar: Calendar = .current) -> Date? {
        let s = normalized(raw)
        // Relative: "через час", "in 2 hours", "через 10 минут", "in 30 minutes".
        if s.range(of: #"^(через|in)\b"#, options: .regularExpression) != nil, let d = duration(s) {
            return now.addingTimeInterval(d)
        }
        var dayOffset = 0
        if s.contains("послезавтра") || s.contains("day after tomorrow") { dayOffset = 2 }
        else if s.contains("завтра") || s.contains("tomorrow") { dayOffset = 1 }
        let explicitDay = dayOffset > 0 || s.contains("today") || s.contains("сегодня")
        guard let (hour, minute) = clock(in: s) else {
            // A day without a time ("tomorrow") → 09:00 that day.
            guard explicitDay else { return nil }
            return calendar.date(bySettingHour: 9, minute: 0, second: 0,
                                 of: calendar.date(byAdding: .day, value: dayOffset, to: now)!)
        }
        let base = calendar.date(byAdding: .day, value: dayOffset, to: now)!
        guard var result = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) else { return nil }
        // "at 5" said in the evening means tomorrow 5, not a time already past today.
        if !explicitDay && result <= now { result = calendar.date(byAdding: .day, value: 1, to: result)! }
        return result
    }

    /// Hour/minute from "17:00", "9.30", "5 pm", "7 вечера", "в 9 утра", "at 6".
    private static func clock(in s: String) -> (Int, Int)? {
        if let m = s.range(of: #"\b([01]?\d|2[0-3])[:.]([0-5]\d)\b"#, options: .regularExpression) {
            let parts = s[m].split(whereSeparator: { $0 == ":" || $0 == "." }).compactMap { Int($0) }
            if parts.count == 2 { return adjust(parts[0], parts[1], s) }
        }
        if let m = s.range(of: #"\b(at|в|к)\s+(\d{1,2})\b|\b(\d{1,2})\s*(am|pm|утра|вечера|дня|ночи)\b"#,
                           options: .regularExpression),
           let h = firstNumber(in: String(s[m])), (0...23).contains(h) {
            return adjust(h, 0, s)
        }
        return nil
    }

    private static func adjust(_ h: Int, _ m: Int, _ s: String) -> (Int, Int) {
        let pm = s.contains("pm") || s.contains("вечера") || (s.contains("дня") && h < 12)
        let am = s.contains("am") || s.contains("утра") || s.contains("ночи")
        if pm && h < 12 { return (h + 12, m) }
        if am && h == 12 { return (0, m) }
        return (h, m)
    }

    private static func firstNumber(in s: String) -> Int? {
        if let r = s.range(of: #"\d+"#, options: .regularExpression) { return Int(s[r]) }
        for (word, n) in numberWords.sorted(by: { $0.key.count > $1.key.count })
        where s.range(of: "\\b\(word)\\b", options: .regularExpression) != nil {
            return n
        }
        return nil
    }

    private static func normalized(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е")
    }
}
