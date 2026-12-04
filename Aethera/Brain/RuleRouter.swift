import Foundation

/// Deterministic fast path for unambiguous commands (music, timers, "open X", today/tomorrow calendar).
/// Why: these need no model — < 1 ms instead of ~300 ms — and small models are weakest at exactly this kind of
/// slot copying (F0: 2B lost points only on argument wording). Anything not matched goes to the LLM router.
enum RuleRouter {
    /// notes_create argument meaning "a summary of this conversation" (filled in by AssistantTurns).
    static let conversationNote = "@conversation"

    /// "What's my day like?", "brief me", "брифинг", "что у меня сегодня" — the whole sentence asks for the day, not one
    /// app (his Uzbek is read into English first). "What's on my calendar tomorrow?" stays the calendar.
    static func briefing(_ s: String) -> Bool {
        s.range(of: #"^(please |hey |so )?(give me |what'?s |what is |tell me )?(my |the |a )?(morning |daily )?(briefing|brief|rundown)( for)?( today)?( please)?$|^(brief me|catch me up)( on (my|the) day)?( please)?$|^(so )?(what'?s|what is|how'?s|how is|how does) my day( look| looking)?( like)?( today)?$|^(брифинг|сводка)( на сегодня| дня| за день)?$|^(какой|как) (у меня )?(мой )?день( сегодня)?$|^что у меня (сегодня|на сегодня)$|^расскажи (про|о) (мой|моем|моём) (день|дне)$"#,
                options: .regularExpression) != nil
    }

    static func route(_ raw: String) -> Intent? {
        let s = raw.lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        // Weather is live data the local model can't know — open it instead of inventing it (it did: "London, sunny").
        // Only a question or command about the weather — "Interesting, you are telling me about weather" is not one.
        let asksWeather = s.split(separator: " ").count <= 4
            || s.range(of: #"\b(what|how|is it|will it|tell me|check|show|any|какая|какой|как|будет|скажи|покажи|что с)\b"#,
                       options: .regularExpression) != nil
        if asksWeather, s.range(of: #"\b(weather|forecast|погод|прогноз)"#, options: .regularExpression) != nil {
            let day = s.contains("послезавтра") || s.contains("day after") ? "2"
                : (s.contains("tomorrow") || s.contains("завтра")) ? "1" : "0"
            return Intent(tool: .weather, args: [day])
        }
        if let notes = meetingNotes(s) { return Intent(tool: .meetingNotes, args: [notes]) }
        if let reminder = reminder(raw) { return reminder }
        if let send = send(raw) { return send }
        if let topic = research(raw) { return Intent(tool: .research, args: [topic]) }
        if let music = music(s) { return Intent(tool: .musicControl, args: [music]) }
        if let timer = timer(s) { return Intent(tool: .timerSet, args: [timer]) }
        if Self.briefing(s) { return Intent(tool: .briefing, args: []) }
        if let day = calendarDay(s) { return Intent(tool: .calendarQuery, args: [day]) }
        if let section = appWindow(s) { return Intent(tool: .appWindow, args: [section]) }
        // Aethera's own browser: "close your browser" — and the correction "not my browser, your browser" (it quit
        // the owner's browser and then opened google.com, 2026-11-13 17:31).
        if s.range(of: #"^(please )?(close|hide|shut)( down)? (your|(aethera|ethera|jarvis)'?s?|the (aethera|jarvis)|own|that|the|this)? ?browser|not my browser|(закрой|скрой) (свой|твой|этот)? ?браузер|не мой браузер"#,
                   options: .regularExpression) != nil {
            return Intent(tool: .browserTabs, args: ["close-own", ""])
        }
        // Small talk is a reply, not a screen read ("what are u doing?" read the screen, typed 2026-11-13 17:08).
        if s.range(of: #"^(so |and |hey )?(what (are|r) (you|u) doing|what'?s up|how are (you|u)( doing)?|how'?s it going|чем (ты )?занят|что делаешь|как дела|как ты)$"#,
                   options: .regularExpression) != nil {
            return Intent(tool: .answer, args: [raw.trimmingCharacters(in: .whitespaces)])
        }
        if let document = document(s, raw: raw) { return document }
        if let computer = computer(s, raw: raw) { return computer }
        // "Open Spotify and play music": the player is told directly (that also starts the app).
        if s.range(of: #"^(open|launch|start|открой|запусти|включи) \S+( \S+)? (and|и) (play|start playing|put on|включи|поставь|запусти)\b"#,
                   options: .regularExpression) != nil, !s.contains("youtube"), !s.contains("ютуб") {
            return Intent(tool: .musicControl, args: ["play"])
        }
        if let site = openTarget(raw) { return Intent(tool: .browserOpen, args: [site]) }
        return nil
    }

    private static let sendRules: [(Tool, NSRegularExpression)] = ([

        (.mailSend, #"^(?:please |can you |could you |пожалуйста,? |можешь )?(?:send |write )?(?:an? )?(?:e-?mail|mail)(?: to)? (.+?)(?:,? (?:saying|that says|that|telling (?:him|her|them))|:)\s*(.+)$"#),
        (.mailSend, #"^(?:напиши|отправь|пошли) (?:письмо|имейл|e-?mail)(?: для)? (.+?)(?:,? (?:что|с текстом)|:)\s*(.+)$"#),
        (.messageSend, #"^(?:please |can you |could you |пожалуйста,? |можешь )?(?:send |write )?(?:an? )?(?:i?message|text(?: message)?|sms)(?: to)? (.+?)(?:,? (?:saying|that says|that)|:)\s*(.+)$"#),
        (.messageSend, #"^(?:напиши|отправь|пошли) (?:сообщение|смс|эсэмэс|в imessage|в аймесседж)(?: для)? (.+?)(?:,? (?:что|с текстом)|:)\s*(.+)$"#),
        // "Send my daughter, how is she?" (heard as "Sent…", 2026-11-13 18:18), "Отправь Акмалу, как дела".
        (.messageSend, #"^(?:(?:uh|um|so|okay|ok),? )*(?:please |can you )?(?:send|sent|tell|text|write|ask)(?: (?:a |the )?message)?(?: to)? ((?:my )?[^\s,:.]+(?: [^\s,:.]+)?)(?:,|:|\.| that| saying)\s*(.+)$"#),
        (.messageSend, #"^(?:напиши|отправь|пошли|скинь|скажи|спроси) ([^\s,:]+(?: [^\s,:]+)?)(?:,|:| что)\s*(.+)$"#),
    ] as [(Tool, String)]).map { ($0.0, try! NSRegularExpression(pattern: $0.1, options: [.caseInsensitive])) }

    private static let telegramRules: [NSRegularExpression] = [
        #"^(?:please )?(?:send |write )?(?:an? )?(?:telegram(?: message)?|message on telegram|tg)(?: to)? (.+?)(?:,? (?:saying|that says|that)|:)\s*(.+)$"#,
        #"^(?:send|write|message|text) (.+?) on telegram(?:,? (?:saying|that says|that)|:)\s*(.+)$"#,
        #"^(?:напиши|отправь|пошли|скинь) (?:в телеграм(?:е|м)? |в телегу |сообщение в телеграм(?:е|м)? )(.+?)(?:,? (?:что|с текстом)|:)\s*(.+)$"#,
        #"^(?:напиши|отправь|пошли|скинь) (.+?) в телеграм(?:е|м)?(?:,? (?:что|с текстом)|:)\s*(.+)$"#,
        // "Через телеграмм Ботир Саиду, что скажи ему спасибо" (2026-11-13 19:22), "via Telegram to Akmal: …".
        #"^(?:(?:ну|так|давай),? )?(?:через|по|в) телеграм\w*,? (?:напиши |отправь |пошли |скажи )?(.+?)(?:,? (?:что|чтобы)|:)\s*(.+)$"#,
        #"^(?:(?:so|ok|okay),? )?(?:via|through|on|in) telegram,? (?:send |write |tell )?(?:to )?(.+?)(?:,? (?:that|saying)|:)\s*(.+)$"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    private static let telegramReadRules: [NSRegularExpression] = [
        #"^(?:read|check)(?: my)?(?: new)?(?: telegram)? (?:messages?|chat) (?:from|with) (.+?)(?: on telegram| in telegram)?[?!]*$"#,
        #"^what did (.+?) (?:write|send|say)(?: me)? (?:on|in) telegram[?!]*$"#,
        #"^(?:прочитай|проверь)(?: новые)? (?:сообщени\w*|чат) (?:от |с )?(.+?) в телеграм\w*[?!]*$"#,
        #"^что (?:мне )?(?:написал[аи]?|пишет) (.+?) в телеграм\w*[?!]*$"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    /// "Email Lola that I'm late", "напиши сообщение маме, что я еду", "напиши в телеграм Саше: …" → [contact, text]
    /// with the user's own wording.
    /// The words to send: "скажи ему спасибо" → "спасибо", "tell him thanks" → "thanks" (the owner speaks TO Aethera).
    static func messageText(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"^(скажи|передай|напиши)( ему| ей| его| им)? "#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"^(tell|say to|ask) (him|her|them) (that )?"#, with: "", options: [.regularExpression, .caseInsensitive])
    }

    static func send(_ raw: String) -> Intent? {
        let t = raw.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        let range = NSRange(t.startIndex..., in: t)
        if t.range(of: #"(telegram|телеграм|телег)"#, options: [.regularExpression, .caseInsensitive]) != nil {
            for re in telegramReadRules {
                guard let m = re.firstMatch(in: t, range: range), let a = Range(m.range(at: 1), in: t) else { continue }
                return Intent(tool: .telegramRead, args: [String(t[a])])
            }
            for re in telegramRules {
                guard let m = re.firstMatch(in: t, range: range), let a = Range(m.range(at: 1), in: t),
                      let b = Range(m.range(at: 2), in: t) else { continue }
                let who = t[a].replacingOccurrences(of: #"^(my|моей|моему|моя|мой) "#, with: "",
                                                    options: [.regularExpression, .caseInsensitive])
                return Intent(tool: .telegramSend, args: [who, Self.messageText(String(t[b]))])
            }
            return nil  // other Telegram phrasings go to the router
        }
        for (tool, re) in sendRules {
            guard let m = re.firstMatch(in: t, range: range), let a = Range(m.range(at: 1), in: t),
                  let b = Range(m.range(at: 2), in: t) else { continue }
            let who = t[a].replacingOccurrences(of: #"^(my|моей|моему|моя|мой) "#, with: "",
                                                options: [.regularExpression, .caseInsensitive])
            let text = Self.messageText(String(t[b]))
            guard !who.isEmpty, !text.isEmpty,
                  who.lowercased().range(of: #"^(it|this|that|me|him|her|them|us|мне|ему|ей|им|нам|это)$"#, options: .regularExpression) == nil
            else { continue }
            return Intent(tool: tool, args: [who, text])
        }
        return nil
    }

    /// Notes of a call or meeting (plan C3): "take notes", "record this call", "stop the notes"; "запиши этот звонок",
    /// "веди заметки", "останови запись". "Take a note that …" stays a note in Notes, and "write our conversation to my
    /// notes" a summary of the talk with Aethera — neither starts a recording. "start" / "stop", or nil.
    static func meetingNotes(_ s: String) -> String? {
        let start = #"^(please |(aethera|ethera|jarvis),? )?(start |begin )?(taking|take) (meeting |call )?notes( (of|for|on|during|in))?( (this|the|my|our) (call|meeting|conversation|zoom|meet))?( please)?$|^(please |(aethera|ethera|jarvis),? )?(start |begin )?(recording|record|transcribing|transcribe) (this|the|my|our) (call|meeting|zoom|meet|conversation)( please)?$|^(start|begin) (the )?(meeting|call) notes$|^(начни |давай )?(вести|веди|делай) (заметки|конспект)( (звонка|встречи|созвона))?$|^(начни |давай )?(запиши|записывай|записать) (этот |этого |эту |наш |нашу )?(звонок|созвон|встречу|митинг)$|^(начни|включи) запись (звонка|встречи|созвона)$|^конспектируй( (звонок|встречу))?$"#
        let stop = #"^(please |(aethera|ethera|jarvis),? )?(stop|end|finish)( taking)? (the |my )?(meeting |call )?(notes|note taking|recording)( (of )?(the|this) (call|meeting))?( please)?$|^(please )?(stop|end|finish) recording( (the|this) (call|meeting))?$|^(останови|остановить|закончи|заверши|выключи|стоп|хватит)( запись| заметки| записывать| вести заметки| конспект)( (звонка|встречи|созвона))?$"#
        if s.range(of: start, options: .regularExpression) != nil { return "start" }
        if s.range(of: stop, options: .regularExpression) != nil { return "stop" }
        return nil
    }

    /// Research mode: "research the company Bridge II", "give me detailed information about Bridge II", "найди всю
    /// информацию о компании Bridge II". Returns the topic; nil for the owner's own things ("info about my battery").
    static func research(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        let patterns = [
            #"^(?:please |can you |could you |(?:aethera|ethera|jarvis),? )?(?:do |make |run |start |prepare )?(?:me )?(?:a |an |some |the )?(?:full |deep |detailed |quick |short |small |big )?(?:research|investigation|report)(?: on| about| into| for| of)\s+(.+)$"#,
            #"^(?:please |can you |could you )?(?:research|investigate|look into|dig into)\s+(.+)$"#,
            #"^(?:please |can you |could you )?(?:give|get|find|collect|gather|bring|show) (?:me )?(?:all |full |detailed |more |some |the |any )?(?:the )?(?:info|information|details|data|everything|facts)(?: you can find)? (?:about|on)\s+(.+)$"#,
            #"^(?:please |can you |could you )?tell me (?:everything |all )?about (?:the )?(?:company|firm|business|startup|organi[sz]ation)\s+(.+)$"#,
            #"^(?:what can you find|what do you find|what can you dig up) (?:about|on)\s+(.+)$"#,
            #"^(?:what do you know|what is known|what's known) about (?:the )?(?:company|firm|business|startup)\s+(.+)$"#,
            #"^(?:пожалуйста,? |можешь )?(?:исследуй|изучи|проведи исследование(?: про| о| об| по)?|сделай (?:мне )?(?:полное |подробное |краткое |небольшое )?(?:исследование|отч[её]т)(?: про| о| об| по))\s+(.+)$"#,
            #"^(?:пожалуйста,? |можешь )?(?:найди|собери|дай|расскажи|покажи)(?: мне)? (?:всю |полную |подробную |какую-нибудь |какую-то )?(?:информацию|инфо|данные|сведения|вс[её])(?: что (?:сможешь|найдешь|найдёшь))? (?:о|об|про|по)\s+(.+)$"#,
            #"^(?:расскажи|что ты знаешь|что известно)(?: мне)? (?:вс[её] )?(?:о|об|про) компани[июи]\s+(.+)$"#,
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                  let r = Range(m.range(at: 1), in: s) else { continue }
            let topic = researchTopic(String(s[r]))
            guard topic.count >= 2, !isOwnThing(topic) else { return nil }
            return topic
        }
        return nil
    }

    /// Things on the owner's Mac or about Aethera/the owner, not the web: "my battery", "моей компании", "you",
    /// "budget.xlsx", "the screen" — they belong to other tools (code review 2026-11-14).
    static func isOwnThing(_ topic: String) -> Bool {
        let t = topic.lowercased()
        if t.range(of: #"\.[a-z0-9]{2,5}$"#, options: .regularExpression) != nil { return true }  // a file name
        if t.range(of: #"\b(file|files|folder|screen|tab|tabs|window|document|clipboard)\b|файл|папк|экран|вкладк|окн[оае]|буфер"#,
                   options: .regularExpression) != nil { return true }
        return t.range(of: #"^(my|me|mine|your|yours|you|yourself|us|our|ours|this|that|it|him|her|them|the weather|weather|the time|time)\b"#,
                       options: .regularExpression) != nil
            || t.range(of: #"^(мо[йеёияю]\w*|тво\w*|эт\w+|наш\w*|ваш\w*|сво\w*|себ\w*|теб\w*|мен\w*|нас|вас|него|неё|нее|них|ему|ей|им|погод\w*|врем\w*)(\s|$)"#,
                       options: .regularExpression) != nil
    }

    /// The topic without the wrapper words around it: "the company Bridge II in detail for me" → "Bridge II".
    static func researchTopic(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .!?,\"«»"))
        let lead = #"^(?:the |a |an )?(?:company|firm|business|startup|organi[sz]ation|компани[июи]|фирм[аеуы]|организаци[июи]) "#
        t = t.replacingOccurrences(of: lead, with: "", options: [.regularExpression, .caseInsensitive])
        let tail = #"(?:,? (?:and|и) (?:tell|give|send|show|make|write|расскажи|дай|сделай|пришли|покажи)\b.*|,? (?:in detail|in depth|detailed|briefly|in short|quickly|for me|please|instead|подробно|кратко|коротко|вкратце|пожалуйста|для меня|мне|вместо этого))+$"#
        t = t.replacingOccurrences(of: tail, with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #" (?:company|компани[июи])$"#, with: "", options: [.regularExpression, .caseInsensitive])
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " .!?,\"«»"))
    }

    /// Computer use, layer 1 — the phrasings people actually use, EN + RU, so the 2B router isn't needed for them.
    private static func computer(_ s: String, raw: String) -> Intent? {
        func has(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        // Agent mode: a job on the web with a result to bring back ("find X and tell me", "go to Y and check Z").
        if has(#"^(please |can you |could you |можешь |пожалуйста,? )?(find|look up|search for|check|compare|найди|поищи|узнай|проверь|сравни) .{3,} (and|и) (tell|say|show|read|let me know|скажи|расскажи|покажи|прочитай|сообщи)"#)
            || has(#"^(please |can you |можешь )?(go to|open|зайди на|открой) \S+ (and|и) (find|check|look|search|see|read|найди|проверь|посмотри|прочитай|узнай)"#) {
            return Intent(tool: .agentTask, args: [raw.trimmingCharacters(in: .whitespaces)])
        }
        // "Search the web for M1 Pro battery replacement price" is a search, not a battery question.
        // "Find the App Store email": a mail search, not a web search (before the line below sends searches on).
        if has(#"^(please )?(find|search( for)?|look for|найди|поищи)\b.*\b(e-?mails?|mails?|letters?|письм\w*)\b"#) {
            return Intent(tool: .mailReadLatest, args: GmailReader.query(in: s).map { [$0] } ?? [])
        }
        if has(#"^(search|find|look up|google|найди|поищи|загугли)\b"#) { return nil }
        func rest(after p: String) -> String? {
            guard let r = s.range(of: p, options: .regularExpression) else { return nil }
            let t = s[r.upperBound...].trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t.replacingOccurrences(of: #"\s+(app|приложение)$"#, with: "", options: .regularExpression)
        }
        if has(#"(screenshot|screen shot|скриншот|снимок экрана)"#) { return Intent(tool: .screenshot, args: []) }
        // Presentations: "next slide" / "следующий слайд" is a key, not a question about the screen (owner 13:37).
        if has(#"^(go to the )?(next|следующ\w*) (slide|слайд)|^(слайд )?вперед$"#) { return Intent(tool: .uiKey, args: ["right"]) }
        if has(#"^(go to the |go back to the )?(previous|last|предыдущ\w*|прошл\w*) (slide|слайд)|^(слайд )?назад$"#) {
            return Intent(tool: .uiKey, args: ["left"])
        }
        // Aethera's own browser: "open your browser", "sign in to Google" (the owner signs in himself).
        if has(#"^(open|show) (your|(aethera|ethera|jarvis)'?s?|the (aethera|jarvis)) browser|^(открой|покажи) (свой|твой) браузер|^(sign|log) in(to)? (to )?(google|gmail)( in your browser)?|^(войди|зайди) в (гугл|google|gmail|почту) в (своём|своем|твоём|твоем) браузере"#) {
            let signIn = has(#"(sign|log) in|войди|зайди в"#)
            return Intent(tool: .browserOpen, args: [signIn ? AgentBrowser.googleSignIn.absoluteString : "https://www.google.com"])
        }
        // The last dictation: say it, or type it again.
        if has(#"^(what did i (just )?(dictate|write|type|say in (the )?dictation)|read (back )?(my|the) (last )?dictation|что я (только что )?(надиктовал|продиктовал|написал голосом)|прочитай (мою )?(последнюю )?диктовку)"#) {
            return Intent(tool: .dictationRecall, args: [])
        }
        if has(#"^((type|paste|insert) (it|that|my (last )?dictation|what i dictated) (again|here)|(вставь|напечатай) (это |мою диктовку |то,? что я надиктовал )?(ещ[её] раз|снова|сюда))"#) {
            return Intent(tool: .dictationRetype, args: [])
        }
        // Edit Mode: rewrite the selected text in place ("make this more formal", "сократи это", "translate this to
        // Russian"). A plain "translate this" stays a screen question (said aloud).
        if has(#"^(please )?(make (this|it|that|the (selected )?text|the selection) (more |less |a bit |a little )?(formal|informal|polite|friendly|professional|casual|shorter|longer|clearer|simpler|concise|better|warmer|nicer|kinder|softer|stronger|persuasive|positive)\b|shorten (this|it|that)|rewrite (this|it|that)|rephrase (this|it|that)|fix (the )?(grammar|spelling|typos|mistakes)( in (this|it|that))?|(translate|turn) (this|it|that|the (selected )?text) (in)?to \w+|сократи (это|текст)|перепиши (это|текст)|исправь (ошибки|грамматику|текст|это)|сделай (это|текст) (более |менее )?(формальн|официальн|вежлив|дружелюбн|короче|длиннее|понятнее|проще|лучше|мягче)\w*|переведи (это|текст) на \w+)"#) {
            return Intent(tool: .textEdit, args: [raw.trimmingCharacters(in: .whitespaces)])
        }
        // Gmail first: "read my last three emails from my Gmail" went to screen reading (owner 14:27).
        if GmailReader.isAboutGmail(s) && has(#"(read|check|last|latest|new|newest|what|any|show|find|search|look for|прочитай|проверь|последн|нов|что|есть ли|найди|поищи)"#) {
            return Intent(tool: .mailReadLatest, args: GmailReader.query(in: s).map { [$0] } ?? [])
        }
        // Screen context: questions about what is on the screen or selected.
        if has(#"(what'?s|what is) (on|in) (my |the |this )?(screen|window|page)|what am i looking at|(read|summari[sz]e|translate|explain|proofread) (this|the|my)( selected)? (page|screen|text|selection|email|mail|message|article|document|error|code|paragraph|window)|summari[sz]e this|translate this|explain this|what does (this|it|the screen) say|что (у меня )?на экране|что я (сейчас )?вижу|(прочитай|перескажи|переведи|объясни|проверь) (это|экран|страницу|текст|письмо|сообщение|статью|ошибку|код|выделенное)|о ч[её]м (эта |это |этот )?(страница|статья|текст|письмо)"#) {
            return Intent(tool: .screenRead, args: [raw.trimmingCharacters(in: .whitespaces)])
        }
        // Memory (M1).
        if has(#"(off the record|don'?t record|не записывай|не запоминай это)"#) { return Intent(tool: .offRecord, args: []) }
        if has(#"(what do you (know|remember) about me|what have i told you|что ты (знаешь|помнишь) (обо|про) (мне|меня))"#) {
            return Intent(tool: .memoryRecall, args: [""])
        }
        if let topic = rest(after: #"^(what did i (say|ask|tell you)( you)? about|what do you remember about|что я (говорил|спрашивал|рассказывал) (про|о)|что ты помнишь (про|о))\s+"#) {
            return Intent(tool: .memoryRecall, args: [topic])
        }
        if let topic = rest(after: #"^(forget|забудь)( that| about| what| про| о| что)?\s+"#) {
            return Intent(tool: .memoryForget, args: [topic])
        }
        let rememberPrefix = #"^(remember|запомни)( that| what| что)?\s*:?\s+"#
        if has(rememberPrefix) {
            let original = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
            let text = original.replacingOccurrences(of: rememberPrefix, with: "", options: [.regularExpression, .caseInsensitive])
            if !text.isEmpty { return Intent(tool: .memorySave, args: [text]) }
        }
        // Layer 3: press something in the app in front.
        if let item = rest(after: #"^(choose|select|выбери)\s+"#),
           let r = item.range(of: #"\s+(from|in) (the )?(.+?) menu$|\s+в меню\s+(.+)$"#, options: .regularExpression) {
            let menu = item[r].replacingOccurrences(of: #"^\s+(from|in) (the )?|\s+menu$|^\s+в меню\s+"#, with: "",
                                                     options: .regularExpression)
            return Intent(tool: .uiClick, args: ["\(menu) > \(item[..<r.lowerBound])"])
        }
        if let key = rest(after: #"^(press|hit|нажми)( the| на)?\s+"#).flatMap(UIControl.keyName) {
            return Intent(tool: .uiKey, args: [key])
        }
        if has(#"^(scroll|прокрути|пролистай|листай)\b"#) {
            let dir = has(#"(to the top|top|наверх|в начало|в самый верх)"#) ? "top"
                : has(#"(to the bottom|bottom|в конец|в самый низ)"#) ? "bottom"
                : has(#"\b(up|вверх|выше)\b"#) ? "up" : "down"
            return Intent(tool: .uiScroll, args: [dir])
        }
        let typePrefix = #"^(type|напечатай|набери|впиши)( in| out)?\s*:?\s+"#
        if has(typePrefix) {
            // The user's own casing and punctuation are what gets typed.
            let original = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = original.replacingOccurrences(of: typePrefix, with: "", options: [.regularExpression, .caseInsensitive])
            if !text.isEmpty { return Intent(tool: .uiType, args: [text]) }
        }
        if let label = rest(after: #"^(click|press|tap|hit|нажми|кликни)( on)?( the| на)?\s+"#) {
            let clean = label.replacingOccurrences(of: #"\s+(button|кнопку)$|^(button|кнопку)\s+"#, with: "",
                                                   options: .regularExpression)
            return Intent(tool: .uiClick, args: [clean])
        }
        // Layer 2: browser tabs, Notes, Mail, Shortcuts.
        if let name = rest(after: #"^(run|start)( the| my)? shortcut\s+|^(запусти|выполни) (команду|шорткат|быструю команду)\s+"#) {
            return Intent(tool: .shortcutRun, args: [name])
        }
        if has(#"(close (this |the )?tab|закрой вкладку)"#) { return Intent(tool: .browserTabs, args: ["close", ""]) }
        if let t = rest(after: #"^(switch to|go to) (the )?tab\s+|^(переключись на|открой) вкладку\s+"#) {
            return Intent(tool: .browserTabs, args: ["switch", t])
        }
        if has(#"((what|which) tabs|list (my |the )?tabs|tabs (are )?open|какие вкладки)"#) {
            return Intent(tool: .browserTabs, args: ["list", ""])
        }
        if has(#"(what page is this|what'?s this page|какая (это )?страница|что за страница)"#) {
            return Intent(tool: .browserTabs, args: ["current", ""])
        }
        // "Write our conversation to my notes": the note is a summary of what was really said (marker; AssistantTurns
        // fills it) — the router wrote its own invented "summary" (owner 2026-11-13 14:57).
        if has(#"(conversation|chat|talk|discussion|what we (talked|discussed)|разговор|беседу|диалог|о ч[её]м мы говорили).*(note|заметк)|(note|notes|заметк\w*).*(conversation|our chat|what we (talked|discussed)|разговор|беседу|диалог)"#) {
            return Intent(tool: .notesCreate, args: [Self.conversationNote])
        }
        let notePrefix = #"^((make|create|take|write) a note( that| saying)?|note that|запиши в заметки|создай заметку|запиши заметку)\s*:?\s*"#
        if has(notePrefix) {
            // The note keeps the user's own capitals ("Call Akmal"), so it is cut from the raw words.
            let original = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
            let text = original.replacingOccurrences(of: notePrefix, with: "",
                                                     options: [.regularExpression, .caseInsensitive])
            if !text.isEmpty { return Intent(tool: .notesCreate, args: [text]) }
        }
        if has(#"((read|check) (my )?(latest |new )?(mail|e-?mails?)|any new e-?mails?|проверь почту|что нового в почте|последние письма)"#) {
            return Intent(tool: .mailReadLatest, args: [])
        }
        // "What is in the buffer" is how Uzbek "bufer" / Russian "буфер" come out read into English: the clipboard,
        // never the screen (the 4B tipped to screen_read once a tool line was added, 2026-11-17).
        if has(#"(clipboard|буфер(е|а)? обмена|что я скопировал|what did i copy|^what('?s| is) (in|on) (the |my )?buffer\??$)"#) {
            return Intent(tool: .clipboardRead, args: [])
        }
        if has(#"\b(battery|заряд|батаре)"#) { return Intent(tool: .systemInfo, args: ["battery"]) }
        // The clock is code: "what's time for now" went to "front app" and the model said "The time is now, sir"
        // (owner 2026-11-13 16:04).
        if has(#"(what'?s|what is|tell me) (the )?time(?!\s+(in|of|for the|at|does|is (the|my|our)|zone))|what time is it(?! in)|current time|asked (you )?about (the )?time|сколько (сейчас )?времени|который (сейчас )?час"#) {
            return Intent(tool: .systemInfo, args: ["time"])
        }
        if has(#"(what'?s|what is) (the |today'?s )?date|what day is (it|today)|какое (сегодня )?число|какой сегодня день"#) {
            return Intent(tool: .systemInfo, args: ["date"])
        }
        if has(#"(disk space|free space|storage left|how much space|место на диске|свободного места|сколько места)"#) {
            return Intent(tool: .systemInfo, args: ["disk"])
        }
        if has(#"(what|which) apps|apps are (open|running)|running apps|какие (приложения|программы)"#) {
            return Intent(tool: .systemInfo, args: ["apps"])
        }
        if has(#"(louder|volume up|turn it up|громче|прибавь звук)"#) { return Intent(tool: .volumeSet, args: ["up"]) }
        if has(#"(quieter|volume down|turn it down|тише|убавь звук)"#) { return Intent(tool: .volumeSet, args: ["down"]) }
        if has(#"^(unmute|включи звук)"#) { return Intent(tool: .volumeSet, args: ["unmute"]) }
        if has(#"^(mute|выключи звук|без звука)"#) { return Intent(tool: .volumeSet, args: ["mute"]) }
        if has(#"^(set (the )?)?(volume|громкость)\b"#) {
            let n = s.filter(\.isNumber)
            return Intent(tool: .volumeSet, args: [n.isEmpty ? "up" : n])
        }
        if has(#"(minimi[sz]e|сверни)"#) { return Intent(tool: .windowControl, args: ["minimize"]) }
        if has(#"(full ?screen|на весь экран|полноэкранн)"#) { return Intent(tool: .windowControl, args: ["fullscreen"]) }
        if has(#"(close (this |the )?window|закрой (это )?окно)"#) { return Intent(tool: .windowControl, args: ["close"]) }
        if has(#"(how many files|сколько файлов)"#) { return Intent(tool: .fileQuery, args: ["count", s]) }
        if has(#"(newest|latest|last|recent|последн|нов\w+) (download|file|загрузк|файл)"#) {
            return Intent(tool: .fileQuery, args: ["recent", s])
        }
        if has(#"(how big|size of|размер|сколько весит).*(download|document|desktop|загрузк|документ|рабоч)"#) {
            return Intent(tool: .fileQuery, args: ["size", s])
        }
        if has(#"(what'?s in|list|покажи что|что (лежит )?в).*(downloads|documents|desktop|загрузк|документ|рабоч)"#) {
            return Intent(tool: .fileQuery, args: ["list", s])
        }
        if let what = rest(after: #"^(delete|remove|trash|удали|выкинь)\s+"#) {
            return Intent(tool: .fileTrash, args: [what, what])
        }
        if let app = rest(after: #"^(hide|скрой)\s+"#) { return Intent(tool: .appControl, args: ["hide", app]) }
        if let app = rest(after: #"^(switch to|переключись на)\s+"#) { return Intent(tool: .appControl, args: ["switch", app]) }
        if let app = rest(after: #"^(quit|exit|close|закрой|выйди из)\s+"#) { return Intent(tool: .appControl, args: ["quit", app]) }
        return nil
    }

    /// "Remind me at 6 to send the invoice", "напомни завтра в 9 что нужно позвонить": the time goes to TimeParser,
    /// the task keeps the user's words. The 2B turned "at 6" into 17:00 and translated English tasks into Russian.
    /// Without a separator ("to/about/что/чтобы/про") the model decides; without a time the turn asks "when?".
    /// "Open the Aethera app", "show my conversations", "открой окно Aethera" → which section of the window.
    static func appWindow(_ s: String) -> String? {
        guard s.range(of: #"^(please )?(open|show)( me)? (the |my |your )?(aethera|jarvis'?s?)( app| window| application)?$|^(open|show)( me)? (the |my )?(conversations|conversation history|chat history|dictations|memories|skills|call notes|meeting notes)( window| page)?$|^(открой|покажи) (мои )?(заметки|записи) (звонков|встреч)$|^(открой|покажи) (окно |приложение )?(aethera|аэтера|джарвиса?)$|^(открой|покажи) (мои |наши )?(разговоры|переписку|диктовки|историю разговоров)"#,
                      options: .regularExpression) != nil else { return nil }
        if s.range(of: #"dictation|диктовк"#, options: .regularExpression) != nil { return "dictations" }
        if s.range(of: #"memor"#, options: .regularExpression) != nil { return "memory" }
        if s.range(of: #"call notes|meeting notes|звонков|встреч"#, options: .regularExpression) != nil { return "notes" }
        if s.range(of: #"skill"#, options: .regularExpression) != nil { return "skills" }
        return "conversations"
    }

    /// Files: a dashboard from a table, or a question about a document. Before the folder rules — "что в документе
    /// budget.docx" is not a folder listing. A plain "summarize this document" stays a screen question.
    static func document(_ s: String, raw: String) -> Intent? {
        func has(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        let said = raw.trimmingCharacters(in: .whitespaces)
        if has(#"\b(make|create|build|generate|draw|сделай|создай|построй|собери|нарисуй)\b.*\b(dashboard|дашборд)"#) {
            return Intent(tool: .dashboardMake, args: [said])
        }
        let named = has(#"\b[\p{L}\d_-]+\.(docx|xlsx|pptx|pdf|csv|txt)\b"#)
        guard named || has(#"\b(file|excel|spreadsheet|sheet|word (file|doc|document)|pdf|csv|powerpoint|presentation|deck|файл(е|а|у|ом)?|таблиц\w*|эксел\w*|ворд\w*|пдф|презентаци\w*)\b"#) else {
            return nil
        }
        if has(#"\b(make|create|build|draw|сделай|создай|построй|нарисуй)\b.*\b(chart|graph|график\w*|диаграмм\w*)"#) {
            return Intent(tool: .dashboardMake, args: [said])
        }
        if has(#"(what'?s|what is|what) (in|inside)|how (many|much)|\b(total|sum|average|summari[sz]e|sum up|read|tell me|explain|overview|main points|key points|biggest|largest|smallest|highest|lowest|top)\b|сколько|итог|сумм\w*|средн\w*|прочитай|перескажи|о ч[её]м|что (в|внутри)|сам(ый|ая|ое|ые) |главн\w*|основн\w*"#) {
            return Intent(tool: .documentRead, args: [said])
        }
        return nil
    }

    static func reminder(_ raw: String) -> Intent? {
        let t = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        guard let head = t.range(of: #"^(please\s+)?(remind me|напомни( мне)?)\b\s*"#, options: [.regularExpression, .caseInsensitive])
        else { return nil }
        let body = String(t[head.upperBound...])
        guard let sep = body.range(of: #"\s(to|about|that|что|чтобы|про)\s"#, options: [.regularExpression, .caseInsensitive])
                ?? (body.lowercased().hasPrefix("to ") ? body.range(of: "to ") : nil)
        else { return nil }
        let when = String(body[..<sep.lowerBound]).trimmingCharacters(in: .whitespaces)
        let task = String(body[sep.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !task.isEmpty else { return nil }
        return Intent(tool: .reminderCreate, args: [when, task])
    }

    private static func music(_ s: String) -> String? {
        let table: [(String, String)] = [
            (#"^(pause|stop|turn off)( the)? (music|song)$|^pause$|^(пауза|стоп)$|^(останови|выключи|поставь на паузу) (музыку|песню)$"#, "pause"),
            (#"^(play|resume)( the)?( music)?$|^(включи|продолжи) (музыку|песню)$"#, "play"),
            (#"^(next|skip)( (song|track))?$|^следующ(ий|ая|ую)( (трек|песня|песню))?$|^дальше$"#, "next"),
            (#"^previous( (song|track))?$|^предыдущ(ий|ая|ую)( (трек|песня|песню))?$|^назад$"#, "previous"),
        ]
        return table.first { s.range(of: $0.0, options: .regularExpression) != nil }?.1
    }

    private static func timer(_ s: String) -> String? {
        guard s.range(of: #"^(set (a )?)?timer\b|^(поставь |заведи )?таймер\b"#, options: .regularExpression) != nil,
              TimeParser.duration(s) != nil
        else { return nil }
        let r = s.range(of: #"(for|на)\s+(.+)$"#, options: .regularExpression)
        return r.map { String(s[$0]).replacingOccurrences(of: #"^(for|на)\s+"#, with: "", options: .regularExpression) }
    }

    private static func calendarDay(_ s: String) -> String? {
        let asks = s.range(of: #"(what'?s on my calendar|my (schedule|calendar|meetings)|что у меня|какие (у меня )?встречи|мои встречи|по календарю|в календаре)"#,
                           options: .regularExpression) != nil
        guard asks else { return nil }
        if s.contains("tomorrow") || s.contains("завтра") { return s.contains("завтра") ? "завтра" : "tomorrow" }
        if s.contains("today") || s.contains("сегодня") { return s.contains("сегодня") ? "сегодня" : "today" }
        return nil
    }

    /// "Open YouTube", "открой инстаграм", "open github.com in Chrome" → the target. Files/notes/apps are not sites.
    private static func openTarget(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        guard let r = s.range(of: #"^(open|launch|go to|открой|запусти|зайди на|перейди на)\s+"#,
                              options: [.regularExpression, .caseInsensitive])
        else { return nil }
        // "Open X and do Y": X is what to open (the rest is not part of a site or app name).
        var target = String(s[r.upperBound...]).replacingOccurrences(of: #"\s+(and|и)\s+.*$"#, with: "",
                                                                      options: [.regularExpression, .caseInsensitive])
        target = target.replacingOccurrences(of: #"\s+(in|в)\s+(chrome|safari|хроме|сафари)$"#, with: "",
                                             options: [.regularExpression, .caseInsensitive])
        let lower = target.lowercased()
        guard !target.isEmpty,
              lower.range(of: #"\b(file|файл|note|заметк|folder|папк)"#, options: .regularExpression) == nil,
              // "Open it again" points back at the last command (ContextRouter) — it is not a site called "it".
              lower.range(of: #"^(it|that|this|them|это|его|её|их)\b"#, options: .regularExpression) == nil
        else { return nil }
        return target
    }
}
