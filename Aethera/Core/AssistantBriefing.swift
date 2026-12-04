import Foundation

/// F3 morning briefing, the proactive part: the first time the Mac is used in the morning (5:00–11:59) — at launch,
/// on wake or on unlock — the day's line shows in the notch, and is read out if he chose that. Once a day. It never
/// speaks into a conversation.
extension AssistantController {
    func morningBriefing(now: Date = .now) async {
        let today = Consolidation.dayKey(now)
        guard settings.morningBriefing != .off, Self.isMorning(now),
              UserDefaults.standard.string(forKey: Self.briefingDayKey) != today else { return }
        UserDefaults.standard.set(today, forKey: Self.briefingDayKey)
        let language = settings.language.reply(settings.uzbekReply) ?? context.language ?? .english
        let briefing = await Briefing.collect(language: language, now: now)
        guard model.state == .idle, !model.home, phase != .session else { return }
        model.showPeek(.init(symbol: "sun.horizon", text: language == .russian ? "Доброе утро" : "Good morning",
                             detail: briefing.notchLine, mark: true, urgency: 2), for: 8)
        Log.assistant.notice("morning briefing shown")
        if settings.morningBriefing == .spoken {
            await speaker.say(briefing.spoken(language, now: now), language: language)
        }
    }

    static let briefingDayKey = "briefing.lastDay"

    nonisolated static func isMorning(_ date: Date) -> Bool {
        (5..<12).contains(Calendar.current.component(.hour, from: date))
    }
}
