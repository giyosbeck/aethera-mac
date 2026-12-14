import Foundation
import Testing
@testable import Aethera

@Suite("RuleRouter")
struct RuleRouterTests {
    @Test("Music commands never wait for the model — RU and EN map to the same four actions")
    func music() {
        #expect(RuleRouter.route("Pause the music") == Intent(tool: .musicControl, args: ["pause"]))
        #expect(RuleRouter.route("Следующий трек") == Intent(tool: .musicControl, args: ["next"]))
        #expect(RuleRouter.route("Включи музыку") == Intent(tool: .musicControl, args: ["play"]))
        #expect(RuleRouter.route("предыдущая песня") == Intent(tool: .musicControl, args: ["previous"]))
    }

    @Test("Timers keep the spoken duration so the reply can repeat it back")
    func timers() {
        #expect(RuleRouter.route("Set a timer for 10 minutes") == Intent(tool: .timerSet, args: ["10 minutes"]))
        #expect(RuleRouter.route("Поставь таймер на пять минут") == Intent(tool: .timerSet, args: ["пять минут"]))
    }

    @Test("'Open X' becomes a site; '… in Chrome' is not part of the site name")
    func open() {
        #expect(RuleRouter.route("Open YouTube in Chrome") == Intent(tool: .browserOpen, args: ["YouTube"]))
        #expect(RuleRouter.route("Открой инстаграм") == Intent(tool: .browserOpen, args: ["инстаграм"]))
    }

    @Test("Opening a file or note is NOT a website — it must go to the model, not the browser")
    func fileIsNotSite() {
        #expect(RuleRouter.route("Открой файл договор") == nil)
        #expect(RuleRouter.route("Open the note about pricing") == nil)
    }

    @Test("Today/tomorrow calendar questions are answered without the model")
    func calendar() {
        #expect(RuleRouter.route("What's on my calendar tomorrow?") == Intent(tool: .calendarQuery, args: ["tomorrow"]))
        #expect(RuleRouter.route("Что у меня сегодня по календарю") == Intent(tool: .calendarQuery, args: ["сегодня"]))
    }

    @Test("Anything ambiguous (reminders, messages, questions) is left to the model")
    func defersToModel() {
        #expect(RuleRouter.route("Напомни через час позвонить маме") == nil)
        // A Telegram message with an explicit "contact: text" is not ambiguous — a rule copies both exactly (since
        // 2026-11-13); a vaguer phrasing still goes to the model.
        #expect(RuleRouter.route("Send a Telegram message to Botir: the deck is ready")
                == Intent(tool: .telegramSend, args: ["Botir", "the deck is ready"]))
        #expect(RuleRouter.route("Tell Botir on Telegram the deck might be ready soon") == nil)
        #expect(RuleRouter.route("How far is the Moon?") == nil)
    }
}

@Suite("TimeParser")
struct TimeParserTests {
    // Thursday 12 Nov 2026, 14:00 local — fixed so the tests don't depend on when they run.
    let now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 14))!
    let cal = Calendar.current

    func hm(_ d: Date?) -> String {
        guard let d else { return "nil" }
        let c = cal.dateComponents([.day, .hour, .minute], from: d)
        return "\(c.day!) \(c.hour!):\(c.minute!)"
    }

    @Test("Absolute times later today stay today; times already past roll to tomorrow")
    func clockTimes() {
        #expect(hm(TimeParser.date("17:00", now: now)) == "12 17:0")
        #expect(hm(TimeParser.date("09:30", now: now)) == "13 9:30")
    }

    @Test("Tomorrow / завтра with a time, in both languages")
    func tomorrow() {
        #expect(hm(TimeParser.date("tomorrow 09:00", now: now)) == "13 9:0")
        #expect(hm(TimeParser.date("завтра в 9", now: now)) == "13 9:0")
    }

    @Test("Evening/pm words move the hour into the afternoon (7 вечера = 19:00, 5 pm = 17:00)")
    func ampm() {
        #expect(hm(TimeParser.date("в 7 вечера", now: now)) == "12 19:0")
        #expect(hm(TimeParser.date("5 pm", now: now)) == "12 17:0")
    }

    @Test("Relative times count from now")
    func relative() {
        #expect(hm(TimeParser.date("через час", now: now)) == "12 15:0")
        #expect(hm(TimeParser.date("in 30 minutes", now: now)) == "12 14:30")
    }

    @Test("Durations understand digits and number words in both languages")
    func durations() {
        #expect(TimeParser.duration("10 min") == 600)
        #expect(TimeParser.duration("пять минут") == 300)
        #expect(TimeParser.duration("30 sec") == 30)
        #expect(TimeParser.duration("полчаса") == 1800)
        #expect(TimeParser.duration("a while") == nil)
    }

    @Test("Text with no time at all yields nil (reminder saved without a due date, and Aethera says so)")
    func noTime() {
        #expect(TimeParser.date("call mom", now: now) == nil)
    }
}

@Suite("Intent and prompt")
struct IntentTests {
    @Test("Router JSON parses into a typed intent; unknown tools are rejected, not guessed")
    func parse() {
        #expect(Intent.parse(json: #"{"t":"reminder_create","a":["17:00","call Akmal"]}"#)
                == Intent(tool: .reminderCreate, args: ["17:00", "call Akmal"]))
        #expect(Intent.parse(json: #"{"t":"launch_rocket","a":[]}"#) == nil)
        #expect(Intent.parse(json: "not json") == nil)
    }

    @Test("The router prompt names every tool, so the AI can pick any tool the app can execute")
    func promptCoversTools() {
        for tool in Tool.allCases { #expect(RouterPrompt.system.contains("- \(tool.rawValue):")) }
    }

    @Test("A routing reply wrapped in a code fence or a sentence still routes (no grammar on an API)")
    func lenientRouting() {
        let fenced = "```json\n{\"t\":\"timer_set\",\"a\":[\"10 min\"]}\n```"
        #expect(LLMWire.jsonObject(in: fenced).flatMap { Intent.parse(json: $0) } == Intent(tool: .timerSet, args: ["10 min"]))
        let prose = "Sure: {\"t\":\"browser_open\",\"a\":[\"youtube.com\"]} done"
        #expect(LLMWire.jsonObject(in: prose).flatMap { Intent.parse(json: $0) } == Intent(tool: .browserOpen, args: ["youtube.com"]))
    }
}

@Suite("Language and wake phrase")
struct LanguageTests {
    @Test("Reply language follows the speaker; mixed RU+EN commands count as Russian")
    func detect() {
        #expect(SpokenLanguage.detect("Open YouTube") == .english)
        #expect(SpokenLanguage.detect("Напомни про meeting с инвестором") == .russian)
    }

    @Test("The wake word is removed from the command in both spellings")
    func strip() {
        #expect(WakePhrase.strip("Ethera, open YouTube.") == "open YouTube.")
        #expect(WakePhrase.strip("Айсера напомни мне") == "напомни мне")
        #expect(WakePhrase.strip("Open Ethera docs") == "Open Ethera docs")  // not at the start: not the wake
    }
}

@Suite("Speculator")
struct SpeculatorTests {
    @Test("Speculated and final words match regardless of case, punctuation and spacing")
    func keyNormalises() {
        #expect(Speculator.key("Remind me at 5 pm, to call Akmal.") == Speculator.key("remind me at 5 pm to call akmal"))
        #expect(Speculator.key("Напомни мне, завтра в 9!") == "напомни мне завтра в 9")
    }

    @Test("Different words never reuse a speculation (it would act on what the user did not say)")
    func differentWordsDiffer() {
        #expect(Speculator.key("open YouTube") != Speculator.key("open YouTube music"))
    }
}

@Suite("Wake phrase from transcripts")
struct WakeTranscriptTests {
    @Test("A greeting before the name ('Hello Ethera, …') wakes Aethera and leaves the command")
    func ownerPronunciation() {
        #expect(WakePhrase.startsWithWake("Hello Ethera, how are you doing?"))
        #expect(WakePhrase.strip("Hello Ethera, how are you doing?") == "how are you doing?")
    }

    @Test("Russian and English spellings both work, with or without a greeting")
    func spellings() {
        for t in ["Ethera open YouTube", "Айсера, открой ютуб", "Эй Айтира напомни", "Ok Isera pause"] {
            #expect(WakePhrase.startsWithWake(t), "\(t)")
        }
    }

    @Test("'Aethera' in the middle of normal talk does not wake (no false wakes in conversations)")
    func onlyAtStart() {
        #expect(!WakePhrase.startsWithWake("I watched Iron Man, Aethera was great"))
        #expect(!WakePhrase.startsWithWake("Paris is lovely"))
    }
}

@Suite("Conversation rules")
struct ConversationTests {
    @Test("The owner's real closings end the chat instead of getting another answer")
    func closings() {
        for t in ["Пока.", "Ничего не надо пока.", "Gone.", "Okay, thank you, bye.", "thanks", "Хватит",
                  // 2026-11-12 logs: these went to the model and got "Goodbye, sir. I'll be right here when…"
                  "Ok, stop it, bye.", "Okay, stop bye.", "Bye bye.", "Окей, бай.", "Ладно, спасибо, сэр."] {
            #expect(Conversation.isClosing(t), "\(t)")
        }
        #expect(Conversation.isClosing("No"))
        #expect(!Conversation.isClosing("No, open YouTube instead"))
    }

    @Test("A single stray word in the follow-up window is not treated as a question")
    func stray() {
        #expect(Conversation.isStray("Nooo"))
        #expect(Conversation.isStray("Джурман."))
        #expect(!Conversation.isStray("open YouTube"))
    }

    @Test("Weather never goes to the model (it invented 'sunny in London'); 'YouTube from my Google' opens YouTube")
    func weatherAndSites() {
        #expect(RuleRouter.route("weather for tomorrow") == Intent(tool: .weather, args: ["1"]))
        #expect(RuleRouter.route("Какая погода сейчас") == Intent(tool: .weather, args: ["0"]))
        #expect(SiteResolver.url(for: "youtube from my google")?.absoluteString == "https://youtube.com")
        #expect(SiteResolver.searchQuery(SiteResolver.url(for: "weather")!) == "weather Tashkent")
    }
}

@Suite("Session: interrupting, stop, follow-ups")
struct SessionTests {
    @Test("'Stop/wait' pauses Aethera and keeps listening; a sentence that merely contains 'stop' is a command")
    func stop() {
        for t in ["Stop.", "stop it", "Aethera, stop", "Подожди", "wait, wait", "one second"] {
            #expect(Conversation.isStop(t), "\(t)")
            #expect(!Conversation.isDismiss(t), "\(t)")
        }
        #expect(Conversation.isStop("Okay, stop."))
        #expect(Conversation.isStop("stop stop"))
        #expect(!Conversation.isStop("stop the timer"))
        #expect(!Conversation.isStop("Okay, stop bye"))  // a goodbye, handled as closing
        #expect(!Conversation.isStop("I live in another country"))
    }

    @Test("'Shut up / хватит / замолчи' ends the conversation silently — not a pause, not a 'Very well'")
    func dismiss() {
        for t in ["Shut up.", "Хватит!", "замолчи", "Okay, enough", "Тихо"] {
            #expect(Conversation.isDismiss(t), "\(t)")
            #expect(!Conversation.isStop(t), "\(t)")
        }
        #expect(!Conversation.isDismiss("enough sugar in my coffee"))
    }

    @Test("Aethera's own reply heard back through the mic is echo; the user's new sentence is not")
    func echo() {
        let spoken = "Tashkent: 12°, clear, up to 15 today."
        #expect(Conversation.isEcho(heard: "Tashkent 12 clear up to 15 today", spoken: spoken))
        #expect(!Conversation.isEcho(heard: "I live in another country", spoken: spoken))
        #expect(!Conversation.isEcho(heard: "stop", spoken: spoken))  // one word never counts as echo
    }

    @Test("Talking over Aethera stops it only when the words aren't its own (one echoed word waits for more)")
    func interruption() {
        let spoken = "Tashkent: 12°, clear, up to 15 today."
        #expect(Conversation.isInterruption(heard: "I live", spoken: spoken))
        #expect(Conversation.isInterruption(heard: "stop", spoken: spoken))
        #expect(Conversation.isInterruption(heard: "London", spoken: spoken))
        #expect(!Conversation.isInterruption(heard: "Tashkent", spoken: spoken))
        #expect(!Conversation.isInterruption(heard: "clear up to 15", spoken: spoken))
        #expect(!Conversation.isInterruption(heard: "", spoken: spoken))
    }

    @Test("English 'Okay, bye' written in Cyrillic keeps an English conversation English")
    func languageStaysPut() {
        #expect(SpokenLanguage.resolve("Окей, бай.", session: .english) == .english)
        #expect(SpokenLanguage.resolve("Окей, бай.", session: nil) == .russian)
        // A real Russian sentence switches the conversation.
        #expect(SpokenLanguage.resolve("Какая погода будет завтра утром", session: .english) == .russian)
    }

    @Test("A keyword-model wake counts only if the name is really in the words (it fired on a YouTube clip)")
    func keywordWakeConfirmed() {
        #expect(WakePhrase.containsWake("okay Isera open YouTube"))
        #expect(WakePhrase.containsWake("Айсера, привет"))
        #expect(WakePhrase.containsWake("So Ethera, open YouTube"))
        #expect(WakePhrase.startsWithWake("Айтира, открой ютуб"))
        #expect(WakePhrase.strip("Этера, открой ютуб") == "открой ютуб")
        #expect(!WakePhrase.containsWake("this section actually I will be honest with you"))
        #expect(!WakePhrase.containsWake("the etherabot repo"))
    }

    @Test("'Open my downloads folder' opens Downloads instead of 'can't do that yet'; 'open music' is the app")
    func folders() {
        #expect(FileFinder.folder(in: "Open my downloads folder.")?.lastPathComponent == "Downloads")
        #expect(FileFinder.folder(in: "открой папку загрузки")?.lastPathComponent == "Downloads")
        #expect(FileFinder.folder(in: "desktop")?.lastPathComponent == "Desktop")
        #expect(FileFinder.folder(in: "open music") == nil)
        #expect(FileFinder.query("find my tax report file") == "tax report")
    }

    @Test("'Open YouTube' then 'search lo-fi' searches YouTube — the owner's example")
    func followUpSearch() {
        let yt = SessionContext(lastSite: SiteResolver.url(for: "youtube"))
        #expect(ContextRouter.route("search for lo-fi music", context: yt)
            == Intent(tool: .browserOpen, args: ["https://www.youtube.com/results?search_query=lo-fi%20music"]))
        #expect(ContextRouter.route("найди котиков", context: yt)?.tool == .browserOpen)
        // No site open yet, or an unrelated sentence: the normal router decides.
        #expect(ContextRouter.route("search for lo-fi music", context: SessionContext()) == nil)
        #expect(ContextRouter.route("what time is it", context: yt) == nil)
    }
}

@Suite("Owner's 2026-11-13 conversation")
struct OwnerSessionTests {
    @Test("Time and date questions in the owner's own words are answered from the clock, not routed to weather")
    func timeAndDate() {
        for q in ["What's uh how much o'clock now?", "I'm asking about time, what time it is.", "Который час?"] {
            #expect(SmallTalk.reply(q, .english) != nil, "\(q)")
        }
        #expect(SmallTalk.reply("What's the day today?", .english) != nil)
    }

    @Test("Mentioning the weather is not asking for it; asking is")
    func weatherOnlyWhenAsked() {
        #expect(RuleRouter.route("Interesting, you are telling me about weather.")?.tool != .weather)
        #expect(RuleRouter.route("What so weather?")?.tool == .weather)
        #expect(RuleRouter.route("Какая погода завтра?")?.tool == .weather)
    }

    @Test("A model route that would create something needs the user to ask for an action")
    func sideEffectGuard() {
        let junk = Intent(tool: .calendarCreate, args: ["17:00", "Open the requested file"])
        #expect(junk.guarded(for: "So you open it but not request it to my calendar").tool == .answer)
        let real = Intent(tool: .calendarCreate, args: ["17:00", "Call mom"])
        #expect(real.guarded(for: "Add call mom to my calendar at 5 pm").tool == .calendarCreate)
        #expect(Intent(tool: .weather, args: ["0"]).guarded(for: "anything").tool == .weather)
    }

    @Test("Reusing Aethera's words in a question is not echo; Aethera's sentence coming back in order is")
    func echoNeedsOrder() {
        let spoken = "I don't know why I couldn't find the portrait in your downloads folder."
        #expect(!Conversation.isEcho(heard: "Why you don't know?", spoken: spoken))
        #expect(Conversation.isEcho(heard: "couldn't find the portrait in your downloads", spoken: spoken))
    }

    @Test("File search uses the keywords, not the whole phrase, inside the folder the owner named")
    func fileKeywords() {
        #expect(FileFinder.keywords("portrait for myself") == ["portrait"])
        #expect(FileFinder.keywords("In downloads folder I had a portrait for myself") == ["portrait"])
        #expect(FileFinder.folder(in: "In downloads folder I had a portrait for myself")?.lastPathComponent == "Downloads")
    }

    @Test("A phrasing is spoken only if it kept every number of the facts")
    func phrasingKeepsNumbers() {
        let facts = "Tashkent: 4°, cloudy, up to 7 today."
        #expect(CommandBrain.keepsFacts("It's 4 degrees and cloudy in Tashkent, rising to 7 today, sir.", of: facts))
        #expect(!CommandBrain.keepsFacts("It's cold and cloudy in Tashkent today, sir.", of: facts))
        // Never cut a sentence inside "p.m." (the model's end-of-text token ends it); a real sentence end stops.
        #expect(!CommandBrain.sentenceDone("Reminder set for 5 p."))
        #expect(!CommandBrain.sentenceDone("Reminder set for 5 p.m."))
        #expect(CommandBrain.sentenceDone("Reminder set for 5 p.m., sir."))
    }

    @Test("The guard keeps meaning, not exact wording (owner: no copied or canned replies)")
    func guardKeepsMeaning() {
        // Same number written differently is fine.
        #expect(CommandBrain.keepsFacts("Done — I'll remind you tomorrow at 9:00.", of: "Reminder set for tomorrow at 09:00."))
        // The 2B's real meaning changes are rejected.
        #expect(!CommandBrain.keepsFacts("You can start YouTube by typing the URL in your browser.", of: "Opening youtube.com."))
        #expect(!CommandBrain.keepsFacts("I've now opened your calendar.",
                                         of: "I need access to your Calendar. I've opened the settings."))
        // Dropping a "not" flips the meaning.
        #expect(!CommandBrain.keepsFacts("I found the portrait in Downloads.", of: "Couldn't find portrait in Downloads."))
        #expect(CommandBrain.keepsFacts("No portrait in your Downloads, I'm afraid.", of: "Couldn't find portrait in Downloads."))
    }

    @Test("Real bad model lines never get pre-rendered; an invented promise is not a faithful wording")
    func lineFilters() {
        #expect(!CommandBrain.acceptableLine("Good morning, sir.", language: .english))           // said at night
        #expect(!CommandBrain.acceptableLine("A very brief, warm farewell for you.", language: .english))
        #expect(!CommandBrain.acceptableLine("Goodbye, sir, sir.", language: .english))
        #expect(!CommandBrain.acceptableLine("Goodbye, sir.", language: .russian))                 // wrong language
        #expect(!CommandBrain.acceptableLine("Я слушаю вас, мадам.", language: .russian))
        #expect(!CommandBrain.acceptableLine("Уходите, вы устали.", language: .russian))
        #expect(CommandBrain.acceptableLine("I'm listening, sir.", language: .english))
        #expect(CommandBrain.acceptableLine("Слушаю вас, сэр.", language: .russian))
        #expect(!CommandBrain.keepsFacts("No portrait in Downloads, so I'll search the cloud instead.",
                                         of: "Couldn't find portrait in Downloads."))
    }

    @Test("Instant lines are situations for the model, not sentences; the emergency line is only a fallback")
    func situations() {
        #expect(Persona.facts(.ack).contains("listening"))
        #expect(Persona.facts(.ack).rangeOfCharacter(from: .decimalDigits) == nil)  // the guard would demand digits
        #expect(Persona.emergency(.ack, .russian) == "Да?")
    }

    @Test("02:30 test: fillers don't hide follow-ups; 'no, I mean from YouTube' redoes the search there")
    func followUpsAfterYouTube() {
        #expect(Conversation.core("Uh search for Claude.") == "search for Claude.")
        #expect(Conversation.core("And search for Claude.") == "search for Claude.")
        var ctx = SessionContext(lastSite: SiteResolver.url(for: "youtube.com"))
        #expect(ctx.lastSite?.host == "youtube.com")  // the router's "youtube.com" must resolve to a site
        #expect(ContextRouter.route(Conversation.core("And search for Claude."), context: ctx)?.args.first?
            .contains("youtube.com/results?search_query=Claude") == true)
        ctx = SessionContext(lastSite: SiteResolver.search("Claude"), lastQuery: "Claude")
        #expect(ContextRouter.route("No, I mean from YouTube.", context: ctx)?.args.first?
            .contains("youtube.com/results?search_query=Claude") == true)
        #expect(ContextRouter.route("Нет, я имел в виду на ютубе", context: ctx)?.args.first?
            .contains("youtube.com") == true)
        #expect(Conversation.isFragment("And asked."))
        #expect(!Conversation.isFragment("And search for Claude"))
        #expect(Conversation.isClosing("Okej, bye."))
    }

    @Test("Parakeet bends the name in the wake utterance ('Aysiro'); the bent name goes, 'open simulator' stays the app")
    func javaAndApps() {
        #expect(WakePhrase.stripFuzzy("Aysiro search for cars.") == (text: "search for cars", matched: true))
        #expect(WakePhrase.stripFuzzy("Aysiro's Open Simulator.").text == "Open Simulator")
        #expect(!WakePhrase.stripFuzzy("JavaScript tutorial please").matched)
        #expect(!WakePhrase.stripFuzzy("Jason called me").matched)
        #expect(AppLauncher.candidates("simulator.apple.com").contains("simulator"))
        #expect(AppLauncher.wantsWebsite("I mean github.com"))
        #expect(!AppLauncher.wantsWebsite("open simulator"))
        #expect(SiteResolver.isKnownSite("youtube.com") && SiteResolver.isKnownSite("YouTube"))
        #expect(!SiteResolver.isKnownSite("simulator.com"))
    }

    @Test("02:40 test: context keeps the last 4 exchanges, so 'Count for me' still knows it was the Downloads folder")
    func dialogueMemory() {
        var ctx = SessionContext()
        ctx.remember("How many files in my downloads folder?", "Opening Downloads.")
        ctx.remember("Yes, count.", "I can't count files yet.")
        #expect(ctx.dialogue.contains("downloads folder"))
        for i in 0..<(SessionContext.historyLimit + 1) { ctx.remember("q\(i)", "a\(i)") }
        #expect(ctx.history.count == SessionContext.historyLimit)
        #expect(ctx.lastExchange?.user == "q\(SessionContext.historyLimit)")
    }

    @Test("Computer use, layer 1: everyday phrasings route by rule (no model), EN and RU")
    func computerRules() {
        #expect(RuleRouter.route("How much battery do I have?")?.tool == .systemInfo)
        #expect(RuleRouter.route("Сколько осталось заряда")?.args == ["battery"])
        #expect(RuleRouter.route("How much disk space is left?")?.args == ["disk"])
        #expect(RuleRouter.route("Make it louder")?.args == ["up"])
        #expect(RuleRouter.route("Сделай тише")?.args == ["down"])
        #expect(RuleRouter.route("Set volume to 30")?.args == ["30"])
        #expect(RuleRouter.route("Minimize this window")?.args == ["minimize"])
        #expect(RuleRouter.route("How many files in my downloads folder?")?.tool == .fileQuery)
        #expect(RuleRouter.route("Quit Telegram")?.args == ["quit", "telegram"])
        #expect(RuleRouter.route("Закрой телеграм")?.args == ["quit", "телеграм"])
        #expect(RuleRouter.route("Delete the invoices in downloads")?.tool == .fileTrash)
        #expect(RuleRouter.route("Take a screenshot")?.tool == .screenshot)
        #expect(RuleRouter.route("What's on my clipboard?")?.tool == .clipboardRead)
        #expect(RuleRouter.route("What is in the buffer")?.tool == .clipboardRead)  // Uzbek "bufer" read into English
        // Not computer commands
        #expect(RuleRouter.route("Close the deal with Akmal tomorrow")?.tool != .windowControl)
    }

    @Test("Trashing needs a yes decided in code; 'no' and 'cancel' refuse")
    func confirmation() {
        #expect(Intent(tool: .fileTrash, args: []).needsConfirmation)
        for y in ["Yes", "yes, do it", "Да", "давай", "Go ahead"] { #expect(Conversation.isYes(y), "\(y)") }
        for n in ["No", "cancel", "Нет", "не надо", "отмена"] { #expect(Conversation.isNo(n), "\(n)") }
        #expect(!Conversation.isYes("yes I want to know the weather"))
    }

    @Test("Trash candidates are only names matching every keyword, in a temp folder")
    @MainActor func trashCandidates() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-trash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["invoice-march.pdf", "invoice-april.pdf", "photo.jpg"] {
            FileManager.default.createFile(atPath: dir.appendingPathComponent(n).path, contents: Data())
        }
        let words = FileFinder.keywords("the invoices")
        let items = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let hits = items.filter { u in words.allSatisfy { u.lastPathComponent.lowercased().contains($0) } }
        #expect(words == ["invoices"] || words == ["invoice"])
        #expect(hits.count <= 2 && !hits.contains { $0.lastPathComponent == "photo.jpg" })
    }

    @Test("Computer use, layer 2: tabs, notes, mail and Shortcuts route by rule; AppleScript text is escaped")
    func layerTwo() {
        #expect(RuleRouter.route("Close this tab")?.args == ["close", ""])
        #expect(RuleRouter.route("Which tabs are open?")?.tool == .browserTabs)
        #expect(RuleRouter.route("Switch to the tab github")?.args == ["switch", "github"])
        #expect(RuleRouter.route("Make a note that the demo is on Friday")?.args == ["the demo is on Friday"])
        #expect(RuleRouter.route("Запиши в заметки купить молоко")?.tool == .notesCreate)
        #expect(RuleRouter.route("Check my email")?.tool == .mailReadLatest)
        #expect(RuleRouter.route("Run shortcut morning routine")?.args == ["morning routine"])
        #expect(ScriptActions.quoted("say \"hi\" \\ ok") == "\"say \\\"hi\\\" \\\\ ok\"")
        #expect(ScriptActions.bestShortcut("morning routine", among: ["Evening", "Morning Routine"]) == "Morning Routine")
        #expect(ScriptActions.bestShortcut("routine", among: ["Morning Routine"]) == "Morning Routine")
        #expect(ScriptActions.bestShortcut("delete everything", among: ["Morning Routine"]) == nil)
    }

    @Test("Computer use, layer 3: 'click X' / menus route by rule; risky labels need a yes")
    func layerThree() {
        #expect(RuleRouter.route("Click the Save button")?.args == ["save"])
        #expect(RuleRouter.route("Нажми кнопку отправить")?.args == ["отправить"])
        #expect(RuleRouter.route("Choose export from the file menu")?.args == ["file > export"])
        #expect(UIControl.isRisky("Move to Trash") && UIControl.isRisky("Отправить") && UIControl.isRisky("Send"))
        #expect(!UIControl.isRisky("Save") && !UIControl.isRisky("New Folder"))
        #expect(UIControl.score("Export…", "export") == 3)
        #expect(UIControl.score("Export as PDF…", "export") == 2)
        #expect(UIControl.score("Print", "export") == 0)
        // Shortcut glyphs and mnemonics in menu titles are not part of what the user says.
        #expect(UIControl.score("Save ⌘S", "save") == 3)
        #expect(UIControl.score("&Open", "open") == 3)
        // Two equally good matches are ambiguous (a risky press is then refused); a unique best is not.
        #expect(UIControl.bestIndex(scores: [1, 3, 3])! == (1, true))
        #expect(UIControl.bestIndex(scores: [2, 3, 1])! == (1, false))
        #expect(UIControl.bestIndex(scores: [0, 0]) == nil)
    }

    @Test("Reminders: the time goes to TimeParser, the task keeps the user's words (the 2B made 'at 6' 17:00)")
    func reminderRule() {
        #expect(RuleRouter.route("Remind me at 6 to send the invoice")?.args == ["at 6", "send the invoice"])
        #expect(RuleRouter.route("Remind me tomorrow morning about the dentist")?.args == ["tomorrow morning", "the dentist"])
        #expect(RuleRouter.route("Напомни завтра в 9 что нужно позвонить маме")?.args == ["завтра в 9", "нужно позвонить маме"])
        let cal = Calendar.current
        let threeAM = cal.date(bySettingHour: 3, minute: 0, second: 0, of: .now)!
        #expect(cal.component(.hour, from: TimeParser.date("at 6", now: threeAM)!) == 6)
        // No separator: the model handles it (rules don't guess).
        #expect(RuleRouter.route("Напомни через час позвонить маме") == nil)
    }

    @Test("'What did you say?' repeats the last reply")
    func repeatRequest() {
        #expect(Conversation.isRepeatRequest("Uh what did you say previous sentence? What was that?"))
        #expect(Conversation.isRepeatRequest("Повтори, пожалуйста"))
        #expect(!Conversation.isRepeatRequest("Open YouTube"))
    }
}

@Suite("SmallTalk")
struct SmallTalkTests {
    let night = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 23, minute: 4))!

    @Test("'Good morning' at 23:04 is corrected from the clock (the model said 'Good morning' back)")
    func wrongGreeting() {
        #expect(SmallTalk.reply("Good morning, Aethera!", .english, now: night) == "Good evening, actually — it's 23:04.")
        #expect(SmallTalk.reply("Доброе утро", .russian, now: night) == "Добрый вечер, вообще-то — уже 23:04.")
    }

    @Test("Time and date come from the clock, exactly")
    func clock() {
        #expect(SmallTalk.reply("What time is it?", .english, now: night) == "It's 23:04.")
        #expect(SmallTalk.reply("Который час", .russian, now: night) == "Сейчас 23:04.")
        #expect(SmallTalk.reply("What day is it today?", .english, now: night) == "It's Thursday, 12 November.")
    }

    @Test("Real questions still go to the model")
    func notSmallTalk() {
        #expect(SmallTalk.reply("How far is the Moon?", .english, now: night) == nil)
    }
}


// MARK: - Wake spellings learned from the owner's recordings

@Suite("Learned wake spellings", .serialized)
struct LearnedWakeTests {
    @Test("A Russian take Parakeet spelled as a new near-word is learned; a real wake spelling is not re-learned")
    func learnsNearSpellings() {
        #expect(WakePhrase.spellingToLearn(from: "Айзаро.") == "айзаро")  // 3 edits away: learned
        #expect(WakePhrase.spellingToLearn(from: "Привет, айзаро") == "айзаро")
        #expect(WakePhrase.spellingToLearn(from: "Айсеро.") == nil)  // 1 edit: wakes already, nothing to learn
        #expect(WakePhrase.spellingToLearn(from: "Айсера") == nil)  // already wakes
    }

    @Test("Ordinary words never become wake words, however the take was heard")
    func refusesRealWords() {
        #expect(WakePhrase.spellingToLearn(from: "Давай") == nil)
        #expect(WakePhrase.spellingToLearn(from: "Java") == nil)
        #expect(WakePhrase.spellingToLearn(from: "Hello") == nil)
        #expect(WakePhrase.spellingToLearn(from: "") == nil)
    }

    @Test("Once learned, the owner's spelling wakes, strips and confirms like the built-in ones — only at the start")
    func learnedSpellingWakes() {
        WakePhrase.setLearned(["джорвис"])
        defer { WakePhrase.setLearned([]) }
        #expect(WakePhrase.startsWithWake("Джорвис, открой ютуб"))
        #expect(WakePhrase.startsWithWake("Привет джорвис"))
        #expect(WakePhrase.strip("Джорвис, открой ютуб") == "открой ютуб")
        #expect(WakePhrase.containsWake("ну джорвис"))
        #expect(!WakePhrase.startsWithWake("я смотрел фильм, джорвис там был"))
    }

    @Test("Forgetting the learned spellings turns them off again")
    func forgetting() {
        WakePhrase.setLearned(["джорвис"])
        WakePhrase.setLearned([])
        #expect(!WakePhrase.startsWithWake("Джорвис, открой ютуб"))
    }
}

@Suite("Speech Aethera can't place")
struct ForeignTranscriptTests {
    @Test("Owner 2026-11-13 09:06: Parakeet wrote unplaced speech as Polish and Jarvis invented an answer")
    func polishGarbageIsNotUnderstood() {
        #expect(Conversation.isForeign("Ale go protaję się volarma? Oi."))
        #expect(Conversation.isForeign("Což je to?"))
    }

    @Test("English and Russian — including ё and Uzbek Cyrillic letters — are never treated as foreign")
    func ownLanguagesPass() {
        #expect(!Conversation.isForeign("What model are you using?"))
        #expect(!Conversation.isForeign("Ещё раз, открой ютуб"))
        #expect(!Conversation.isForeign("Ҳа, қани"))
        #expect(!Conversation.isForeign("42"))
    }

    @Test("Asked what it runs on, Aethera gets the real models as facts instead of guessing")
    func selfFactsNameTheModels() {
        let f = Persona.selfFacts(ai: "Claude (Anthropic), claude-opus-5-5")
        #expect(f.contains("claude-opus-5-5") && f.contains("tinyasr") && f.contains("tinylid"))
        // Removed models must not be claimed: Parakeet (2026-12-04), the local Qwen 2B/4B (2026-12-14).
        #expect(!f.contains("Parakeet") && !f.contains("Qwen") && !f.contains("entirely on this Mac"))
    }
}

@Suite("Owner's 2026-11-13 09:17 file questions")
struct OwnerFilesTests {
    @Test("'How many images' names the kind — the count must be of images, not of everything")
    func kindDetected() {
        #expect(FileKind.detect("How much image is there?") == .image)
        #expect(FileKind.detect("сколько фотографий в загрузках") == .image)
        #expect(FileKind.detect("how many PDF documents") == .pdf)
        #expect(FileKind.detect("how many files in downloads") == nil)
    }

    @Test("'I was asking for images' after a file count re-asks it for images, in the same folder")
    func correctionNarrows() {
        var c = SessionContext()
        c.lastAction = (Intent(tool: .fileQuery, args: ["count", "documents"]), "How many files in my documents folder?")
        let i = ContextRouter.route("I was asking for images.", context: c)
        #expect(i?.tool == .fileQuery)
        #expect(i.map { FileFinder.folder(in: $0.args.joined(separator: " "))?.lastPathComponent } == "Documents")
        #expect(ContextRouter.route("а видео?", context: c)?.tool == .fileQuery)
    }

    @Test("A new command that mentions photos is not taken as a file follow-up")
    func newCommandStaysNew() {
        var c = SessionContext()
        c.lastAction = (Intent(tool: .fileQuery, args: ["count", "downloads"]), "How many files in downloads?")
        #expect(ContextRouter.route("open the Photos app please now", context: c) == nil)
    }

    @Test("An answer that states a count of the user's things nobody counted is caught")
    func inventedCountCaught() {
        let evidence = "Conversation so far: user: \"How much image is there?\" / you: \"You have 115 items.\""
        #expect(Conversation.isAboutOwnStuff("I was asking for images."))
        #expect(Conversation.hasUnsupportedNumber("You have 32 images in your Downloads folder.", evidence: evidence))
        #expect(!Conversation.hasUnsupportedNumber("You have 115 items.", evidence: evidence))
        #expect(!Conversation.isAboutOwnStuff("How tall is Mount Everest?"))  // general knowledge keeps its numbers
    }
}

@Suite("Owner's 2026-11-13 10:02–10:10 session")
struct OwnerLongTalkTests {
    @Test("A conversation picked up hours later reads as one: old exchanges carry their age, recent ones don't")
    func agesInDialogue() {
        var c = SessionContext()
        let now = Date(timeIntervalSince1970: 2_000_000)
        c.remember("Which supplier was cheaper?", "Anvar's, by 8 percent.", at: now.addingTimeInterval(-3 * 3600))
        c.remember("And delivery?", "Two days.", at: now.addingTimeInterval(-60))
        let d = c.dialogue(now: now)
        #expect(d.contains("(3 h ago) user: \"Which supplier"))
        #expect(d.contains("user: \"And delivery?\"") && !d.contains("(1 min ago)"))
    }

    @Test("After a restart the last exchanges come back from the archive; 'forget' removes them from the live talk")
    func restoreAndForget() {
        var c = SessionContext()
        let t = Date.now
        c.restore((0..<12).map { ("q\($0) invoice", "a\($0)", t) })
        #expect(c.history.count == SessionContext.historyLimit)
        #expect(c.history.first?.user == "q4 invoice")
        c.forget("invoice")
        #expect(c.history.isEmpty)
    }

    @Test("The answer context never outgrows the model's window; time/place and the newest dialogue survive the cut")
    func contextFits() {
        let ctx = "Now: Friday 10:00 · Location Tashkent · " + String(repeating: "old summary words ", count: 400)
            + " · Conversation so far: user: \"latest question\""
        let fitted = CommandBrain.fit(ctx)
        #expect(fitted.count <= CommandBrain.contextLimit)
        #expect(fitted.hasPrefix("Now: Friday 10:00"))
        #expect(fitted.hasSuffix("user: \"latest question\""))
        #expect(CommandBrain.fit("short") == "short")
    }

    @Test("Rolling summary input keeps when each exchange happened")
    func timedLines() {
        let r = MemoryStore.Round(id: 1, date: Date(timeIntervalSince1970: 1_794_542_755), user: "hi", reply: "hello")
        #expect(AssistantController.timedLine(r).hasSuffix("USER: hi / AETHERA: hello"))
        #expect(AssistantController.timedLine(r).hasPrefix("[1"))
    }

    @Test("Eight exchanges are kept; the newest always reaches the model even past the size budget")
    func longerHistory() {
        var c = SessionContext()
        for i in 0..<12 { c.remember("question \(i)", String(repeating: "long reply ", count: 30)) }
        #expect(c.history.count == 8)
        #expect(c.dialogue.contains("question 11"))
        #expect(c.dialogue.count <= SessionContext.dialogueBudget + 300)
    }

    @Test("'So, summarize it' after 'what's on my screen?' is about the screen — it was dropped as a fragment")
    func screenFollowUp() {
        #expect(!Conversation.isFragment("So, summarize it."))
        var c = SessionContext()
        c.lastAction = (Intent(tool: .screenRead, args: ["what's on my screen?"]), "what's on my screen?")
        #expect(ContextRouter.route("So, summarize it.", context: c)?.tool == .screenRead)
        #expect(ContextRouter.route("Переведи это", context: c)?.tool == .screenRead)
        #expect(ContextRouter.route("Open YouTube", context: c) == nil)
    }

    @Test("'Um, bye.' ends the conversation instead of getting an answer")
    func umBye() {
        #expect(Conversation.isClosing("Um, bye."))
        #expect(Conversation.isClosing("Эм, пока"))
        #expect(!Conversation.isClosing("Um, open YouTube"))
    }

    @Test("Answers may be two sentences, and stop right after the second")
    func twoSentences() {
        #expect(!CommandBrain.twoSentencesDone("It is sunny."))
        #expect(CommandBrain.twoSentencesDone("It is sunny. Take a hat."))
        #expect(!CommandBrain.twoSentencesDone("It is 5 p.m."))
    }

    @Test("The model is told plainly that it is Aethera and the user is not (it called the owner 'Aethera')")
    func nameNotConfused() {
        #expect(Persona.selfFacts(ai: "Claude (Anthropic), claude-opus-5-5").contains("the user is not Aethera"))
        #expect(RouterPrompt.answerSystem(language: .english).contains("never call the user Aethera"))
    }

    @Test("The notch's Play goes to the player, not the media key that opened Apple Music")
    func mediaVerbs() {
        #expect(MediaControl.verb("toggle") == "playpause")
        #expect(MediaControl.verb("next") == "next track")
        #expect(MediaControl.verb("previous") == "previous track")
        #expect(MediaControl.verb("pause") == "pause")
    }
}

@Suite("Speaking while the answer is written")
struct StreamedAnswerTests {
    @Test("After the first sentence has played, only the rest is said — never the first sentence twice")
    func remainder() {
        #expect(AssistantController.remainder(of: "Anvar is cheaper. Bekzod is faster.", after: "Anvar is cheaper.")
                == "Bekzod is faster.")
        #expect(AssistantController.remainder(of: "Just one sentence.", after: "Just one sentence.") == "")
        #expect(AssistantController.remainder(of: "Anvar is  cheaper! Bekzod is faster.", after: "Anvar is cheaper!")
                == "Bekzod is faster.")
    }

    @Test("The first sentence is handed over once, and only when it is complete")
    func firstSentenceOnce() {
        final class Got: @unchecked Sendable { var lines: [String] = [] }
        let got = Got()
        let f = FirstSentence { got.lines.append($0) }
        f.offer("Anvar is")
        f.offer("Anvar is cheaper.")
        f.offer("Anvar is cheaper. Bekzod")
        f.offer("Anvar is cheaper. Bekzod is faster.")
        #expect(got.lines == ["Anvar is cheaper."])
        #expect(!CommandBrain.sentenceDone("It is 5 p.m."))  // "p.m." is not the end of a sentence
    }
}

@Suite("Aethera never calls the owner 'Aethera'")
struct VocativeTests {
    @Test("'You're right, Aethera;' loses the name; Aethera talking about itself keeps it")
    func vocative() {
        #expect(CommandBrain.notCallingUserByName("You're right, Aethera; let's ditch that.") == "You're right; let's ditch that.")
        #expect(CommandBrain.notCallingUserByName("You have only one screen, Aethera.") == "You have only one screen.")
        #expect(CommandBrain.notCallingUserByName("Aethera, the answer is yes.") == "The answer is yes.")
        // No butler persona any more (owner 2026-11-17): "sir" is dropped even when the model adds it.
        #expect(CommandBrain.notCallingUserByName("Reminder set for 5 p.m., sir.") == "Reminder set for 5 p.m.")
        #expect(CommandBrain.notCallingUserByName("Сэр, таймер готов.") == "Таймер готов.")
        #expect(CommandBrain.notCallingUserByName("Sirens are loud.") == "Sirens are loud.")
        #expect(CommandBrain.notCallingUserByName("Well, Aethera... maybe.") == "Well... maybe.")
        #expect(CommandBrain.notCallingUserByName("I'm Aethera, your assistant.") == "I'm Aethera, your assistant.")
    }
}

@Suite("Follow-ups that lean on the last command")
struct RepeatLastTests {
    func ctx(_ said: String, _ intent: Intent) -> SessionContext {
        var c = SessionContext()
        c.lastAction = (intent, said)
        return c
    }

    @Test("'Do it again' / 'ещё раз' repeats the last command exactly")
    func again() {
        let c = ctx("Set a timer for 10 minutes", Intent(tool: .timerSet, args: ["10 min"]))
        for u in ["Do it again", "again", "One more time.", "Ещё раз", "сделай ещё раз", "Open it again please"] {
            #expect(ContextRouter.route(u, context: c) == Intent(tool: .timerSet, args: ["10 min"]), "\(u)")
        }
    }

    @Test("'And tomorrow?' moves weather, calendar and reminders to that day, keeping the rest")
    func otherDay() {
        #expect(ContextRouter.route("And tomorrow?", context: ctx("weather", Intent(tool: .weather, args: ["0"])))
                == Intent(tool: .weather, args: ["1"]))
        #expect(ContextRouter.route("а послезавтра?", context: ctx("погода", Intent(tool: .weather, args: ["0"])))
                == Intent(tool: .weather, args: ["2"]))
        #expect(ContextRouter.route("Same thing for tomorrow",
                                    context: ctx("Remind me at 5 to call mom", Intent(tool: .reminderCreate, args: ["17:00", "call mom"])))
                == Intent(tool: .reminderCreate, args: ["tomorrow 17:00", "call mom"]))
    }

    @Test("A new command is never mistaken for a repeat; an answer is never 'repeated' as an action")
    func notRepeats() {
        let c = ctx("Open YouTube", Intent(tool: .browserOpen, args: ["youtube.com"]))
        #expect(ContextRouter.route("open Telegram", context: c) == nil)
        #expect(ContextRouter.route("again", context: ctx("how are you", Intent(tool: .answer, args: ["x"]))) == nil)
        #expect(RuleRouter.route("open it again please") == nil)  // not a site called "it"
        #expect(Conversation.isFollowUp("send the same to Ali too"))
        #expect(!Conversation.isFollowUp("What time is the meeting"))
    }
}

@Suite("Owner's 2026-11-13 11:06 session")
struct OwnerElevenTests {
    @Test("'Говори на русском' switches the language in code instead of being 'answered'")
    func languageSwitch() {
        #expect(Conversation.languageSwitch("Говори на русском.") == .russian)
        #expect(Conversation.languageSwitch("Давай по-русски") == .russian)
        #expect(Conversation.languageSwitch("Speak English please") == nil)  // "please" at the end is not covered
        #expect(Conversation.languageSwitch("speak English") == .english)
        #expect(Conversation.languageSwitch("Говори, что ты думаешь о погоде") == nil)
    }
}

@Suite("Each kind of action needs its own words")
struct GuardKindsTests {
    @Test("'open' lets a site open but never creates a calendar event; 'play' plays music but opens nothing")
    func kinds() {
        #expect(Intent(tool: .calendarCreate, args: ["17:00", "x"]).guarded(for: "you open it on my calendar").tool == .answer)
        #expect(Intent(tool: .browserOpen, args: ["youtube.com"]).guarded(for: "open youtube").tool == .browserOpen)
        #expect(Intent(tool: .musicControl, args: ["play"]).guarded(for: "play some music").tool == .musicControl)
        #expect(Intent(tool: .browserOpen, args: ["x.com"]).guarded(for: "play some music").tool == .answer)
    }
}

@Suite("Owner's 2026-11-13 11:29 session")
struct OwnerElevenThirtyTests {
    @Test("A reply may not claim an action the facts don't have ('…and started playing it')")
    func noInventedClaims() {
        #expect(!CommandBrain.keepsFacts("I made your YouTube video full screen and started playing it.",
                                         of: "Window is full screen."))
        #expect(CommandBrain.keepsFacts("Your window is full screen now.", of: "Window is full screen."))
    }

    @Test("'Exit full screen' leaves full screen even when the router said 'fullscreen'")
    func exitFullScreen() {
        #expect(ComputerActions.windowAction("fullscreen", command: "Okay, exit full screen") == "exit_fullscreen")
        #expect(ComputerActions.windowAction("fullscreen", command: "выйди из полноэкранного режима") == "exit_fullscreen")
        #expect(ComputerActions.windowAction("fullscreen", command: "make it full screen") == "fullscreen")
    }

    @Test("Video words send play/full screen to the YouTube player instead of Spotify or the window")
    func videoWords() {
        #expect(ComputerActions.mentionsVideo("fullscreen my YouTube video and play it"))
        #expect(ComputerActions.mentionsVideo("включи видео"))
        #expect(!ComputerActions.mentionsVideo("play some music"))
    }

    @Test("Dynamic Island: short states are fully round, big ones get a generous curve, closed stays the notch")
    func island() {
        #expect(NotchShape.islandRadius(height: 64, collapsed: false) == 32)
        #expect(NotchShape.islandRadius(height: 200, collapsed: false) == Tokens.Radius.island)
        #expect(NotchShape.islandRadius(height: 32, collapsed: true) == Tokens.Radius.notchTop)
    }
}

@Suite("Look it up when it isn't known")
struct WebLookupTests {
    @Test("Questions about things that change go to the web; general knowledge and commands don't")
    func live() {
        #expect(Conversation.needsLiveFacts("What's the price of iPhone 17 in Tashkent?"))
        #expect(Conversation.needsLiveFacts("Who won the match yesterday?"))
        #expect(Conversation.needsLiveFacts("Какой сейчас курс доллара?"))
        #expect(!Conversation.needsLiveFacts("How far is the Moon?"))
        #expect(!Conversation.needsLiveFacts("Open YouTube"))
    }

    @Test("'I don't know' / 'I can't check' in an answer is the cue to look it up")
    func unknown() {
        #expect(Conversation.saysUnknown("I don't know the current score, sir."))
        #expect(Conversation.saysUnknown("Не знаю, у меня нет доступа к интернету."))
        #expect(!Conversation.saysUnknown("The Moon is about 384,000 km away."))
    }

    @Test("Opening for the owner goes to his browser; 'your browser' to Aethera's; lookups use Aethera's")
    func whichBrowser() {
        #expect(SiteResolver.browser(in: "open youtube") == .systemDefault)
        #expect(SiteResolver.browser(in: "open youtube in your browser") == .own)
        #expect(SiteResolver.browser(in: "открой ютуб в своём браузере") == .own)
        #expect(SiteResolver.browser(in: "open it in my browser") == .mine)
    }

    @Test("Anything about Gmail goes to Gmail — 'read my last emails from Gmail' went to the screen (14:27)")
    func gmailFirst() {
        #expect(RuleRouter.route("So please read my email like last three emails from my Gmail.")?.tool == .mailReadLatest)
    }
}

@Suite("Owner's 2026-11-13 14:28 'safe journey' session")
struct OwnerSafeJourneyTests {
    @Test("Goodbye lines never wish a trip — he was at home")
    func noTravelGoodbye() {
        #expect(!CommandBrain.acceptableLine("Have a safe journey, sir.", language: .english))
        #expect(!CommandBrain.acceptableLine("Доброго пути, сэр.", language: .russian))
        #expect(CommandBrain.acceptableLine("Talk soon, sir.", language: .english))
        #expect(Persona.facts(.goodbye).contains("not leaving or travelling"))
    }

    @Test("Talking over a reply and going on joins both halves into one question")
    func joinsCutOff() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let cut = (question: "And you told me like have a safe journey?", at: t0)
        #expect(AssistantController.joined("Like I'm not going anywhere, I'm at home.", cutOff: cut, now: t0.addingTimeInterval(4))
                == "And you told me like have a safe journey? Like I'm not going anywhere, I'm at home.")
        #expect(AssistantController.joined("Stop.", cutOff: cut, now: t0.addingTimeInterval(2)) == nil)
        #expect(AssistantController.joined("Open YouTube", cutOff: cut, now: t0.addingTimeInterval(2)) == nil)  // a new command
        #expect(AssistantController.joined("I'm at home", cutOff: cut, now: t0.addingTimeInterval(30)) == nil)  // too late
        #expect(AssistantController.joined("I'm at home", cutOff: nil, now: t0) == nil)
    }
}

@Suite("Owner's 2026-11-13 14:42 music session")
struct OwnerMusicTests {
    func ctx(_ i: Intent) -> SessionContext { var c = SessionContext(); c.lastAction = (i, "x"); return c }

    @Test("Stammered repeats still repeat; 'previous, previous' after music is the previous track")
    func repeats() {
        let prev = ctx(Intent(tool: .musicControl, args: ["previous"]))
        #expect(ContextRouter.route("One more, one more time.", context: prev) == Intent(tool: .musicControl, args: ["previous"]))
        #expect(ContextRouter.route("Now pr previous, previous.", context: prev) == Intent(tool: .musicControl, args: ["previous"]))
        #expect(ContextRouter.route("next one", context: prev) == Intent(tool: .musicControl, args: ["next"]))
        #expect(ContextRouter.route("previous", context: ctx(Intent(tool: .weather, args: ["0"]))) == nil)
        #expect(ContextRouter.collapseRepeats("One more, one more time.") == "one more time")
    }

    @Test("'Paka, paka, bye bye, bro. Goodbye, sir.' is a goodbye")
    func paka() {
        #expect(Conversation.isClosing("Paka, paka, bye, bye, bye, bye, bro. Goodbye, sir."))
        #expect(Conversation.isClosing("Xayr, aka"))
        #expect(!Conversation.isClosing("Bro, open YouTube"))
    }
}
