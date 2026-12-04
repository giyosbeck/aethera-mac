import AppKit

/// One utterance inside a session ("turn").
///
/// Transcription starts at once for every utterance (in parallel); acting happens strictly in order on
/// `turnChain`, so "open YouTube" → "search lo-fi" runs in that order and the second one sees the first's site.
/// A newer accepted utterance supersedes older ones: their answers are cancelled and their replies not spoken,
/// but their actions still run — interrupting never undoes what the user asked for.
extension AssistantController {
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
                     knownConfidence: Float? = nil) {
        model.card = nil  // the user said something new: the last card has had its moment
        let afterWake = wakeTurnPending  // this utterance holds the wake word (see WakePhrase.stripFuzzy)
        wakeTurnPending = false
        turnCounter += 1
        let id = turnCounter
        turnsInFlight += 1
        let previous = turnChain
        let endpointAt = ContinuousClock.now
        // The Mac's own audio of the same moment, taken now — the turn may run later, behind earlier ones.
        let computer = typed ? nil : computerAudio(seconds: Double(samples.count) / 16_000 + 0.5)
        if !typed, phase == .session { conversationAudio(true) }  // he has finished the sentence: safe to restart
        turnChain = Task { [weak self] in
            let accepted = await self?.runTurn(id: id, samples: samples, knownText: knownText, harvest: harvest,
                                               after: previous, endpointAt: endpointAt, afterWake: afterWake,
                                               computer: computer, typed: typed,
                                               knownConfidence: harvest?.confidence ?? knownConfidence) ?? false
            harvest?.discard()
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
    private func runTurn(id: Int, samples: [Float], knownText: String?, harvest: Speculator.Harvest?,
                         after previous: Task<Void, Never>?, endpointAt: ContinuousClock.Instant,
                         afterWake: Bool = false, computer: [Float]? = nil, typed: Bool = false,
                         knownConfidence: Float? = nil) async -> Bool {
        var entry = EventLog.Entry(kind: typed ? "typed" : "jarvis",
                                   app: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                                   transcript: "", output: "", audioMs: samples.count / 16, sttMs: 0, insertMs: 0,
                                   totalMs: 0, confidence: 0,
                                   audioFile: !typed && settings.dataLevel.keepsAudio && !offRecord
                                       ? AudioArchive.save(samples, sampleRate: AudioRecorder.sampleRate) : nil)
        var hits: [String] = []
        // Aethera's words as the mic could hear them now (it may still be talking, or have just stopped).
        let spokenNow = speaker.isSpeaking ? speaker.currentText
            : (Date.now.timeIntervalSince(lastSpokenAt) < 3 ? lastSpoken : "")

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
        var addressed = typed || WakePhrase.startsWithWake(rawText)
        if afterWake, !addressed {
            let fuzzy = WakePhrase.stripFuzzy(rawText)
            if fuzzy.matched { command = fuzzy.text; addressed = true }
        }
        let language = Self.replyLanguage(mode: settings.language, uzbekReply: settings.uzbekReply, heardUzbek: uzbek,
                                          said: command.isEmpty ? rawText : command, session: context.language)
        if !typed, Self.outsideMode(settings.language, said: command) { outside = true }
        entry.transcript = rawText
        // Uzbek (owner 2026-11-14): the 4B reads it into English for everything below — yes/no, routing, answers —
        // the reply comes in the language he chose, and the words to send or note stay in his Uzbek.
        var uzbekSaid: String?
        var uzbekPayload: String?
        if uzbek, !command.isEmpty {
            if let reading = await brain.readUzbek(command) {
                uzbekSaid = command
                uzbekPayload = reading.payload
                command = reading.command
                hits.append("uzbek")
                Log.assistant.notice("uzbek turn read (payload kept: \(reading.payload != nil))")
            }
        }
        // "Switch to Russian" / "o'zbekchaga o't": the language changes before anything else is done with the words.
        if let target = voiceSwitch ?? LanguageSwitch.target(command) ?? uzbekSaid.flatMap(LanguageSwitch.target) {
            let (spoken, reply) = switchLanguage(to: target)
            await say(spoken, language: reply, entry: &entry, from: endpointAt)
            return true
        }

        // 2. Is it for Aethera at all?
        if rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if let whole = Self.joined(command, cutOff: cutOff) {
            // He talked over the reply and went on: one question, answered as a whole.
            cutOff = nil
            command = whole
            lastJoined = whole
            Log.assistant.notice("joined with the question he cut off")
        }
        if !addressed, !spokenNow.isEmpty, Conversation.isEcho(heard: command, spoken: spokenNow) {
            Log.assistant.notice("dropped: own voice (echo)")
            logTurn(&entry, reply: nil, intent: "dropped:echo", from: endpointAt)
            return false
        }
        // A video or a call on the Mac's speakers: the same words are in its own audio of that moment.
        if await cameFromComputer(computer, heard: command.isEmpty ? rawText : command) {
            Log.assistant.notice("dropped: came from the computer's own audio")
            logTurn(&entry, reply: nil, intent: "dropped:computer", from: endpointAt)
            return false
        }
        // A question is waiting for yes/no ("Move 3 files to the Trash?"): decided here, before any other rule — "no"
        // would otherwise be a goodbye and a lone "yes" a stray word.
        if let pending = pendingConfirmation {
            pendingConfirmation = nil
            if Date.now < pending.expires, Conversation.isYes(command) || Conversation.isNo(command) {
                let yes = Conversation.isYes(command)
                let facts = yes ? await pending.run() : "Cancelled — nothing was done."
                let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
                model.card = .settled(yes: yes, facts: facts, spoken: spoken)
                await say(spoken, language: language, entry: &entry, from: endpointAt)
                return true
            }
        }
        // The message text was asked for: this utterance is it (unless the owner cancels).
        var textForSend: Intent?
        if let ps = pendingSend {
            pendingSend = nil
            if Date.now < ps.expires, !Conversation.isNo(command), !Conversation.isStop(command), !Conversation.isClosing(command) {
                textForSend = Intent(tool: ps.tool, args: [ps.who, uzbekSaid ?? command])  // his own words, as said
            }
        }
        // "A short summary or a full report?" was asked: this utterance answers it (or narrows the request).
        switch takeResearchReply(command) {
        case .start(let topic, let request, let depth):
            startResearch(topic: topic, request: request, depth: depth, language: language)
            let spoken = await brain.phrase(Self.researchStarted(topic, depth: depth), userSaid: command,
                                            previous: lastSpoken, language: language)
            rememberExchange(command, spoken)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        case .cancelled:
            let spoken = await brain.phrase("Okay, no research.", userSaid: command, previous: lastSpoken,
                                            language: language)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        case .other, nil:
            break  // not an answer: the words go on as a normal request
        }
        if let send = textForSend {
            let facts = await sendTurn(send, said: command, trusted: true)
            let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }
        // The agent asked something ("which one?"): a short answer like "the first" must reach it, not be dropped as stray.
        if waitingAgent != nil, !Conversation.isClosing(command), answerAgent(command, language: language) {
            await say(await brain.phrase("Carrying on with that.", userSaid: command, previous: lastSpoken,
                                         language: language), language: language, entry: &entry, from: endpointAt)
            return true
        }
        // The missing time for a reminder, said on its own ("at 5", "завтра в 9") — or "no time" for an undated one.
        var filledSlot: Intent?
        if let slot = pendingSlot {
            pendingSlot = nil
            if Date.now < slot.expires {
                let task = slot.intent.arg(1) ?? ""
                if TimeParser.date(command) != nil { filledSlot = Intent(tool: .reminderCreate, args: [command, task]) }
                else if Conversation.isNo(command) || command.lowercased().range(of: #"(no time|any ?time|без времени|когда угодно)"#,
                                                                                options: .regularExpression) != nil {
                    filledSlot = Intent(tool: .reminderCreate, args: ["", task])
                }
            }
        }
        if currentResearch != nil, Self.researchTalk(command) == .status, let status = researchStatus() {
            let spoken = await brain.phrase(status, userSaid: command, previous: lastSpoken, language: language)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }
        if command.range(of: Self.stopResearchRE, options: [.regularExpression, .caseInsensitive]) != nil
            || Self.researchTalk(command) == .stop, stopResearch() {
            let spoken = await brain.phrase("Stopped the research.", userSaid: command, previous: lastSpoken,
                                            language: language)
            model.card = NotchCard(kind: .result, symbol: "magnifyingglass", title: spoken)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }
        if filledSlot == nil, Conversation.isStop(command) {
            // Immediate, not queued: silence now, drop answers still coming. Actions already asked for still run —
            // except a web job of the agent, which stops at its next step.
            supersede(through: id)
            speaker.stop()
            stopAgent()
            model.state = .listening
            Log.assistant.notice("stop")
            logTurn(&entry, reply: nil, intent: "stop", from: endpointAt)
            return true
        }
        if filledSlot == nil, Conversation.isDismiss(command) {
            supersede(through: id)
            speaker.stop()
            stopAgent()
            Log.assistant.notice("dismissed")
            logTurn(&entry, reply: nil, intent: "dismiss", from: endpointAt)
            endSession()
            return true
        }
        if filledSlot == nil, Conversation.isClosing(command) {
            supersede(through: id)
            let bye = await line(.goodbye, language)
            context.remember(command, bye)  // so "why did you say …?" knows it said it (14:29)
            await say(bye, language: language, entry: &entry, from: endpointAt)
            endSession()
            return true
        }
        let routeText = Conversation.core(command)
        let ruled = RuleRouter.route(routeText) ?? ContextRouter.route(routeText, context: context)
        // Only in the follow-up window: the first words after Talk or the wake word are meant for Aethera — a lone
        // "Hello?" was dropped, nothing answered, and the session closed 8 s later (owner 2026-11-15 14:42).
        if filledSlot == nil, !addressed, sessionTurns > 0,
           Conversation.isStray(command) || Conversation.isFragment(command), ruled == nil {
            Log.assistant.notice("ignored: stray word")
            logTurn(&entry, reply: nil, intent: "dropped:stray", from: endpointAt)
            return false
        }
        if filledSlot == nil, outside {  // before the rules too: an English "open YouTube" in Russian mode is not run
            // Another language than the mode's: no answer, no action — only "didn't understand" (owner 2026-11-14).
            touchSession()
            await previous?.value
            guard typed || phase == .session else { return true }
            entry.intent = "dropped:outside-language"
            Log.assistant.notice("outside the language mode: \(self.settings.language.rawValue, privacy: .public)")
            await say(LanguageSwitch.notUnderstood(settings.language, reply: language), language: language,
                      entry: &entry, from: endpointAt)
            return true
        }
        if filledSlot == nil, ruled == nil, Conversation.isForeign(command) {
            // Words the speech model couldn't place: say so instead of answering a sentence nobody said.
            touchSession()
            await previous?.value
            guard typed || phase == .session else { return true }
            let missed = await brain.phrase(Persona.didNotCatch(context.language ?? language), userSaid: "",
                                            previous: lastSpoken, language: context.language ?? language)
            entry.intent = "dropped:foreign"
            await say(missed, language: context.language ?? language, entry: &entry, from: endpointAt)
            return true
        }
        // Inside a conversation everything the owner says counts. A text/timing gate ("chat 6 s after the last reply
        // is not for Aethera") dropped his real, slow sentences (2026-11-13 01:28) — javis-os removed theirs for the
        // same reason. The session itself ends after `sessionIdle` without an exchange.
        sessionTurns += 1
        context.language = language
        supersede(through: id - 1)
        touchSession()

        // 3. Act — strictly after the previous turn.
        await previous?.value
        guard typed || phase == .session else { return true }
        if command.isEmpty {
            // Just "Aethera" and a pause: acknowledge, keep listening.
            if id > supersededThrough {
                await say(await line(.ack, language), language: language, entry: &entry, from: endpointAt)
            }
            return true
        }
        if command.range(of: Self.doItYourselfRE, options: [.regularExpression, .caseInsensitive]) != nil,
           let previous = context.lastExchange?.user {
            startAgent(previous, language: language)
            await say(await brain.phrase("Working on it in your browser window; the notch shows each step.",
                                         userSaid: command, previous: lastSpoken, language: language),
                      language: language, entry: &entry, from: endpointAt)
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
            await say(line, language: language, entry: &entry, from: endpointAt)
            return true
        }
        if Conversation.asksForSkillList(command) {
            let spoken = SelfKnowledge.spokenSkills(language)
            rememberExchange(command, spoken)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }
        if Conversation.isRepeatRequest(command), !lastSpoken.isEmpty {
            await say(lastSpoken, language: language, entry: &entry, from: endpointAt)
            return true
        }
        // Time, date, location, greetings: facts from the clock and Location Services, never routed (time questions
        // went to weather) — then said in Aethera's own words like every other result.
        let location = LocationProvider.shared
        if let facts = SmallTalk.reply(command, language, place: location.lastCity, locationOn: location.isAllowed) {
            let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            rememberExchange(command, spoken)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }
        if !vadSpeaking { model.state = .thinking }
        let routeStart = ContinuousClock.now
        var intent: Intent
        if filledSlot == nil, RuleRouter.route(routeText) == nil, Conversation.isAboutAethera(routeText) {
            intent = Intent(tool: .answer, args: [command])  // about Aethera itself: an answer, never a computer command
        } else if let filledSlot {
            intent = filledSlot
            hits.append("slot")
        } else if let follow = ContextRouter.route(routeText, context: context) {
            intent = follow
            hits.append("context")
        } else if !Conversation.isFollowUp(routeText), let speculative = harvest?.routed(for: command),
                  let r = try? await speculative.value {
            intent = Self.unlessNoise(r.intent, said: routeText, command: command)
            hits.append("route")
        } else if let r = try? await brain.route(routeText, previous: Conversation.isFollowUp(routeText)
                    ? context.lastAction.map { ($0.said, $0.intent) } : nil) {
            intent = Self.unlessNoise(r.intent, said: routeText, command: command)
        } else {
            let missed = await brain.phrase(Persona.didNotCatch(language), userSaid: command, previous: lastSpoken,
                                            language: language)
            await say(missed, language: language, entry: &entry, from: endpointAt)
            return true
        }
        intent = UzbekCommand.withPayload(intent, uzbekPayload)  // an Uzbek message goes out in Uzbek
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

        if intent.tool == .fileTrash {
            // Destructive: list what would go, ask, and act only on a "yes" in the next turn (code, not the model).
            let what = intent.arg(0) ?? routeText
            let urls = ComputerActions.trashCandidates(what, intent.arg(1) ?? routeText)
            let facts: String
            if urls.isEmpty {
                facts = "Found nothing matching \(FileFinder.keywords(what).joined(separator: " ")) to move to the Trash."
            } else {
                pendingConfirmation = ({ ComputerActions.trash(urls) }, Date.now.addingTimeInterval(20))
                let names = urls.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
                facts = "About to move \(urls.count) items to the Trash: \(names). Ask the user to confirm, yes or no?"
            }
            let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            showQuestion(spoken, symbol: "trash.fill", items: urls.prefix(4).map(\.lastPathComponent))
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }

        if intent.tool == .agentTask {
            startAgent(intent.arg(0) ?? command, language: language)
            let spoken = await brain.phrase("Working on it in your browser window; the notch shows each step.",
                                            userSaid: command, previous: lastSpoken, language: language)
            rememberExchange(command, spoken)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }
        if intent.tool == .research {
            let topic = intent.arg(0).flatMap { $0.isEmpty ? nil : $0 } ?? routeText
            let spoken: String
            if let running = model.research {
                // One research at a time, never replaced without asking (14:57 a stray sentence replaced Bridge II).
                if Self.sameOrNoTopic(topic, running: running.topic), let status = researchStatus() {
                    spoken = await brain.phrase(status, userSaid: command, previous: lastSpoken, language: language)
                } else {
                    let depth = Self.researchDepth(command) ?? .detailed
                    pendingConfirmation = ({ [weak self] in
                        self?.startResearch(topic: topic, request: command, depth: depth, language: language)
                        return Self.researchStarted(topic, depth: depth)
                    }, Date.now.addingTimeInterval(30))
                    spoken = await brain.phrase("Still researching \(running.topic). Ask: stop it and research \(topic) instead, yes or no?",
                                                userSaid: command, previous: lastSpoken, language: language)
                    showQuestion(spoken, symbol: "magnifyingglass")
                }
            } else if let depth = Self.researchDepth(command) {
                startResearch(topic: topic, request: command, depth: depth, language: language)
                spoken = await brain.phrase(Self.researchStarted(topic, depth: depth), userSaid: command,
                                            previous: lastSpoken, language: language)
            } else {
                spoken = await askResearchDepth(topic: topic, request: command, language: language)
            }
            rememberExchange(command, spoken)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }
        if intent.tool == .meetingNotes {
            await notesTurn(intent, command: command, language: language, entry: &entry, from: endpointAt)
            return true
        }
        if intent.tool == .dictationRecall {
            // The owner's own words come back unchanged — the model would shorten or reword them.
            let facts = await runner.run(intent, command: command, language: language)
            model.card = .result(for: .dictationRecall, spoken: facts, facts: facts)
            await say(facts, language: SpokenLanguage.detect(facts), entry: &entry, from: endpointAt)
            return true
        }
        if intent.tool == .telegramRead {
            // Message text is read out word for word — never given to the model (Telegram's API terms on AI use).
            let who = intent.arg(0) ?? routeText
            let text: String
            if !(await TelegramService.shared.ensureConnected()) {
                text = await brain.phrase("Reading Telegram needs Telegram connected first: Settings, Aethera, Telegram.",
                                          userSaid: command, previous: lastSpoken, language: language)
            } else {
                switch await TelegramService.shared.findContact(who) {
                case .one(let person): text = await TelegramService.shared.latest(from: person)
                case .several(let names): text = "Several contacts match: " + names.prefix(4).joined(separator: ", ") + "."
                case .none: text = await brain.phrase("No Telegram contact called \(who).", userSaid: command,
                                                      previous: lastSpoken, language: language)
                }
            }
            model.card = .result(for: .telegramRead, spoken: text, facts: text)
            await say(text, language: SpokenLanguage.detect(text), entry: &entry, from: endpointAt)
            return true
        }
        if intent.tool == .mailSend || intent.tool == .messageSend || intent.tool == .telegramSend {
            let facts = await sendTurn(intent, said: command)
            let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            showQuestion(spoken, symbol: NotchCard.symbol(for: intent.tool), detail: intent.arg(1))
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }

        // A reminder without a time: ask for it instead of saving an undated one (Leon's missing_params idea).
        if intent.tool == .reminderCreate, filledSlot == nil, TimeParser.date(intent.arg(0) ?? "") == nil,
           TimeParser.date(routeText) == nil {
            let task = intent.arg(1) ?? intent.arg(0) ?? routeText
            pendingSlot = (Intent(tool: .reminderCreate, args: ["", task]), Date.now.addingTimeInterval(20))
            let facts = "Reminder about \(task): ask the user when."
            let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }
        if [.memorySave, .memoryForget, .memoryRecall, .offRecord].contains(intent.tool) {
            let facts = await memoryTurn(intent, command: command)
            let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            rememberExchange(command, spoken)
            if !showQuestion(spoken, symbol: "brain") {
                model.card = .result(for: intent.tool, spoken: spoken, facts: facts)
            }
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }
        if intent.tool == .uiClick {
            let label = intent.arg(0) ?? routeText
            let facts: String
            if let target = await UIControl.find(label) {
                let risky = UIControl.isRisky(target.title) || UIControl.isRisky(label)
                if risky, target.ambiguous {
                    facts = "There is more than one \(target.title) in \(UIControl.frontAppName), so nothing was pressed; "
                        + "the user can say which one more exactly."
                } else if risky {
                    pendingConfirmation = ({ await UIControl.press(target) }, Date.now.addingTimeInterval(20))
                    facts = "About to press \(target.title) in \(UIControl.frontAppName). Ask the user to confirm, yes or no?"
                } else {
                    facts = await UIControl.press(target)
                }
            } else {
                facts = "Couldn't find \(label) in \(UIControl.frontAppName)."
            }
            let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            rememberExchange(command, spoken)
            if !showQuestion(spoken, symbol: "cursorarrow.click") {
                model.card = .result(for: .uiClick, spoken: spoken, facts: facts)
            }
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }
        if intent.tool == .uiKey, intent.arg(0) == "enter", UIControl.frontIsMessaging {
            // Enter in Telegram/Messages/Mail sends what is typed to other people: yes first, decided in code.
            pendingConfirmation = ({ UIControl.pressKey("enter") }, Date.now.addingTimeInterval(20))
            let facts = "Pressing Enter in \(UIControl.frontAppName) would send the message. Ask the user to confirm, yes or no?"
            let spoken = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            rememberExchange(command, spoken)
            showQuestion(spoken, symbol: "return")
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }

        let reply: String
        var actionFacts = ""
        // Live facts (prices, news, results): straight to a web lookup in Aethera's browser, then the answer from the page.
        if intent.tool == .answer, webLookupAllowed(command), Conversation.needsLiveFacts(command) {
            startAgent("Look this up on the web and answer it: \(command)", language: language)
            let spoken = await brain.phrase("You are looking it up on the web now; the answer follows in a moment.",
                                            userSaid: command, previous: lastSpoken, language: language)
            rememberExchange(command, spoken)
            await say(spoken, language: language, entry: &entry, from: endpointAt)
            return true
        }
        if intent.tool == .answer || intent.tool == .screenRead {
            guard id > supersededThrough else { return true }  // the user already moved on: don't think about it
            // A prepared answer was written in the detected language; skip it if the conversation's language won.
            let prepared = intent.tool == .answer && SpokenLanguage.detect(command) == language
                ? harvest?.answer(for: command) : nil
            if prepared != nil { hits.append("answer") }
            let runner = self.runner
            // Memories that match the question join the context (FTS, ~1 ms); a draft written without them is dropped.
            var context = answerContext()
            let meaning = await meaning(of: command)
            let relevant = await relevantMemories(command, meaning: meaning)
            if !relevant.isEmpty { context += " · Relevant memories: " + relevant.joined(separator: "; ") }
            let earlier = await relatedEarlier(to: command, meaning: meaning)
            if !earlier.isEmpty { context += " · From earlier talks: " + earlier }
            if Conversation.isAboutAethera(command) || Conversation.isAbilityQuestion(command) {
                context += " · " + SelfKnowledge.full
            }
            context = CommandBrain.fit(context)
            // Plain questions are spoken as they are written: the first sentence starts while the second is
            // generated. Not for questions about the user's own things — those are checked whole first (below).
            let streams = !typed && intent.tool == .answer && prepared == nil && !Conversation.isAboutOwnStuff(command)
            // Cloud (when on): the question goes out alone with the time and city — never memories, earlier talks
            // or the conversation; anything that needs them stays local. Slow or failed → the local model below.
            let cloudAsk = streams && settings.cloudEnabled && CloudPolicy.mayAnswer(
                relevantMemories: relevant.count, followUp: Conversation.isFollowUp(command) || !earlier.isEmpty,
                aboutAethera: Conversation.isAboutAethera(command) || Conversation.isAbilityQuestion(command),
                aboutOwnStuff: Conversation.isAboutOwnStuff(command))
            let place = LocationProvider.shared.contextLine()
            let brain = self.brain
            let task = Task {
                if cloudAsk, let a = await brain.cloudAnswer(command, language: language, place: place) {
                    Log.assistant.notice("answered by the cloud")
                    return a
                }
                if streams {
                    let a = try? await brain.answer(command, language: language, context: context, firstSentence: { s in
                        Task { @MainActor [weak self] in self?.speakEarly(s, turn: id, language: language) }
                    })
                    return a.flatMap { $0.isEmpty ? nil : $0 } ?? Persona.didNotCatch(language)
                }
                return await withTaskCancellationHandler {
                    await runner.run(intent, command: command, language: language, preparedAnswer: prepared,
                                     answerContext: context)
                } onCancel: {
                    prepared?.cancel()
                }
            }
            pendingAnswer = (id, task)
            let answered = await task.value
            if pendingAnswer?.id == id { pendingAnswer = nil }
            if Conversation.isAboutOwnStuff(command),
               Conversation.hasUnsupportedNumber(answered, evidence: context + " " + command) {
                // A number about the user's own files/mail/calendar that no tool produced is made up: say so instead.
                Log.assistant.notice("answer dropped: unchecked number about the user's things")
                reply = await brain.phrase("That hasn't been checked; offer to check it (for files: ask to count them).",
                                           userSaid: command, previous: lastSpoken, language: language)
            } else if intent.tool == .answer, webLookupAllowed(command), Conversation.isQuestion(command),
                      Conversation.saysUnknown(answered) {
                // "I don't know" is not the end: look it up and come back with the answer.
                startAgent("Look this up on the web and answer it: \(command)", language: language)
                let more = await brain.phrase("You'll look it up on the web now.", userSaid: command, previous: answered,
                                              language: language)
                reply = answered + " " + more
            } else {
                reply = answered
            }
        } else {
            // Actions are never cancelled — even if the user has already said something else. The runner returns
            // plain facts; the model says them in its own words (owner: "give a reference, don't hard-code").
            var action = intent
            if intent.tool == .notesCreate, intent.arg(0) == RuleRouter.conversationNote {
                action = Intent(tool: .notesCreate, args: [await conversationNote() ?? ""])
            }
            let facts = action.arg(0)?.isEmpty == true ? "There is nothing in this conversation to write down yet."
                : await runner.run(action, command: command, language: language)
            if id <= supersededThrough {
                reply = facts
            } else if settings.cloudEnabled, CloudPolicy.mayPhrase(action.tool),
                      let cloud = await brain.cloudPhrase(facts, userSaid: command, previous: lastSpoken,
                                                          language: language) {
                reply = cloud  // only results with nothing private in them (CloudPolicy.phraseTools)
                hits.append("cloud")
            } else {
                reply = await brain.phrase(facts, userSaid: command, previous: lastSpoken, language: language)
            }
            actionFacts = facts
        }
        entry.output = hits.isEmpty ? "" : "spec=" + hits.joined(separator: "+")
        guard id > supersededThrough, typed || phase == .session else {  // typed: no voice session needed
            if earlySpeech?.id == id { earlySpeech = nil }
            Log.assistant.notice("reply skipped: superseded")
            logTurn(&entry, reply: nil, intent: nil, from: endpointAt)
            return true
        }
        rememberExchange(command, reply, archive: intent.tool != .screenRead)  // screen text is never kept
        model.card = .result(for: intent.tool, spoken: reply, facts: actionFacts.isEmpty ? reply : actionFacts)
        await say(reply, language: language, entry: &entry, from: endpointAt, turn: id)
        return true
    }

    /// Email / iMessage: find the one contact, read back who and what, send only on the next turn's yes (code decides,
    /// never the model). Nothing is sent when the contact is unclear or the text is empty.
    private func sendTurn(_ intent: Intent, said: String, trusted: Bool = false) async -> String {
        let mail = intent.tool == .mailSend
        let telegram = intent.tool == .telegramSend
        // The person must come from the owner's words: with none said, the router made up "Сэр" and Aethera found
        // "Sardor Service" (2026-11-13 18:18). A follow-up ("Telegram") keeps the person of the message before it.
        var intent = intent
        var trusted = trusted
        // "Отправь через телеграм, как я уже сказал" — the request said just before (the router made up "Сержант").
        if !trusted, !(intent.arg(0).map { Self.isNamed($0, in: said) } ?? false),
           let earlier = context.history.suffix(3).reversed().lazy.compactMap({ RuleRouter.send($0.user) }).first,
           earlier.arg(0) != nil {
            intent = Intent(tool: intent.tool == .telegramSend ? .telegramSend : earlier.tool, args: earlier.args)
            trusted = true
        }
        let named = intent.arg(0).map { trusted || Self.isNamed($0, in: said) || ContextRouter.isTelegramFollowUp(said) } ?? false
        let who = named ? (intent.arg(0) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let given = (intent.arg(1) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // The command itself is not the message ("Sent a message to my daughter" was sent to her, 19:08).
        let text = !trusted && Self.isCommandEcho(given, who: who) ? "" : given
        let kind = mail ? "email" : telegram ? "Telegram message" : "message"
        if telegram, !who.isEmpty, await TelegramService.shared.ensureConnected() {
            // Full connection: the person comes from Telegram's own contacts (Mac Contacts may not have them).
            switch await TelegramService.shared.findContact(who) {
            case .none:
                return who.isEmpty ? "Ask the user who the Telegram message is for."
                    : "Found no one named \(who) in Telegram; nothing was sent."
            case .several(let names):
                return "Several Telegram contacts match \(who): \(names.prefix(4).joined(separator: ", ")). Nothing was "
                    + "sent; ask the user which one."
            case .one(let person):
                pendingConfirmation = ({ await TelegramService.shared.send(text, to: person) }, Date.now.addingTimeInterval(20))
                return "About to send a Telegram message to \(person.name) saying: \(text). Ask the user to confirm, yes or no?"
            }
        }
        if telegram, !TelegramActions.installed { return "Telegram isn't installed on this Mac, so nothing was sent." }
        guard !who.isEmpty else { return "Ask the user who the \(kind) is for." }
        guard !text.isEmpty else {
            pendingSend = (intent.tool, who, Date.now.addingTimeInterval(30))
            return "Ask the user what the \(kind) to \(who) should say."
        }
        // Email through Gmail directly: the address comes from the owner's own mail (Mac Contacts are empty).
        if mail, GmailDirect.isSetUp {
            let found: (name: String, address: String)? = who.contains("@") ? (who, who) : await GmailDirect.address(of: who)
            if let found {
                pendingConfirmation = ({ await GmailDirect.send(to: found.address, text: text) }, Date.now.addingTimeInterval(20))
                return "About to email \(found.name) (\(found.address)) from Gmail saying: \(text). Ask the user to confirm, yes or no?"
            }
        }
        // Messages go through Telegram first — that is where the owner's people are; Mac Contacts and iMessage only
        // when Telegram isn't connected or has no such person (owner 2026-11-13: "nobody uses Mac Contacts").
        if !mail, !telegram, let offer = await telegramOffer(who: who, text: text) { return offer }
        switch await ContactsLookup.resolve(who, want: mail ? .email : .phone) {
        case .denied:
            if !mail, let offer = await telegramOffer(who: who, text: text) { return offer }
            return "Contacts permission is needed to find \(who); nothing was sent."
        case .none:
            // Not in the Mac's Contacts: Telegram is where the owner's people are ("my daughter" = his chat
            // "Nilufar Qizim", 2026-11-13). Never phrased with "called" — the model turned it into "I called Akmal".
            if !mail, let offer = await telegramOffer(who: who, text: text) { return offer }
            return "Found no one named \(who) in Contacts\(mail ? "" : " or Telegram"); nothing was sent."
        case .ambiguous(let names):
            return "Several contacts match \(who): \(names.prefix(4).joined(separator: ", ")). Nothing was sent; "
                + "ask the user which one."
        case .found(let name, let handle):
            pendingConfirmation = ({
                if telegram { return await TelegramActions.send(phone: handle, name: name, text: text) }
                return mail ? await ScriptActions.sendMail(to: handle, text: text)
                    : await ScriptActions.sendMessage(to: handle, text: text)
            }, Date.now.addingTimeInterval(20))
            return "About to send \(mail ? "an email" : telegram ? "a Telegram message" : "an iMessage") to \(name) "
                + "saying: \(text). Ask the user to confirm, yes or no?"
        }
    }

    /// Background speech: a 1–3-word Latin fragment that shares no word with the tool the router picked is not a
    /// command ("Tua energetica" → battery, "Jim tagues" → weather, 2026-11-13 19:23) — it becomes an answer, which
    /// says it didn't catch that. "Quit Chrome" (shares "quit") and Russian commands are untouched.
    nonisolated static func unlessNoise(_ i: Intent, said: String, command: String) -> Intent {
        let words = said.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 3 }
        guard i.tool != .answer, said.split(separator: " ").count <= 3, RuleRouter.route(said) == nil,
              said.range(of: #"\p{Cyrillic}"#, options: .regularExpression) == nil else { return i }
        let described = Set(i.tool.promptDescription.lowercased().components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count >= 3 }.map { String($0.prefix(4)) })
        return words.contains(where: { described.contains(String($0.prefix(4))) }) ? i : Intent(tool: .answer, args: [command])
    }

    /// The router's "text" is really the request: it starts with a send word or names the recipient
    /// ("Send message to my daughter please", "Sent a message to my daughter").
    nonisolated static func isCommandEcho(_ text: String, who: String) -> Bool {
        let t = text.lowercased()
        if t.range(of: #"^(uh |um |so |okay |ok |please )*(send|sent|write|text|message|tell|отправь|напиши|пошли|скинь|сообщение)\b"#,
                   options: .regularExpression) != nil { return true }
        if t.range(of: #"\b(message|сообщение) (to|для)\b|\b(through|via|in|в|по|через) (telegram|телеграм)"#,
                   options: .regularExpression) != nil { return true }
        let w = who.lowercased().replacingOccurrences(of: #"^(my|мой|моя) "#, with: "", options: .regularExpression)
        return !w.isEmpty && t.contains(w)
    }

    /// "my daughter" in "Send my daughter, how is she?"; "Акмал" in "Отправь Акмалу…" (a stem, any case ending).
    nonisolated static func isNamed(_ who: String, in said: String) -> Bool {
        let s = said.lowercased(), w = who.lowercased().replacingOccurrences(of: #"^(my|мой|моя|моей|моему) "#, with: "",
                                                                             options: .regularExpression)
        guard !w.isEmpty else { return false }
        if s.contains(w) { return true }
        let stem = String(w.prefix(max(3, w.count - 2)))
        let latin = Transliteration.toLatin(s).lowercased(), stemLatin = Transliteration.toLatin(stem).lowercased()
        return s.contains(stem) || latin.contains(stemLatin) || s.contains(Transliteration.toCyrillic(stem).lowercased())
    }

    /// The person on Telegram, asked about first (yes/no); nil when Telegram isn't connected or has no such person.
    private func telegramOffer(who: String, text: String) async -> String? {
        guard await TelegramService.shared.ensureConnected() else { return nil }
        switch await TelegramService.shared.findContact(who) {
        case .none: return nil
        case .several(let names):
            return "Several Telegram chats match \(who): \(names.prefix(4).joined(separator: ", ")). Nothing was sent; "
                + "ask the user which one."
        case .one(let person):
            pendingConfirmation = ({ await TelegramService.shared.send(text, to: person) }, Date.now.addingTimeInterval(20))
            return "About to send a Telegram message to \(person.name) saying: \(text). Ask the user to confirm, yes or no?"
        }
    }

    /// The web is for the world's facts — never for the owner's own things (files, mail, calendar) or Aethera itself.
    private func webLookupAllowed(_ command: String) -> Bool {
        !Conversation.isAboutOwnStuff(command) && !Conversation.isAboutAethera(command) && currentAgent == nil
    }

    /// remember / forget (asks first) / recall / off the record — facts for the speaking model.
    private func memoryTurn(_ intent: Intent, command: String) async -> String {
        guard let memory else { return "Memory isn't available right now." }
        let arg = (intent.arg(0) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch intent.tool {
        case .offRecord:
            offRecordUntil = Date.now.addingTimeInterval(600)
            return "Off the record for 10 minutes: nothing is written down or remembered."
        case .memorySave:
            guard !arg.isEmpty else { return "Nothing to remember was said." }
            if MemoryStore.looksSecret(arg) { return "Not saved: passwords, codes and card numbers are never stored." }
            switch await Self.remember(arg, kind: "explicit", source: command, memory: memory, brain: brain) {
            case .known?: return "I already know that: \(arg)."
            case .saved?:
                await refreshCoreMemories()
                return "Saved to memory: \(arg)."
            case nil: return "Couldn't save that."
            }
        case .memoryForget:
            let found = await memory.search(arg, limit: 10)
            let rounds = await memory.searchRounds(arg, limit: 20)
            guard !found.isEmpty || !rounds.isEmpty else { return "Nothing in memory about \(arg)." }
            let ids = found.map(\.id), roundIDs = rounds.map(\.id)
            let phrases = [arg] + rounds.map(\.user)
            pendingConfirmation = ({ [weak self] in
                let n = await memory.delete(ids: ids) + (await memory.deleteRounds(ids: roundIDs))
                // M2: the raw log rows, their audio and any diary summary that mentions it go too.
                _ = await memory.deleteSummaries(mentioning: arg)
                self?.context.forget(arg)
                await self?.refreshEarlierSummary()
                let audio = await self?.log?.purge(containing: phrases) ?? []
                AudioArchive.delete(audio)
                await self?.refreshCoreMemories()
                return "Forgot \(n) things about \(arg)."
            }, Date.now.addingTimeInterval(20))
            let sample = found.prefix(2).map(\.text).joined(separator: "; ")
            return "About to forget \(found.count + rounds.count) things about \(arg)" + (sample.isEmpty ? "" : ": \(sample)")
                + ". This can't be undone. Ask the user to confirm, yes or no?"
        default:  // recall
            if arg.isEmpty {
                let all = await memory.recent(limit: 8).map(\.text)
                return all.isEmpty ? "Nothing saved about the user yet; they can say \"remember that…\"."
                    : "Things the user asked you to remember: " + all.joined(separator: "; ") + "."
            }
            let found = await memory.search(arg, limit: 3).map(\.text)
            let rounds = await memory.searchRounds(arg, limit: 2)
            let f = DateFormatter()
            f.dateFormat = "d MMMM"
            let past = rounds.map { "on \(f.string(from: $0.date)) the user said \"\($0.user)\" and you replied \"\($0.reply)\"" }
            let diary = await memory.searchSummaries(arg, limit: 2).map { "\($0.kind) of \($0.period): \($0.text)" }
            let all = found + past + diary
            return all.isEmpty ? "Nothing in memory about \(arg)." : "About \(arg): " + all.joined(separator: "; ") + "."
        }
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

    /// Speaks a reply; total_ms in the log = end of the user's speech → first word of the reply (≤ 1 s target).
    func say(_ text: String, language: SpokenLanguage, entry: inout EventLog.Entry,
                     from endpointAt: ContinuousClock.Instant, turn: Int? = nil) async {
        model.state = .result(text)
        logTurn(&entry, reply: text, intent: nil, from: endpointAt)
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
        if let turn, let early = earlySpeech, early.id == turn {
            // The first sentence is already playing: let it finish, then say the rest — unless the user cut in.
            earlySpeech = nil
            await early.task.value
            if speaker.interruptions == early.mark {
                let rest = Self.remainder(of: text, after: early.text)
                if !rest.isEmpty { await speaker.say(rest, language: language) }
            }
        } else {
            await speaker.say(text, language: language)
        }
        lastSpokenAt = .now
        touchSession()
    }

    /// Starts speaking an answer's first sentence while the model is still writing the second.
    func speakEarly(_ sentence: String, turn id: Int, language: SpokenLanguage) {
        guard id > supersededThrough, phase == .session, earlySpeech == nil, !speaker.isSpeaking else { return }
        model.state = .result(sentence)
        let speaker = self.speaker
        earlySpeech = (id, sentence, Task { await speaker.say(sentence, language: language) }, speaker.interruptions)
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

    private func logTurn(_ entry: inout EventLog.Entry, reply: String?, intent: String?,
                         from endpointAt: ContinuousClock.Instant) {
        entry.reply = reply
        if let intent { entry.intent = intent }
        entry.totalMs = SelfTest.ms(endpointAt.duration(to: .now))
        if !settings.dataLevel.keepsText { entry.transcript = ""; entry.reply = nil }
        let e = entry
        if !offRecord { Task { try? await log?.append(e) } }
        guard reply != nil else { return }
        Log.assistant.notice("reply after \(e.totalMs) ms (stt \(e.sttMs), route \(e.routeMs)) \(e.output, privacy: .public)")
    }
}
