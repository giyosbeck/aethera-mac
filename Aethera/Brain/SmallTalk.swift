import Foundation

/// Greetings, "how are you", time and date — answered from the clock, never by the model.
/// Why: the 2B model said "Good morning" at 23:04 and read the time back wrong; facts about now must be exact.
enum SmallTalk {
    /// "Where am I?" is answered plainly: Aethera doesn't use Location Services.
    static func reply(_ raw: String, _ l: SpokenLanguage, now: Date = .now, calendar: Calendar = .current) -> String? {
        let s = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        if s.range(of: #"(where am i|my (current )?location|where are we|где я|где мы|мо[её] местоположение|где я нахожусь|qayerdaman|qayerdamiz|joylashuvim)"#,
                   options: .regularExpression) != nil {
            return Persona.pick(l, ru: "Не знаю: Aethera не использует геолокацию.",
                                uz: "Bilmayman — Aethera joylashuvingizdan foydalanmaydi.",
                                en: "I can't tell — Aethera doesn't use your location.")
        }
        let hour = calendar.component(.hour, from: now)
        let clock = time(now, l)

        // Owner's own phrasings from the logs: "what time it is", "how much o'clock now" (routed to weather before).
        if s.range(of: #"(what time|time is it|time it is|what'?s the time|current time|o'?clock|который час|сколько (сейчас )?времени|сколько время|время сейчас|soat (necha|nechchi|nechi)|hozir soat)"#,
                   options: .regularExpression) != nil {
            return Persona.pick(l, ru: "Сейчас \(clock).", uz: "Hozir soat \(clock).", en: "It's \(clock).")
        }
        if s.range(of: #"(what day|what'?s the (day|date)|what is the (day|date)|today'?s date|какое (сегодня )?число|какой сегодня день|какой день|bugun (nechanchi|qaysi kun|qanaqa kun)|bugungi sana)"#,
                   options: .regularExpression) != nil {
            return date(now, l)
        }
        if s.range(of: #"^(how are you|how'?s it going|how do you do|как дела|как ты|как поживаешь|qalaysiz|qalaysan|ishlar qalay|yaxshimisiz|yaxshimisan)\b"#,
                   options: .regularExpression) != nil {
            return Persona.pick(l, ru: "Всё хорошо.", uz: "Hammasi yaxshi.", en: "All good.")
        }
        let greeting = #"^(good (morning|afternoon|evening|night)|hi|hello|hey|привет|здравствуй(те)?|доброе утро|добрый (день|вечер)|доброй ночи|salom|assalomu alaykum|xayrli (tong|kun|kech))(,?\s*(aethera|ethera|этера|айсера|jarvis|джарвис))?$"#
        if s.range(of: greeting, options: .regularExpression) != nil {
            let right = period(hour, l)
            let saidWrong = (s.contains("morning") || s.contains("доброе утро") || s.contains("xayrli tong"))
                && !(5..<12).contains(hour)
            if saidWrong {
                return Persona.pick(l, ru: "\(right), вообще-то — уже \(clock).", uz: "\(right), aslida soat \(clock) boʻldi.",
                                    en: "\(right), actually — it's \(clock).")
            }
            return "\(right)."
        }
        return nil
    }

    private static func period(_ h: Int, _ l: SpokenLanguage) -> String {
        switch (h, l) {
        case (5..<12, .russian): "Доброе утро"
        case (12..<18, .russian): "Добрый день"
        case (_, .russian): "Добрый вечер"
        case (5..<12, .uzbek): "Xayrli tong"
        case (12..<18, .uzbek): "Xayrli kun"
        case (_, .uzbek): "Xayrli kech"
        case (5..<12, _): "Good morning"
        case (12..<18, _): "Good afternoon"
        default: "Good evening"
        }
    }

    private static func time(_ d: Date, _ l: SpokenLanguage) -> String {
        let f = DateFormatter()
        f.locale = l.locale
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    private static func date(_ d: Date, _ l: SpokenLanguage) -> String {
        let f = DateFormatter()
        f.locale = l.locale
        f.dateFormat = l == .uzbek ? "EEEE, d-MMMM" : "EEEE, d MMMM"
        let s = f.string(from: d)
        return Persona.pick(l, ru: "Сегодня \(s).", uz: "Bugun \(s).", en: "It's \(s).")
    }
}
