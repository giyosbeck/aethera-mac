import Foundation

/// The commands said every day in a few fixed words, done at once (< 1 ms, the AI takes about a second). Only a sentence
/// understood whole belongs here: each pattern covers all of it, and an app or site must be one that is known. Until
/// 2026-12-15 a rule acted on the part it recognised — "the volume to twenty five percent" just went up, "open Zoom,
/// sorry, Terminal" was looked up on Google, and a timer ran for the first number it found.
enum RuleRouter {
    static func route(_ raw: String) -> Intent? {
        let said = raw.trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
            .replacingOccurrences(of: #"^((please|can you|could you|пожалуйста|можешь|давай)[\s,]+)+|[\s,]+(please|for me|now|пожалуйста|сейчас)$"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
        let s = said.lowercased().replacingOccurrences(of: "ё", with: "е")
        func all(_ p: String) -> Bool { s.range(of: "^(\(p))$", options: .regularExpression) != nil }

        // "Open Spotify and play music": the player is told directly (that also starts the app).
        if all(#"(open|launch|start|открой|запусти|включи) (spotify|apple music|music|спотифай) (and|и) (play|start|put on|включи|поставь|запусти)( some| the| my)?( music| something| музыку| что-нибудь)?( in (it|spotify|music))?"#) {
            return Intent(tool: .musicControl, args: ["play"])
        }
        if let action = music.first(where: { all($0.0) })?.1 { return Intent(tool: .musicControl, args: [action]) }
        if let action = volume.first(where: { all($0.0) })?.1 { return Intent(tool: .volumeSet, args: [action]) }
        if let m = s.wholeMatch(of: #/(?:(?:set|turn|put|поставь|сделай|установи) )?(?:the |my )?(?:volume|sound|громкость|звук)(?: level)?(?: to| at| на)? (\d{1,3})(?: ?%| percent| процент\p{L}*)?/#) {
            return Intent(tool: .volumeSet, args: [String(m.output.1)])
        }
        // One number and one unit; anything longer ("an hour and a half", "5, no, 7 minutes") is read by the AI.
        if let m = s.wholeMatch(of: #/(?:(?:set|start|поставь|заведи|засеки) )?(?:me )?(?:a |the )?(?:timer|таймер) (?:for |на )?((?:\S+ )?(?:hours?|minutes?|min|seconds?|sec|час|часа|часов|минуту|минуты|минут|секунду|секунды|секунд))/#),
           TimeParser.duration(String(m.output.1)) != nil {
            return Intent(tool: .timerSet, args: [String(m.output.1)])
        }
        if let what = info.first(where: { all($0.0) })?.1 { return Intent(tool: .systemInfo, args: [what]) }
        if let section = appWindow(s) { return Intent(tool: .appWindow, args: [section]) }
        if let uzbek = uzbek(raw) { return uzbek }

        func target(after verb: String) -> String? {
            guard let r = said.range(of: "^(\(verb))\\s+", options: [.regularExpression, .caseInsensitive]) else { return nil }
            return String(said[r.upperBound...])
        }
        // Only an app's name: "close the deal with Akmal", "закрой сделку" are not apps (they went to quit, 2026-12-14).
        if let app = target(after: "hide|скрой"), AppLauncher.isAppName(app) { return Intent(tool: .appControl, args: ["hide", app]) }
        // "Close the music" is the song, not the app of that name.
        if let app = target(after: "quit|exit|close|закрой|выйди из"), AppLauncher.isAppName(app),
           app.wholeMatch(of: #/(the |my )?(music|музыку)/#.ignoresCase()) == nil {
            return Intent(tool: .appControl, args: ["quit", app])
        }
        if let place = target(after: "open|launch|go to|switch to|открой|запусти|зайди на|перейди на|переключись на")?
            .replacingOccurrences(of: #"\s+((in|в)\s+(chrome|safari|хроме|сафари)|in an? new (tab|window)|в нов(ой вкладке|ом окне))$"#, with: "", options: [.regularExpression, .caseInsensitive]),
           isKnownPlace(place) { return Intent(tool: .browserOpen, args: [place]) }
        return nil
    }

    /// An installed app, a site from the list, an address ("habr.com") or a standard folder — nothing that would have to
    /// be guessed at.
    private static func isKnownPlace(_ name: String) -> Bool {
        AppLauncher.isAppName(name) || SiteResolver.isKnownSite(name)
            || (name.wholeMatch(of: #/[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}/#) != nil
                && name.firstMatch(of: #/\.(pdf|docx?|xlsx?|pptx?|csv|txt|md|png|jpe?g|heic|gif|mp[34]|mov|zip|key|pages|numbers|html?|json)$/#.ignoresCase()) == nil)
            || (FileFinder.folder(in: name) != nil && FileFinder.keywords(name).isEmpty)
    }

    private static let music = [
        (#"(pause|stop|turn off)( the| my)? (music|song|video)|pause|пауза|стоп|(останови|выключи|поставь на паузу) (музыку|песню|видео)"#, "pause"),
        (#"(play|resume)( the| some| my)? music|play|resume|(включи|продолжи|поставь) (музыку|песню)"#, "play"),
        (#"((play|skip to) )?(the )?next( (song|track|one))?|skip( (the|this))?( (song|track|one))?|(включи )?следующ(ий|ая|ую)( (трек|песня|песню))?|дальше"#, "next"),
        (#"((play|go back to) )?(the )?previous( (song|track|one))?|(включи )?предыдущ(ий|ая|ую)( (трек|песня|песню))?|назад"#, "previous"),
        (#"((make|put|turn|exit) )?((it|(the|this|my)( youtube)? video|video) )?((in|on|to) )?full ?screen( the video| it)?|(видео )?на весь экран"#, "fullscreen"),
    ]

    private static let volume = [
        (#"(make it |a (little|bit) )?louder|turn it up( a (little|bit|little bit))?|(turn up the (volume|sound|music)|volume up|turn the (volume|sound|music) up)|(сделай )?(по)?громче|(прибавь|увеличь) (звук|громкость)"#, "up"),
        (#"(make it |a (little|bit) )?quieter|turn it down( a (little|bit|little bit))?|(turn down the (volume|sound|music)|volume down|turn the (volume|sound|music) down)|(сделай )?(по)?тише|(убавь|уменьши) (звук|громкость)"#, "down"),
        (#"mute( (it|the sound|the volume))?|(выключи|отключи) звук|без звука"#, "mute"),
        (#"unmute( (it|the sound|the volume))?|включи звук"#, "unmute"),
    ]

    private static let info = [
        (#"(how much|what'?s( the| my)?|what is( the| my)?) battery( level)?( (is|do i have))?( left)?|battery( level| status)?|(сколько|какой)( осталось)? заряда?( батареи)?( осталось)?"#, "battery"),
        (#"how much (disk |free |storage )?space( is| do i have)?( left| free)?( on my (mac|disk))?|сколько (свободного )?места( осталось)?( на диске)?"#, "disk"),
        (#"(what|which) apps are (open|running)( right)?|какие (приложения|программы) (открыты|запущены)"#, "apps"),
    ]

    /// "Open the Aethera app", "show my conversations", "открой окно Aethera" → which section of the window.
    static func appWindow(_ s: String) -> String? {
        guard s.range(of: #"^(please )?(open|show)( me)? (the |my |your )?(aethera|jarvis'?s?)( studio)?( app| window| application)?$|^(open|show)( me)? (the |my )?(conversations|conversation history|chat history|dictations|memories|skills|dashboards)( window| page)?$|^(открой|покажи) (окно |приложение )?(aethera|аэтера|джарвиса?)( studio| студи[яю])?$|^(открой|покажи) (мои |наши )?(разговоры|переписку|диктовки|историю разговоров|дашборды)$"#,
                      options: .regularExpression) != nil else { return nil }
        if s.range(of: #"dictation|диктовк"#, options: .regularExpression) != nil { return "dictations" }
        if s.range(of: #"memor"#, options: .regularExpression) != nil { return "memory" }
        if s.range(of: #"skill"#, options: .regularExpression) != nil { return "skills" }
        if s.range(of: #"dashboards|дашборды"#, options: .regularExpression) != nil { return "dashboards" }
        return s.range(of: #"studio|студи"#, options: .regularExpression) != nil ? "home" : "conversations"
    }

    /// Uzbek quick commands — timer, music, volume and "X ni och" — with no AI request (owner 2026-12-14). Uzbek puts the
    /// verb last, and number words are digits by now (UzbekNumbers, AssistantTurns).
    static func uzbek(_ raw: String) -> Intent? {
        let said = UzbekText.normalizedApostrophes(raw).trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
            .replacingOccurrences(of: #"^(?i)((ha|yo'q|yoq|xo'p|bo'pti|mayli|qara|iltimos|endi|hozir|menga|bitta)[\s,.!]+)+"#,
                                  with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)[\s,]+(menga|iltimos)$"#, with: "", options: .regularExpression)
        let s = said.lowercased()
        func all(_ p: String) -> Bool { s.range(of: "^(\(p))$", options: .regularExpression) != nil }
        let song = "(musiqa|muzika|qo'shiq|ashula|trek)"
        // "Spotifydan muzika qo'y": the player named is the one told (MediaControl reads the whole command).
        let music: [(String, String)] = [
            ("(spotifyda(n)? )?" + song + "(ni)? (to'xtat|o'chir)" + ending + "|pauza( qil" + ending + ")?", "pause"),
            ("(spotifyda(n)? )?" + song + "(ni)? (yoq|qo'y|davom ettir)" + ending, "play"),
            ("keyingi(si)?( " + song + ")?(ni|qa|ga|siga|sini)?( (qo'y|o't|o'tkaz)" + ending + ")?", "next"),
            ("(oldingi|avvalgi)(si)?( " + song + ")?(ni|qa|ga|siga|sini)?( (qo'y|o't|qayt|qaytar)" + ending + ")?", "previous"),
        ]
        if let action = music.first(where: { all($0.0) })?.1 { return Intent(tool: .musicControl, args: [action]) }
        // "5 daqiqaga taymer qo'y": one number and unit, given to TimeParser in English (it knows no Uzbek units).
        // "Soat 6 da" is a time of day (the unit comes first) and "1 soat 30 daqiqa" two units: the AI reads those.
        let number = #"(\d+) ?(soniya|sekund|daqiqa|minut|soat)(ga|lik|likka)?"#, set = "(qo'y|o'rnat|yoq|boshla|belgila)" + ending
        if all(number + "( uchun)? taymer(ni)?( " + set + ")?|taymer(ni)? " + number + "( " + set + ")?"),
           let m = s.firstMatch(of: #/(\d+) ?(soniya|sekund|daqiqa|minut|soat)/#), let n = Int(m.output.1) {
            let unit = ["soniya": "second", "sekund": "second", "soat": "hour"][String(m.output.2)] ?? "minute"
            return Intent(tool: .timerSet, args: ["\(n) \(unit)\(n == 1 ? "" : "s")"])
        }
        let sound = "(ovoz|zvuk|tovush)(i|ni|ini)?"
        let volume: [(String, String)] = [
            ("(" + sound + " )?(sal )?((balandroq|baland) qil|balandroq|ko'tar|kuchaytir|balandlat)" + ending, "up"),
            ("(" + sound + " )?(sal )?((pastroq|past) qil|pastroq|pasaytir|kamaytir)" + ending, "down"),
            (sound + " o'chir" + ending, "mute"),
            (sound + " yoq" + ending, "unmute"),
        ]
        if let action = volume.first(where: { all($0.0) })?.1 { return Intent(tool: .volumeSet, args: [action]) }
        if let m = s.wholeMatch(of: #/(?:ovoz|zvuk)(?:ni)? (\d{1,3})(?: foiz)?(?: ?ga)?(?: (?:qil|qo'y)(?:ing|gin)?)?/#) {
            return Intent(tool: .volumeSet, args: [String(m.output.1)])
        }
        // "YouTubeni och", "Google Chrome'ni ochvor", "Telegram ni och": the name without its case ending — but the whole
        // word first, since the ending is often left out and some names end in "ni" ("Gemini och" is not "Gemi").
        guard let verb = said.range(of: "(?i) och" + ending + "$", options: .regularExpression) else { return nil }
        let whole = String(said[..<verb.lowerBound]).trimmingCharacters(in: .whitespaces)
        let bare = whole.replacingOccurrences(of: #"(?i)('| )?ni$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return [whole, bare].first(where: isKnownPlace).map { Intent(tool: .browserOpen, args: [$0]) }
    }

    /// What follows a verb's stem when it is a request: "och" (open) is said as "oching", "ochvor", "ochaver", "ochib ber",
    /// "ochib yubor-chi". A statement has other endings and is left alone: "ochdim", "ochiq", "yopib uyga ketdim".
    static let ending = #"(?:i?ng|gin|(?:vor|aver)(?:i?ng|gin)?|i?b[ -]?(?:ber|yubor|tur|qo'y|tashla|ko'r|chiq)(?:ing|gin|vor|aver|asanmi|asizmi|a olasanmi|a olasizmi)?)?(?:[ -]?chi)?\b"#
}
