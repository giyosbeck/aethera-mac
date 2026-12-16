import Foundation

/// Everything Aethera says out loud, in every reply language — one place, so the voice of the product stays
/// consistent. Uzbek lines (since 2026-12-15, when Uzbek got its voice) are in Latin letters, the only ones it reads.
enum Persona {
    /// Situations, not sentences: the model writes the actual lines (several variants, pre-rendered when Aethera starts,
    /// new on every launch). The owner asked for no hard-coded replies at all (2026-11-13).
    enum Line: String { case ack, goodbye }

    static func facts(_ line: Line) -> String {
        switch line {
        case .ack: "The user called you but hasn't said what for yet. Say, in two to six words, that you "
            + "are listening. No greeting, no time of day."
        case .goodbye: "The user is ending this chat for now — he is not leaving or "
            + "travelling, just done talking. Say goodbye in two to six words. No time of day, no wishes about a trip."
        }
    }

    /// Only if the model is not loaded yet (first seconds after launch) — never the normal path.
    static func emergency(_ line: Line, _ l: SpokenLanguage) -> String {
        switch (line, l) {
        case (.ack, .russian): "Да?"
        case (.ack, .uzbek): "Labbay?"
        case (.ack, _): "Yes?"
        case (.goodbye, .russian): "До связи."
        case (.goodbye, .uzbek): "Xayr."
        case (.goodbye, _): "Goodbye."
        }
    }

    static func opening(_ target: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Открываю \(target).", uz: "Ochyapman: \(target).", en: "Opening \(target).")
    }

    static func music(_ action: String, _ l: SpokenLanguage) -> String {
        switch (action, l) {
        case ("pause", .russian): "Пауза."
        case ("pause", .uzbek): "Pauza."
        case ("pause", _): "Paused."
        case ("next", .russian): "Следующий трек."
        case ("next", .uzbek): "Keyingi trek."
        case ("next", _): "Next track."
        case ("previous", .russian): "Предыдущий трек."
        case ("previous", .uzbek): "Oldingi trek."
        case ("previous", _): "Previous track."
        case (_, .russian): "Плеер снова играет."
        case (_, .uzbek): "Pleyer yana ijro etyapti."
        default: "The player is playing again."
        }
    }

    /// No player has anything to act on, or "play" started nothing.
    static func nothingToPlay(_ action: String, _ l: SpokenLanguage) -> String {
        action == "play"
            ? pick(l, ru: "Плееру нечего продолжить. Назовите песню — открою её на YouTube.",
                   uz: "Pleyerda davom ettiradigan narsa yoʻq. Qoʻshiq nomini ayting, YouTubeʼda ochaman.",
                   en: "The player has nothing to resume. Name a song and I'll open it on YouTube.")
            : pick(l, ru: "Сейчас ничего не играет.", uz: "Hozir hech narsa ijro etilmayapti.", en: "Nothing is playing now.")
    }

    /// `minutesText` is the duration as the router wrote it, often in English: Uzbek and Russian say it from `seconds`.
    static func timerSet(_ minutesText: String, seconds: TimeInterval, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Таймер на \(russianDuration(seconds)).", uz: "Taymer \(uzbekDuration(seconds))ga qoʻyildi.",
             en: "Timer, \(minutesText).")
    }

    /// 300 → "5 daqiqa", 90 → "1 daqiqa 30 soniya", 3600 → "1 soat" (digits: the voice reads them as Uzbek words).
    static func uzbekDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let parts = [(total / 3600, "soat"), (total % 3600 / 60, "daqiqa"), (total % 60, "soniya")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return parts.isEmpty ? "0 soniya" : parts.joined(separator: " ")
    }

    /// 300 → "5 минут", 60 → "1 минуту", 5400 → "1 час 30 минут": after "на".
    static func russianDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let parts = [(total / 3600, "час", "часа", "часов"), (total % 3600 / 60, "минуту", "минуты", "минут"),
                     (total % 60, "секунду", "секунды", "секунд")].filter { $0.0 > 0 }.map { n, one, few, many in
            let form = (11...14).contains(n % 100) ? many : n % 10 == 1 ? one : (2...4).contains(n % 10) ? few : many
            return "\(n) \(form)"
        }
        return parts.isEmpty ? "0 секунд" : parts.joined(separator: " ")
    }

    static func timerDone(_ l: SpokenLanguage) -> String {
        pick(l, ru: "Время вышло.", uz: "Vaqt tugadi.", en: "Time's up.")
    }

    static func found(_ name: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Нашёл: \(name).", uz: "Topdim: \(name).", en: "Found \(name).")
    }

    /// "It's 16:04." / "Today is Friday, 13 November." — from the clock, never the model.
    static func now(_ d: Date, date: Bool, _ l: SpokenLanguage) -> String {
        let f = DateFormatter()
        f.locale = l.locale
        f.dateFormat = date ? (l == .uzbek ? "EEEE, d-MMMM" : "EEEE, d MMMM") : "HH:mm"
        let s = f.string(from: d)
        return date ? pick(l, ru: "Сегодня \(s).", uz: "Bugun \(s).", en: "Today is \(s).")
            : pick(l, ru: "Сейчас \(s).", uz: "Hozir soat \(s).", en: "It's \(s).")
    }

    /// "What are you doing?" — a short line from code. The model padded it with the context ("sitting here with you
    /// in Tashkent, listening to your thoughts", owner 2026-11-13 17:30: "wtf was that answer").
    static func smallTalk(_ said: String, _ l: SpokenLanguage) -> String? {
        let s = said.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        let doing = #"^(so |and |ok |okay |hey )?(what (are|r) (you|u) (doing|up to)|what'?s up|чем (ты )?(занят|занимаешься)|что (ты )?делаешь|(hozir )?nima (qilyapsan|qilyapsiz|ish qilyapsan|ish qilyapsiz)|nima bilan (bandsan|bandsiz))( now| right now| today| there| сейчас| hozir)?$"#
        guard s.range(of: doing, options: .regularExpression) != nil else { return nil }
        return pick(l, ru: "Слушаю вас. Чем помочь?", uz: "Sizni tinglayapman. Nima yordam kerak?",
                    en: "Just listening. What do you need?")
    }

    static func whichFile(_ l: SpokenLanguage) -> String {
        pick(l, ru: "Какой файл? Выделите его в Finder или назовите.",
             uz: "Qaysi fayl? Uni Finderda belgilang yoki nomini ayting.", en: "Which file? Select it in Finder or say its name.")
    }

    static func notFound(_ query: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Не нашёл «\(query)».", uz: "«\(query)» topilmadi.", en: "Couldn't find \(query).")
    }

    static func notConnected(_ l: SpokenLanguage) -> String {
        pick(l, ru: "Пока не умею.", uz: "Buni hozircha qila olmayman.", en: "Can't do that yet.")
    }

    /// Who Aethera is — see SelfKnowledge (built from the tool list and the build's changes).
    static func selfFacts(ai: String) -> String { SelfKnowledge.brief(ai: ai) }

    /// Said instead of a reply when the AI can't give one (Settings → AI): which problem, never a guess.
    static func aiTrouble(_ error: Error, _ l: SpokenLanguage) -> String {
        switch error as? LLMError {
        case .notConnected: return pick(l, ru: "Сначала подключите ИИ в настройках Aethera.",
                                        uz: "Avval Aethera sozlamalarida AIni ulang.", en: "Connect an AI in Settings first.")
        case .unauthorized: return pick(l, ru: "ИИ не принимает ключ — проверьте его в настройках.",
                                        uz: "AI kalitni qabul qilmayapti — uni sozlamalarda tekshiring.",
                                        en: "The AI isn't accepting the key — check it in Settings.")
        case .noCredit: return pick(l, ru: "На счёте ИИ закончились деньги.", uz: "AI hisobida pul tugadi.",
                                    en: "The AI account is out of credit.")
        case .refused: return pick(l, ru: "На это я не отвечу.", uz: "Bunga javob bermayman.", en: "I can't help with that one.")
        default: return pick(l, ru: "Не могу связаться с ИИ, попробуйте ещё раз.",
                             uz: "AI bilan bogʻlana olmayapman, yana urinib koʻring.",
                             en: "I can't reach the AI right now — try again.")
        }
    }

    static func didNotCatch(_ l: SpokenLanguage) -> String {
        pick(l, ru: "Не расслышал.", uz: "Yaxshi eshitmadim.", en: "Didn't catch that.")
    }

    static func searching(_ query: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Открыл поиск в браузере: \(query).", uz: "Brauzerda qidiruvni ochdim: \(query).",
             en: "Opened a web search in the browser: \(query).")
    }

    static func failed(_ l: SpokenLanguage) -> String {
        pick(l, ru: "Не вышло.", uz: "Boʻlmadi.", en: "That didn't work.")
    }

    /// One line per reply language — a switch, so a new language can't fall through to English unnoticed.
    static func pick(_ l: SpokenLanguage, ru: String, uz: String, en: String) -> String {
        switch l {
        case .russian: ru
        case .uzbek: uz
        case .english: en
        }
    }
}
