import Foundation

/// Greetings, "how are you", time and date — answered from the clock, never by the model.
/// Why: the 2B model said "Good morning" at 23:04 and read the time back wrong; facts about now must be exact.
enum SmallTalk {
    /// `place`: the user's city when known — "where am I?" is answered from it (it said "I don't know" before).
    static func reply(_ raw: String, _ l: SpokenLanguage, now: Date = .now, calendar: Calendar = .current,
                      place: String? = nil, locationOn: Bool = false) -> String? {
        let s = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        if s.range(of: #"(where am i|my (current )?location|where are we|где я|где мы|мо[её] местоположение|где я нахожусь)"#,
                   options: .regularExpression) != nil {
            if let place { return l == .russian ? "Вы в городе \(place)." : "You're in \(place)." }
            return locationOn
                ? (l == .russian ? "Геолокация включена, но город ещё не определён." : "Location is on, but I don't have a fix yet.")
                : (l == .russian ? "Не знаю: доступ к геолокации выключен." : "I can't tell — location access is off.")
        }
        let hour = calendar.component(.hour, from: now)
        let clock = time(now, l)

        // Owner's own phrasings from the logs: "what time it is", "how much o'clock now" (routed to weather before).
        if s.range(of: #"(what time|time is it|time it is|what'?s the time|current time|o'?clock|который час|сколько (сейчас )?времени|сколько время|время сейчас)"#,
                   options: .regularExpression) != nil {
            return l == .russian ? "Сейчас \(clock)." : "It's \(clock)."
        }
        if s.range(of: #"(what day|what'?s the (day|date)|what is the (day|date)|today'?s date|какое (сегодня )?число|какой сегодня день|какой день)"#,
                   options: .regularExpression) != nil {
            return date(now, l)
        }
        if s.range(of: #"^(how are you|how'?s it going|how do you do|как дела|как ты|как поживаешь)\b"#,
                   options: .regularExpression) != nil {
            return l == .russian ? "Всё хорошо." : "All good."
        }
        let greeting = #"^(good (morning|afternoon|evening|night)|hi|hello|hey|привет|здравствуй(те)?|доброе утро|добрый (день|вечер)|доброй ночи)(,?\s*(aethera|ethera|этера|айсера|jarvis|джарвис))?$"#
        if s.range(of: greeting, options: .regularExpression) != nil {
            let right = period(hour, l)
            let saidWrong = (s.contains("morning") && !(5..<12).contains(hour))
                || (s.contains("доброе утро") && !(5..<12).contains(hour))
            if saidWrong { return l == .russian ? "\(right), вообще-то — уже \(clock)." : "\(right), actually — it's \(clock)." }
            return "\(right)."
        }
        return nil
    }

    private static func period(_ h: Int, _ l: SpokenLanguage) -> String {
        switch (h, l) {
        case (5..<12, .russian): "Доброе утро"
        case (12..<18, .russian): "Добрый день"
        case (_, .russian): "Добрый вечер"
        case (5..<12, _): "Good morning"
        case (12..<18, _): "Good afternoon"
        default: "Good evening"
        }
    }

    private static func time(_ d: Date, _ l: SpokenLanguage) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: l == .russian ? "ru_RU" : "en_GB")
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    private static func date(_ d: Date, _ l: SpokenLanguage) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: l == .russian ? "ru_RU" : "en_GB")
        f.dateFormat = l == .russian ? "EEEE, d MMMM" : "EEEE, d MMMM"
        let s = f.string(from: d)
        return l == .russian ? "Сегодня \(s)." : "It's \(s)."
    }
}
