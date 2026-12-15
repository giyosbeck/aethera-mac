import Foundation

/// Greetings, "how are you", time and date — answered from the clock, never by the model.
/// Why: the 2B model said "Good morning" at 23:04 and read the time back wrong; facts about now must be exact.
enum SmallTalk {
    /// "What time is it?" / "Bugun nechanchi sana?" and nothing else → the whole answer, said as it is: the wording is
    /// fixed, so it starts at once instead of after an AI request (owner 2026-12-15: replies come late). Anything more
    /// in the sentence ("…in London", "how long until…"), or so little that it may be about the last topic ("And the
    /// time?", "Какое число?"), is not a plain question about the clock: nil.
    static func clock(_ raw: String, _ l: SpokenLanguage, now: Date = .now) -> String? {
        var s = UzbekText.normalizedApostrophes(raw.lowercased())
            .replacingOccurrences(of: #"[.!?,…]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        for edge in [#"^((hey|hi|ok|okay|so|um|uh|well|please|aethera|ethera|а|ну|так|скажи(те)?|подскажи(те)?|пожалуйста|этера|айсера|xo'sh|xo'p|iltimos|menga|ayt(ing)?|ayting-chi|aytchi) )+"#,
                     #"( (please|aethera|ethera|пожалуйста|этера|айсера|iltimos|ayt(ing)?|ayting-chi|aytchi))+$"#] {
            s = s.replacingOccurrences(of: edge, with: "", options: .regularExpression)
        }
        func all(_ p: String) -> Bool { s.range(of: "^(\(p))$", options: .regularExpression) != nil }
        let time = #"(what time (is it|it is)|what'?s the (current )?time|what is the (current )?time|current time|(((can|could) you )?tell me|do you know) (the time|what time it is))( now| right now)?"#
            + #"|который( сейчас)? час( сейчас)?|сколько( сейчас)? (времени|время)( сейчас)?|какое сейчас время|время сейчас"#
            + #"|(hozir )?soat (necha|nechchi|nechi)( bo'ldi| bo'lyapti| bo'lgan)?( hozir)?|(hozir )?vaqt qancha( bo'ldi)?"#
        if all(time) { return Persona.now(now, date: false, l) }
        let date = #"what day is (it|today)( today)?|what date is it( today)?|what'?s (the |today'?s )date( today)?|what is (the |today'?s )date( today)?|today'?s date"#
            + #"|какое сегодня число|какое число сегодня|какой сегодня день( недели)?|какая сегодня дата|сегодня какое число|сегодня какой день( недели)?"#
            + #"|bugun (nechanchi( sana| chislo| kun)?|qaysi kun|qaysi sana|sana nechchi|haftaning qaysi kuni)|bugungi sana( qaysi| nechchi| qanday)?"#
        return all(date) ? Persona.now(now, date: true, l) : nil
    }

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
