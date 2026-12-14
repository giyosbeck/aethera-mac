import Foundation

/// Everything Aethera says out loud, in both languages — one place, so the voice of the product stays consistent.
enum Persona {
    /// Situations, not sentences: the model writes the actual lines (several variants, pre-rendered when Aethera starts,
    /// new on every launch). The owner asked for no hard-coded replies at all (2026-11-13).
    enum Line: String { case ack, goodbye }

    static func facts(_ line: Line) -> String {
        switch line {
        case .ack: "The user just said your name. Say, in two to six words, that you "
            + "are listening. No greeting, no time of day."
        case .goodbye: "The user is ending this chat for now — he is not leaving or "
            + "travelling, just done talking. Say goodbye in two to six words. No time of day, no wishes about a trip."
        }
    }

    /// Only if the model is not loaded yet (first seconds after launch) — never the normal path.
    static func emergency(_ line: Line, _ l: SpokenLanguage) -> String {
        switch (line, l) {
        case (.ack, .russian): "Да?"
        case (.ack, _): "Yes?"
        case (.goodbye, .russian): "До связи."
        case (.goodbye, _): "Goodbye."
        }
    }

    static func opening(_ target: String, _ l: SpokenLanguage) -> String {
        l == .russian ? "Открываю \(target)." : "Opening \(target)."
    }

    static func music(_ action: String, _ l: SpokenLanguage) -> String {
        switch (action, l) {
        case ("pause", .russian): "Пауза."
        case ("pause", _): "Paused."
        case ("next", .russian): "Следующий трек."
        case ("next", _): "Next track."
        case ("previous", .russian): "Предыдущий трек."
        case ("previous", _): "Previous track."
        case (_, .russian): "Включаю."
        default: "Playing."
        }
    }

    static func timerSet(_ minutesText: String, _ l: SpokenLanguage) -> String {
        l == .russian ? "Таймер на \(minutesText)." : "Timer, \(minutesText)."
    }

    static func timerDone(_ l: SpokenLanguage) -> String {
        l == .russian ? "Время вышло." : "Time's up."
    }

    static func reminderSet(_ text: String, at when: String?, _ l: SpokenLanguage) -> String {
        switch (when, l) {
        case (let w?, .russian): "Напомню \(w)."
        case (let w?, _): "Reminder set for \(w)."
        case (nil, .russian): "Записал."
        case (nil, _): "Noted."
        }
    }

    static func calendar(_ events: [(time: String, title: String)], day: String, _ l: SpokenLanguage) -> String {
        if events.isEmpty { return l == .russian ? "На \(day) встреч нет." : "Nothing \(day)." }
        let list = events.prefix(4).map { "\($0.time) — \($0.title)" }.joined(separator: "; ")
        let more = events.count > 4 ? (l == .russian ? " и ещё \(events.count - 4)." : " and \(events.count - 4) more.") : "."
        return l == .russian ? "На \(day) встреч: \(events.count). \(list)\(more)"
                             : "\(events.count) on \(day): \(list)\(more)"
    }

    static func found(_ name: String, _ l: SpokenLanguage) -> String {
        l == .russian ? "Нашёл: \(name)." : "Found \(name)."
    }

    /// "It's 16:04." / "Today is Friday, 13 November." — from the clock, never the model.
    static func now(_ d: Date, date: Bool, _ l: SpokenLanguage) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: l == .russian ? "ru_RU" : "en_GB")
        f.dateFormat = date ? "EEEE, d MMMM" : "HH:mm"
        let s = f.string(from: d)
        return date ? (l == .russian ? "Сегодня \(s)." : "Today is \(s).") : (l == .russian ? "Сейчас \(s)." : "It's \(s).")
    }

    /// "What are you doing?" — a short line from code. The model padded it with the context ("sitting here with you
    /// in Tashkent, listening to your thoughts", owner 2026-11-13 17:30: "wtf was that answer").
    static func smallTalk(_ said: String, _ l: SpokenLanguage) -> String? {
        let s = said.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        let doing = #"^(so |and |ok |okay |hey )?(what (are|r) (you|u) (doing|up to)|what'?s up|чем (ты )?(занят|занимаешься)|что (ты )?делаешь)( now| right now| today| there| сейчас)?$"#
        guard s.range(of: doing, options: .regularExpression) != nil else { return nil }
        return l == .russian ? "Слушаю вас. Чем помочь?" : "Just listening. What do you need?"
    }

    static func whichFile(_ l: SpokenLanguage) -> String {
        l == .russian ? "Какой файл? Выделите его в Finder или назовите." : "Which file? Select it in Finder or say its name."
    }

    static func notFound(_ query: String, _ l: SpokenLanguage) -> String {
        l == .russian ? "Не нашёл «\(query)»." : "Couldn't find \(query)."
    }

    static func eventCreated(_ title: String, at when: String, _ l: SpokenLanguage) -> String {
        l == .russian ? "Добавил в календарь: \(title), \(when)." : "Added to your calendar: \(title), \(when)."
    }

    static func notConnected(_ l: SpokenLanguage) -> String {
        l == .russian ? "Пока не умею." : "Can't do that yet."
    }

    /// Who Aethera is — see SelfKnowledge (built from the tool list and the build's changes).
    static func selfFacts(ai: String) -> String { SelfKnowledge.brief(ai: ai) }

    /// Said instead of a reply when the AI can't give one (Settings → AI): which problem, never a guess.
    static func aiTrouble(_ error: Error, _ l: SpokenLanguage) -> String {
        let ru = l == .russian
        switch error as? LLMError {
        case .notConnected: return ru ? "Сначала подключите ИИ в настройках Aethera." : "Connect an AI in Settings first."
        case .unauthorized: return ru ? "ИИ не принимает ключ — проверьте его в настройках." : "The AI isn't accepting the key — check it in Settings."
        case .noCredit: return ru ? "На счёте ИИ закончились деньги." : "The AI account is out of credit."
        case .refused: return ru ? "На это я не отвечу." : "I can't help with that one."
        default: return ru ? "Не могу связаться с ИИ, попробуйте ещё раз." : "I can't reach the AI right now — try again."
        }
    }

    static func didNotCatch(_ l: SpokenLanguage) -> String {
        l == .russian ? "Не расслышал." : "Didn't catch that."
    }

    static func needsPermission(_ what: String, _ l: SpokenLanguage) -> String {
        l == .russian ? "Нужен доступ к \(what). Я открыл настройки."
                      : "I need access to \(what). I've opened the settings."
    }

    static func searching(_ query: String, _ l: SpokenLanguage) -> String {
        l == .russian ? "Ищу: \(query)." : "Searching: \(query)."
    }

    static func failed(_ l: SpokenLanguage) -> String {
        l == .russian ? "Не вышло." : "That didn't work."
    }
}
