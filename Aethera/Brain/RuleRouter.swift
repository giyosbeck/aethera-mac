import Foundation

/// Deterministic fast path for unambiguous commands (music, timers, "open X").
/// Why: these need no model — < 1 ms instead of ~300 ms — and small models are weakest at exactly this kind of
/// slot copying (F0: 2B lost points only on argument wording). Anything not matched goes to the LLM router.
enum RuleRouter {
    static func route(_ raw: String) -> Intent? {
        let s = raw.lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
        if let music = music(s) { return Intent(tool: .musicControl, args: [music]) }
        if let timer = timer(s) { return Intent(tool: .timerSet, args: [timer]) }
        if let section = appWindow(s) { return Intent(tool: .appWindow, args: [section]) }
        // "Open / close your browser", "not my browser": Aethera has no browser of its own (since 2026-12-14) — a reply,
        // never a search for "your browser" or a quit of the owner's browser (it quit his and then opened google.com,
        // 2026-11-13 17:31).
        if s.range(of: #"^(please )?(close|hide|shut)( down)? (your|(aethera|ethera|jarvis)'?s?|the (aethera|jarvis)|own|that|the|this)? ?browser|^(please )?(open|show) (your|(aethera|ethera|jarvis)'?s?|the (aethera|jarvis)|your own) browser|not my browser|(закрой|скрой) (свой|твой|этот)? ?браузер|^(открой|покажи) (свой|твой) браузер|не мой браузер"#,
                   options: .regularExpression) != nil {
            return Intent(tool: .answer, args: [raw.trimmingCharacters(in: .whitespaces)])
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

    /// Computer use, layer 1 — the phrasings people actually use, EN + RU, so the 2B router isn't needed for them.
    private static func computer(_ s: String, raw: String) -> Intent? {
        func has(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        // "Search the web for M1 Pro battery replacement price" is a search, not a battery question.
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
        // Layer 2: browser tabs.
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
        guard s.range(of: #"^(please )?(open|show)( me)? (the |my |your )?(aethera|jarvis'?s?)( app| window| application)?$|^(open|show)( me)? (the |my )?(conversations|conversation history|chat history|dictations|memories|skills)( window| page)?$|^(открой|покажи) (окно |приложение )?(aethera|аэтера|джарвиса?)$|^(открой|покажи) (мои |наши )?(разговоры|переписку|диктовки|историю разговоров)"#,
                      options: .regularExpression) != nil else { return nil }
        if s.range(of: #"dictation|диктовк"#, options: .regularExpression) != nil { return "dictations" }
        if s.range(of: #"memor"#, options: .regularExpression) != nil { return "memory" }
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
