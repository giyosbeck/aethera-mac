import AppKit

/// One utterance inside a session ("turn").
///
/// Transcription starts at once for every utterance (in parallel); acting happens strictly in order on
/// `turnChain`, so "open YouTube" → "search lo-fi" runs in that order and the second one sees the first's site.
/// A newer accepted utterance supersedes older ones: their answers are cancelled and their replies not spoken,
/// but their actions still run — interrupting never undoes what the user asked for.
extension AssistantController {
    /// The request was in Uzbek: heard as Uzbek, or Aethera is in Uzbek mode — where a typed message is Uzbek too,
    /// though its words alone may not read as Uzbek ("savdo faylidan dashboard yasab ber").
    nonisolated static func requestInUzbek(heard: Bool, mode: AppSettings.AssistantLanguage) -> Bool {
        heard || mode == .uzbek
    }

    /// A message typed in the Aethera window: the same turn as a spoken one (same rules, tools and memory), answered
    /// in text — nothing is said aloud. One at a time (the window waits for the reply).
    func typed(_ text: String) async -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, typedWaiter == nil else { return nil }
        let reply = await withCheckedContinuation { cont in
            typedWaiter = cont
            enqueueTurn(samples: [], knownText: t, harvest: nil, typed: true)
        }
        if phase != .session { scheduleConsolidation() }  // typed talk is remembered too
        return reply
    }

    func enqueueTurn(samples: [Float], knownText: String?, harvest: Speculator.Harvest?, typed: Bool = false,
                     knownConfidence: Float? = nil, holdMs: Int? = nil) {
        model.card = nil  // the user said something new: the last card has had its moment
        turnCounter += 1
        let id = turnCounter
        turnsInFlight += 1
        let previous = turnChain
        let endpointAt = ContinuousClock.now
        if !typed, phase == .session { conversationAudio(true) }  // he has finished the sentence: safe to restart
        turnChain = Task { [weak self] in
            let accepted = await self?.runTurn(id: id, samples: samples, knownText: knownText,
                                               after: previous, endpointAt: endpointAt, typed: typed,
                                               knownConfidence: harvest?.confidence ?? knownConfidence,
                                               holdMs: holdMs) ?? false
            guard let self else { return }
            self.turnsInFlight -= 1
            if typed, let waiter = self.typedWaiter {  // ended without a reply (stop, dropped)
                self.typedWaiter = nil
                waiter.resume(returning: nil)
            }
            self.turnFinished(accepted: accepted && !typed)
        }
    }

    /// Returns whether the utterance was taken as meant for Aethera.
    private func runTurn(id: Int, samples: [Float], knownText: String?,
                         after previous: Task<Void, Never>?, endpointAt: ContinuousClock.Instant,
                         typed: Bool = false,
                         knownConfidence: Float? = nil, holdMs: Int? = nil) async -> Bool {
        var entry = EventLog.Entry(kind: typed ? "typed" : "jarvis",
                                   app: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                                   transcript: "", output: "", audioMs: samples.count / 16, sttMs: 0, insertMs: 0,
                                   totalMs: 0, confidence: 0, audioFile: nil,  // no audio is ever kept (2026-12-14)
                                   holdMs: holdMs)
        var hits: [String] = []
        let spokenNow = ownWords

        // 1. Words — in parallel with earlier turns, heard in Aethera's language (AssistantLanguage.swift).
        var rawText: String
        var uzbek = false
        var voiceSwitch: AppSettings.AssistantLanguage?
        var outside = false
        if typed, let knownText {
            rawText = knownText
            hits.append("stt")
        } else {
            guard let heard = await hear(samples, knownText: knownText, knownConfidence: knownConfidence) else { return false }
            if knownText != nil { hits.append("stt") }
            rawText = heard.text
            uzbek = heard.uzbek
            voiceSwitch = heard.switchTo
            outside = heard.outside
            if let o = heard.output, o.seconds > 0 {
                entry.sttMs = Int(o.seconds * 1000)
                entry.confidence = Double(o.confidence)
            }
        }
        guard typed || phase == .session else { return false }
        var command = WakePhrase.strip(rawText)
        let addressed = typed || WakePhrase.startsWithWake(rawText)
        let language = Self.replyLanguage(mode: settings.language, heardUzbek: uzbek,
                                          said: command.isEmpty ? rawText : command, session: context.language)
        if !typed, Self.outsideMode(settings.language, said: command) { outside = true }
        entry.transcript = rawText
        // Uzbek (owner 2026-11-14): the request goes on in his Uzbek — the rules know the quick commands, the AI the
        // rest, in one request (the separate reading into English went on 2026-12-14: it cost ~1 s a command). Number
        // words become digits in code first; the reply comes in Uzbek, in its own voice.
        if uzbek { command = UzbekNumbers.digits(in: command) }
        // "Switch to Russian" / "o'zbekchaga o't": the language changes before anything else is done with the words.
        if let target = voiceSwitch ?? LanguageSwitch.target(command) {
            let (spoken, reply) = switchLanguage(to: target)
            await say(spoken, language: reply, entry: &entry, from: endpointAt)
            return true
        }

        // 2. Is it for Aethera at all?
        if rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        // He talked over the reply and went on: one question, answered as a whole.
        if let whole = joinedWithCutOff(command) { command = whole }
        if !addressed, !spokenNow.isEmpty, Conversation.isEcho(heard: command, spoken: spokenNow) {
            Log.assistant.notice("dropped: own voice (echo)")
            logTurn(&entry, reply: nil, intent: "dropped:echo", from: endpointAt)
            return false
        }
        if Conversation.isStop(command) {
            // Immediate, not queued: silence now, drop answers still coming. Actions already asked for still run.
            supersede(through: id)
            speaker.stop()
            model.state = .listening
            Log.assistant.notice("stop")
            logTurn(&entry, reply: nil, intent: "stop", from: endpointAt)
            return true
        }
        if Conversation.isDismiss(command) {
            supersede(through: id)
            speaker.stop()
            Log.assistant.notice("dismissed")
            logTurn(&entry, reply: nil, intent: "dismiss", from: endpointAt)
            endSession()
            return true
        }
        if Conversation.isClosing(command) {
            supersede(through: id)
            let bye = await line(.goodbye, language)
            context.remember(command, bye)  // so "why did you say …?" knows it said it (14:29)
            await say(bye, language: language, entry: &entry, from: endpointAt)
            endSession()
            return true
        }
        var routeText = Conversation.core(command)
        let ruled = RuleRouter.route(routeText) ?? ContextRouter.route(routeText, context: context)
        // Only in the follow-up window: the first words after Talk, and words that start with Aethera's name, are
        // meant for Aethera — a lone "Hello?" was dropped, nothing answered, and the session closed 8 s later (owner
        // 2026-11-15 14:42).
        if !addressed, sessionTurns > 0,
           Conversation.isStray(command) || Conversation.isFragment(command), ruled == nil {
            Log.assistant.notice("ignored: stray word")
            logTurn(&entry, reply: nil, intent: "dropped:stray", from: endpointAt)
            return false
        }
        if outside {  // before the rules too: an English "open YouTube" in Russian mode is not run
            // Another language than the mode's: no answer, no action — only "didn't understand" (owner 2026-11-14).
            touchSession()
            await previous?.value
            guard typed || phase == .session else { return true }
            entry.intent = "dropped:outside-language"
            Log.assistant.notice("outside the language mode: \(self.settings.language.rawValue, privacy: .public)")
            await say(LanguageSwitch.notUnderstood(settings.language, reply: language), language: language,
                      entry: &entry, from: endpointAt, turn: id)
            return true
        }
        if ruled == nil, Conversation.isForeign(command) {
            // Words the speech model couldn't place: say so instead of answering a sentence nobody said.
            touchSession()
            await previous?.value
            guard typed || phase == .session else { return true }
            let missed = await brain.phrase(Persona.didNotCatch(context.language ?? language), userSaid: "",
                                            previous: lastSpoken, language: context.language ?? language)
            entry.intent = "dropped:foreign"
            await say(missed, language: context.language ?? language, entry: &entry, from: endpointAt, turn: id)
            return true
        }
        // Inside a conversation everything the owner says counts. A text/timing gate ("chat 6 s after the last reply
        // is not for Aethera") dropped his real, slow sentences (2026-11-13 01:28) — javis-os removed theirs for the
        // same reason. The session itself ends after `sessionIdle` without an exchange.
        sessionTurns += 1
        context.language = language
        supersede(through: id - 1)
        overtakenThrough = max(overtakenThrough, id - 1)
        touchSession()
        // He has gone on: an older answer still being said gives way, or this sentence waits for all of it (8.8 s to the
        // first sound, owner 2026-12-15). Not for words that could be the voice's own.
        if !typed, let old = answering, old.id < id, Conversation.isInterruption(heard: command, spoken: ownWords) {
            Log.assistant.notice("an older answer gives way to the next sentence")
            setCutOff(old.question)
            speaker.stop()
        }

        // 3. Act — strictly after the previous turn.
        await previous?.value
        guard typed || phase == .session else { return true }
        // Two sentences that were one thought: the first one's answer was cut, or never started, on account of this one.
        if command != lastJoined, let whole = joinedWithCutOff(command) {
            command = whole
            routeText = Conversation.core(command)
        }
        cutOff = nil
        if command.isEmpty {
            // Just "Aethera" and a pause: acknowledge, keep listening.
            if id > supersededThrough {
                await say(await line(.ack, language), language: language, entry: &entry, from: endpointAt)
            }
            return true
        }
        if let switched = Conversation.languageSwitch(command) {
            context.language = switched
            let facts = switched == .russian ? "From now on you speak Russian with the user." :
                "From now on you speak English with the user."
            let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: switched)
            await say(spoken, language: switched, entry: &entry, from: endpointAt)
            return true
        }
        if let line = Persona.smallTalk(command, language) {
            rememberExchange(command, line)
            await say(line, language: language, entry: &entry, from: endpointAt, turn: id, answers: command)
            return true
        }
        if Conversation.asksForSkillList(command) {
            let spoken = SelfKnowledge.spokenSkills(language)
            rememberExchange(command, spoken)
            await say(spoken, language: language, entry: &entry, from: endpointAt, turn: id, answers: command)
            return true
        }
        if Conversation.isRepeatRequest(command), !lastSpoken.isEmpty {
            await say(lastSpoken, language: language, entry: &entry, from: endpointAt, turn: id, answers: command)
            return true
        }
        // A plain question about the time or the date is answered from the clock as it is, with no AI request.
        if let now = SmallTalk.clock(command, language) {
            rememberExchange(command, now)
            await say(now, language: language, entry: &entry, from: endpointAt, turn: id, answers: command)
            return true
        }
        // Greetings and longer questions about now: facts from the clock, never routed (time questions went to
        // weather) — then said in Aethera's own words like every other result.
        if let facts = SmallTalk.reply(command, language) {
            let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            rememberExchange(command, spoken)
            await say(spoken, language: language, entry: &entry, from: endpointAt, turn: id, answers: command)
            return true
        }
        if !vadSpeaking { model.state = .thinking }
        let routeStart = ContinuousClock.now
        let inUzbek = Self.requestInUzbek(heard: uzbek, mode: settings.language)
        var intent: Intent
        var draft: (gate: AnswerDraft, task: Task<String, Never>)?
        if RuleRouter.route(routeText) == nil, Conversation.isAboutAethera(routeText) {
            intent = Intent(tool: .answer, args: [command])  // about Aethera itself: an answer, never a computer command
        } else if let follow = ContextRouter.route(routeText, context: context) {
            intent = follow
            hits.append("context")
        } else {
            // Only the AI can tell a question from a command here, so the answer is started beside the route (the route's
            // request goes first: this task runs at the next await) and dropped if a command was meant.
            if !typed, id > supersededThrough, RuleRouter.route(routeText) == nil {
                draft = startAnswer(command, language: language, turn: id)
            }
            do {
                let r = try await brain.route(routeText, previous: Conversation.isFollowUp(routeText)
                                              ? context.lastAction.map { ($0.said, $0.intent) } : nil)
                intent = Self.unlessNoise(r.intent, said: routeText, command: command, uzbek: inUzbek)
                if let held = r.held ?? (intent.tool == r.intent.tool ? nil : r.intent.tool) {
                    hits.append("held:" + held.rawValue)  // in the log: an action the AI picked and nobody did
                }
            } catch {
                if let draft { drop(draft, turn: id) }
                // No AI connected, or it can't be reached: say which, never a guess.
                await say(Persona.aiTrouble(error, language), language: language, entry: &entry, from: endpointAt, turn: id)
                return true
            }
        }
        entry.routeMs = SelfTest.ms(routeStart.duration(to: .now))
        entry.intent = Self.json(intent)
        // Remember the site and query for follow-ups. The router gives "youtube.com" (no scheme → no host), so resolve
        // it the way the runner does — before, "open YouTube" never set the site and follow-ups searched Google.
        if intent.tool == .browserOpen, let url = SiteResolver.url(for: intent.arg(0) ?? routeText), url.host != nil {
            context.lastSite = url
            if let q = SiteResolver.searchQuery(url) { context.lastQuery = q }
        }
        if intent.tool == .webSearch, let q = intent.arg(0) {
            context.lastSite = SiteResolver.search(q)
            context.lastQuery = q
        }
        if intent.tool != .answer { context.lastAction = (intent, routeText) }
        if intent.tool != .answer, let started = draft { drop(started, turn: id) }

        let reply: String
        var actionFacts = ""
        if intent.tool == .answer {
            guard id > supersededThrough else {  // the user already moved on: don't think about it
                if let draft { drop(draft, turn: id) }
                unanswered(command, heard: "", turn: id)
                logTurn(&entry, reply: nil, intent: nil, from: endpointAt)
                return true
            }
            if typed {
                let answerContext = await fullContext(for: command)
                let runner = self.runner
                let task = Task {
                    await runner.run(intent, command: command, language: language, answerContext: answerContext)
                }
                pendingAnswer = (id, task)
                reply = await task.value
            } else {
                // Spoken questions are said as they are written: the first sentence starts while the second is generated.
                // (Questions about the user's own things waited for a whole-answer number check until 2026-12-14.)
                let answer = draft ?? startAnswer(command, language: language, turn: id)
                answer.gate.release { [weak self] s in self?.speakEarly(s, asked: command, turn: id, language: language) }
                reply = await answer.task.value
            }
            if pendingAnswer?.id == id { pendingAnswer = nil }
        } else {
            // Actions are never cancelled — even if the user has already said something else. The runner returns
            // plain facts; the model says them in its own words (owner: "give a reference, don't hard-code").
            let facts = await runner.run(intent, command: command, language: language,
                                         heardUzbek: inUzbek)
            if id <= supersededThrough {
                reply = facts
            } else {
                reply = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            }
            actionFacts = facts
        }
        entry.output = hits.isEmpty ? "" : "spec=" + hits.joined(separator: "+")
        guard id > supersededThrough, typed || phase == .session else {  // typed: no voice session needed
            let early = earlySpeech?.id == id ? earlySpeech?.text ?? "" : ""
            if earlySpeech?.id == id { earlySpeech = nil }
            if answering?.id == id { answering = nil }
            if intent.tool == .answer { unanswered(command, heard: early, turn: id) }
            Log.assistant.notice("reply skipped: superseded")
            logTurn(&entry, reply: nil, intent: nil, from: endpointAt)
            return true
        }
        rememberExchange(command, reply)
        model.card = .result(for: intent.tool, spoken: reply, facts: actionFacts.isEmpty ? reply : actionFacts)
        await say(reply, language: language, entry: &entry, from: endpointAt, turn: id,
                  answers: intent.tool == .answer ? command : nil)
        return true
    }

    /// This sentence and the question he cut off, when they were one thought.
    private func joinedWithCutOff(_ command: String) -> String? {
        guard let whole = Self.joined(command, cutOff: cutOff) else { return nil }
        cutOff = nil
        lastJoined = whole
        Log.assistant.notice("joined with the question he cut off")
        return whole
    }

    /// A question whose answer gave way to his next sentence: it stays in the conversation, with as much of the answer
    /// as was heard, and may be the first half of what he says next.
    /// (Not after "stop" or the end of the conversation: that question is over.)
    private func unanswered(_ question: String, heard: String, turn id: Int) {
        guard id <= overtakenThrough else { return }
        context.remember(question, heard.isEmpty ? "(the user went on talking before the answer)" : heard)
        setCutOff(question)
    }

    /// Everything an answer may lean on: now, the conversation, and the memories that match the question.
    private func fullContext(for command: String) async -> String {
        var context = answerContext()
        let meaning = await meaning(of: command)
        let relevant = await relevantMemories(command, meaning: meaning)
        if !relevant.isEmpty { context += " · Relevant memories: " + relevant.joined(separator: "; ") }
        let earlier = await relatedEarlier(to: command, meaning: meaning)
        if !earlier.isEmpty { context += " · From earlier talks: " + earlier }
        if Conversation.isAboutAethera(command) || Conversation.isAbilityQuestion(command) {
            context += " · " + SelfKnowledge.full
        }
        return CommandBrain.fit(context)
    }

    /// Starts writing a spoken answer; nothing of it comes out until its gate is released. It is the turn's pending
    /// answer from the first moment, so "stop" or a new sentence cancels it while the route is still being decided.
    private func startAnswer(_ command: String, language: SpokenLanguage,
                             turn id: Int) -> (gate: AnswerDraft, task: Task<String, Never>) {
        let gate = AnswerDraft()
        let brain = self.brain
        let task = Task {
            defer { gate.close() }
            let context = await fullContext(for: command)
            do {
                return try await brain.answer(command, language: language, context: context, firstSentence: { s in
                    Task { @MainActor in gate.offer(s) }
                })
            } catch {
                return Persona.aiTrouble(error, language)
            }
        }
        pendingAnswer = (id, task)
        return (gate, task)
    }

    private func drop(_ draft: (gate: AnswerDraft, task: Task<String, Never>), turn id: Int) {
        draft.gate.close()
        draft.task.cancel()
        if pendingAnswer?.id == id { pendingAnswer = nil }
    }

    /// Background speech: a 1–3-word Latin fragment that shares no word with the tool the router picked is not a
    /// command ("Tua energetica" → battery, "Jim tagues" → weather, 2026-11-13 19:23) — it becomes an answer, which
    /// says it didn't catch that. "Quit Chrome" (shares "quit") and Russian commands are untouched. So is Uzbek: it
    /// shares no word with the English descriptions, and "Telegramni yop" was turned into a question (2026-12-15);
    /// `UzbekRequest` asks for its own words there.
    nonisolated static func unlessNoise(_ i: Intent, said: String, command: String, uzbek: Bool = false) -> Intent {
        if uzbek { return i }
        let words = said.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 3 }
        guard i.tool != .answer, said.split(separator: " ").count <= 3, RuleRouter.route(said) == nil,
              said.range(of: #"\p{Cyrillic}"#, options: .regularExpression) == nil else { return i }
        let described = Set(i.tool.promptDescription.lowercased().components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count >= 3 }.map { String($0.prefix(4)) })
        return words.contains(where: { described.contains(String($0.prefix(4))) }) ? i : Intent(tool: .answer, args: [command])
    }

    /// Replies of turns up to `id` are no longer wanted; an answer still being written for them is cancelled.
    private func supersede(through id: Int) {
        supersededThrough = max(supersededThrough, id)
        if let p = pendingAnswer, p.id <= id {
            p.task.cancel()
            pendingAnswer = nil
        }
    }

    private func turnFinished(accepted: Bool) {
        guard phase == .session else { return }
        if accepted, !settings.followUp, turnsInFlight == 0, !vadSpeaking {
            endSession()  // conversation mode off: one command per "Aethera"
            return
        }
        if !vadSpeaking, !speaker.isSpeaking { model.state = .listening }
    }

    /// Speaks a reply. In the log, total_ms = the user's words taken → the whole reply written; first_sound_ms = his last
    /// word → the first sound, what he really waits (≤ 1 s target).
    /// `turn`: not said at all once he has gone on to the next sentence. `answers`: the question this is the answer to —
    /// his next sentence may cut it short; an action's confirmation has none.
    func say(_ text: String, language: SpokenLanguage, entry: inout EventLog.Entry,
                     from endpointAt: ContinuousClock.Instant, turn: Int? = nil, answers question: String? = nil) async {
        if let turn, turn <= supersededThrough, entry.kind != "typed" {
            logTurn(&entry, reply: nil, intent: nil, from: endpointAt)
            return
        }
        if let turn, let question { answering = (turn, question) }
        defer { if let turn, answering?.id == turn { answering = nil } }
        model.state = .result(text)
        let row = logTurn(&entry, reply: text, intent: nil, from: endpointAt)
        lastSpoken = text
        if entry.kind == "typed" {  // typed in the window: the answer goes back there, not to the speaker
            typedWaiter?.resume(returning: text)
            typedWaiter = nil
            if phase != .session {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(4))
                    guard let self, self.phase != .session, self.model.state == .result(text) else { return }
                    self.model.state = .idle
                }
            }
            return
        }
        var sound: ContinuousClock.Instant?
        if let turn, let early = earlySpeech, early.id == turn {
            // The first sentence is already playing: let it finish, then say the rest — unless the user cut in.
            earlySpeech = nil
            sound = await early.task.value
            if speaker.interruptions == early.mark {
                let rest = Self.remainder(of: text, after: early.text)
                if !rest.isEmpty { await speaker.say(rest, language: language) }
            }
        } else {
            sound = await speaker.say(text, language: language)
        }
        lastSpokenAt = .now
        touchSession()
        if let sound { noteFirstSound(sound, holdMs: entry.holdMs ?? 0, from: endpointAt, row: row) }
    }

    /// Numbers only: the delay the user heard, in the turn's row and the system log.
    private func noteFirstSound(_ sound: ContinuousClock.Instant, holdMs: Int, from endpointAt: ContinuousClock.Instant,
                                row: Task<Int64?, Never>) {
        let ms = Self.heardDelay(endpointToSound: SelfTest.ms(endpointAt.duration(to: sound)), holdMs: holdMs)
        Log.assistant.notice("first sound \(ms) ms after the last word (extra wait \(holdMs))")
        let log = self.log
        Task { if let id = await row.value { await log?.setFirstSound(ms, id: id) } }
    }

    /// The user's last word → the first sound: the closing silence and the extra wait came before the words were taken.
    nonisolated static func heardDelay(endpointToSound: Int, holdMs: Int) -> Int {
        endpointToSound + holdMs + Int((SpeechEndpointer.closingSilence * 1000).rounded())
    }

    /// Starts speaking an answer's first sentence while the model is still writing the second.
    func speakEarly(_ sentence: String, asked question: String, turn id: Int, language: SpokenLanguage) {
        guard id > supersededThrough, phase == .session, earlySpeech == nil, !speaker.isSpeaking else { return }
        model.state = .result(sentence)
        lastSpoken = sentence
        answering = (id, question)
        let playing = Task { () -> ContinuousClock.Instant? in
            let sound = await speaker.say(sentence, language: language)
            lastSpokenAt = .now
            return sound
        }
        earlySpeech = (id, question, sentence, playing, speaker.interruptions)
    }

    /// What is left to say once `spoken` (the first sentence) has been said.
    nonisolated static func remainder(of full: String, after spoken: String) -> String {
        let f = full.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        if f.hasPrefix(s) { return String(f.dropFirst(s.count)).trimmingCharacters(in: .whitespacesAndNewlines) }
        // Wording differs slightly (cleanup): drop as many leading sentences as were spoken.
        let parts = f.split(separator: " ")
        let n = s.split(separator: " ").count
        return parts.count > n ? parts.dropFirst(n).joined(separator: " ") : ""
    }

    /// Returns the row being written (its id, nil if it failed).
    @discardableResult
    private func logTurn(_ entry: inout EventLog.Entry, reply: String?, intent: String?,
                         from endpointAt: ContinuousClock.Instant) -> Task<Int64?, Never> {
        entry.reply = reply
        if let intent { entry.intent = intent }
        entry.totalMs = SelfTest.ms(endpointAt.duration(to: .now))
        let e = entry
        let row = Task { [log] in try? await log?.append(e) }
        guard reply != nil else { return row }
        Log.assistant.notice("reply after \(e.totalMs) ms (stt \(e.sttMs), route \(e.routeMs)) \(e.output, privacy: .public)")
        return row
    }
}
