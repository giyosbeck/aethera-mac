import Foundation

/// Rules for the follow-up window, from the owner's first real session (2026-11-12): saying "пока", "ничего не
/// надо", "gone", "bye" kept getting long answers and reopened the window — an endless chat he couldn't stop.
enum Conversation {
    private static let closingWords = #"thanks|thank you( very much)?|thx|bye|goodbye|good bye|see you( later)?|good ?night|that'?s all|that is all|that'?s it|nothing( else)?|never ?mind|stop|stop it|enough|no thanks|no thank you|no|nope|gone|cancel|спасибо|пока|до свидания|до встречи|спокойной ночи|ничего( не надо)?|не надо|хватит|всё|все|стоп|отбой|отмена|нет|бай|бай-бай|байбай|paka|poka|poka-poka|xayr|hayr|ko'rishguncha"#
    /// Words that may surround a closing without changing it: "Okay, stop it, bye", "Ладно, спасибо, сэр".
    /// "окей"/"ок" are here because Parakeet sometimes writes the owner's English "okay, bye" in Cyrillic.
    private static let fillerWords = #"ok|okay|okej|okey|alright|all right|so|well|then|now|for now|it|sir|please|aethera|ethera|jarvis|um+|uh+|er+|hmm+|bro|dude|buddy|aka|окей|ок|ладно|хорошо|ну|тогда|сэр|пожалуйста|этера|айсера|джарвис|эм+|э+|ммм*|бро|братан|ака"#
    private static func wholeUtterance(of words: String) -> NSRegularExpression {
        let sep = #"[\s,.!?-]+"#
        return try! NSRegularExpression(
            pattern: #"^\s*(?:(?:"# + fillerWords + ")" + sep + ")*(?:" + words + ")(?:" + sep + "(?:" + words + "|"
                + fillerWords + #"))*[\s.!?,-]*$"#,
            options: [.caseInsensitive])
    }
    private static let closing = wholeUtterance(of: closingWords)

    /// "Thanks", "Okay, stop it, bye", "пока" — end the conversation instead of answering. Every word must be a
    /// closing or filler word, so "No, open YouTube instead" is still a command.
    static func isClosing(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return closing.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
    }

    private static let leadingFiller = try! NSRegularExpression(
        pattern: #"^\s*((uh+|um+|er+|so|okay|ok|okej|and|well|now|then|ну|и|а|так|э+|эм+|ладно|окей)[\s,.!-]+)+"#,
        options: [.caseInsensitive])

    /// The command without leading fillers: "Uh search for Claude", "And search for Claude" → "search for Claude" (the
    /// filler hid the YouTube follow-up from the rules, owner 2026-11-13).
    static func core(_ text: String) -> String {
        let r = NSRange(text.startIndex..., in: text)
        let stripped = leadingFiller.stringByReplacingMatches(in: text, range: r, withTemplate: "")
        return stripped.isEmpty ? text : stripped
    }

    /// "And asked." — a tail of something, not a request. The 4B answered it with an invented "YouTube is not
    /// installed on your Mac" (2026-11-13).
    static func isFragment(_ text: String) -> Bool {
        let words = Speculator.key(text).split(separator: " ")
        // Two words at most ("And asked."): "So, summarize it" is a whole command (owner 10:02, it was dropped).
        guard let first = words.first, words.count <= 2 else { return false }
        return ["and", "but", "or", "so", "и", "а", "но", "или"].contains(first)
    }

    /// In the follow-up window, a single stray word ("Nooo", "Джурман") is far more likely noise or talk to
    /// someone else than a command — ignore it unless a rule recognises it as a command.
    /// Parakeet knows 25 European languages: speech it can't place (Uzbek, mumbling, a TV) comes out as Polish or Czech
    /// ("Ale go protaję się volarma?" — owner 2026-11-13 09:06, answered with an invented "You are doing well").
    /// Aethera speaks English and Russian, so Latin letters with diacritics mean "not understood".
    static func isForeign(_ text: String) -> Bool {
        var foreign = 0, letters = 0
        for s in text.unicodeScalars where CharacterSet.letters.contains(s) {
            letters += 1
            if (0x00C0...0x024F).contains(s.value) || (0x1E00...0x1EFF).contains(s.value) { foreign += 1 }
        }
        return letters > 0 && foreign > 0
    }

    private static let ownStuffRE = try! NSRegularExpression(
        pattern: #"\b(my|mine|do i have|i have|my mac|this mac|downloads?|desktop|folder|files?|images?|photos?|pictures?|videos?|emails?|mails?|messages?|inbox|calendar|meetings?|battery|disk|tabs?|мо[йяеи]|у меня|загрузк\w*|рабоч\w* стол\w*|папк\w*|файл\w*|фото\w*|картин\w*|видео|пис[ьe]м\w*|сообщени\w*|календар\w*|встреч\w*|батаре\w*|вкладк\w*)\b"#,
        options: [.caseInsensitive])

    /// About the user's own things — files, mail, calendar, this Mac — which the model cannot know without a tool.
    static func isAboutOwnStuff(_ text: String) -> Bool { matches(ownStuffRE, text) }

    /// A number in the reply that appears nowhere in what it was given: about the user's own things that is invented
    /// ("You have 32 images" after a count of 115 items — owner 2026-11-13 09:17).
    static func hasUnsupportedNumber(_ reply: String, evidence: String) -> Bool {
        func numbers(_ s: String) -> Set<String> {
            Set(s.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty })
        }
        return !numbers(reply).subtracting(numbers(evidence)).isEmpty
    }

    private static let followUpRE = try! NSRegularExpression(
        pattern: #"\b(again|same|it|that|this|them|too|also|another|one more|more|instead|the other|ещ[её]|снова|опять|то же|так же|это|этого|его|её|их|тоже|также|другой|вместо)\b"#,
        options: [.caseInsensitive])

    /// Words that lean on the previous command ("do it again", "same for tomorrow", "ещё раз").
    static func isFollowUp(_ text: String) -> Bool {
        text.split(separator: " ").count <= 10 && matches(followUpRE, text)
    }

    private static let speakRussianRE = try! NSRegularExpression(
        pattern: #"^(please )?((говори|отвечай|разговаривай|давай)( со мной)? (на русском|по-русски|на русский)|speak russian|(speak|talk|answer) (to me )?in russian)[.!]*$"#,
        options: [.caseInsensitive])
    private static let speakEnglishRE = try! NSRegularExpression(
        pattern: #"^(please )?((говори|отвечай|разговаривай|давай)( со мной)? (на английском|по-английски)|speak english|(speak|talk|answer) (to me )?in english)[.!]*$"#,
        options: [.caseInsensitive])

    /// "Говори на русском" / "speak English": a language switch, decided in code — the model once answered it with
    /// an invented "you wrote a complaint about one star?" (owner 2026-11-13 11:06).
    static func languageSwitch(_ text: String) -> SpokenLanguage? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if matches(speakRussianRE, t) { return .russian }
        if matches(speakEnglishRE, t) { return .english }
        return nil
    }

    private static let aboutAetheraRE = try! NSRegularExpression(
        pattern: #"(about (you|yourself)|yourself|who are you|what are you|what can you( do)?|your (new )?(features?|styles?|system|abilities|skills|version|updates?|design|commands)|(which|what) commands|commands (can i|i can)|какие команды|what'?s new (with|in) you|о себе|про себя|о тебе|про тебя|кто ты|что ты (умеешь|можешь)|что (у тебя )?нового|твои (новые )?(функции|стили|возможности|умения))"#,
        options: [.caseInsensitive])

    /// The user talks about Aethera itself — answered with its real capabilities, never routed to a computer command.
    static func isAboutAethera(_ text: String) -> Bool { matches(aboutAetheraRE, text) }

    private static let abilityRE = try! NSRegularExpression(
        pattern: #"^(so |and |but )?((can|could|are|do) you (able to |know how to )?|is it possible|ты (умеешь|можешь)|умеешь ли|можешь ли|а ты)"#,
        options: [.caseInsensitive])

    /// "Can you send Telegram messages?" — when it was routed to an answer (not done as a command), the answer gets
    /// the full list of what Aethera can and can't do.
    static func isAbilityQuestion(_ text: String) -> Bool { matches(abilityRE, text) }

    private static let skillListRE = try! NSRegularExpression(
        pattern: #"(what (else )?can you do|what are your (skills|abilities|features|commands)|(know|tell me|talk) about your (skills|abilities|features|commands)|(list|show|name) (me )?(all )?your (skills|abilities|features|commands)|(which|what) commands (can i|i can|do you|are there)|what can i (ask|say to|tell) you|что ты (умеешь|можешь)( делать)?|какие (у тебя )?(команды|функции|возможности|умения)|какие команды (я могу|можно|есть)|что (я )?могу (тебе )?(сказать|попросить))"#,
        options: [.caseInsensitive])

    /// "Which commands can I use?", "do you know about your skills?" — answered from the tool list in code; the
    /// model, handed the whole list, cut it and said "I know my limits…" (owner 2026-11-13 14:56).
    static func asksForSkillList(_ text: String) -> Bool { matches(skillListRE, text) && text.count < 90 }

    private static let liveRE = try! NSRegularExpression(
        pattern: #"(\bnews\b|latest|current(ly)?|right now|today'?s|\bprice|cost|how much (is|does|are|do)|exchange rate|stock|score|who won|results? of|release date|when (is|does|will) .{0,30}(release|come out|open|start)|новост|последн|сейчас|сегодняшн|курс|цен[аыу]|сколько стоит|кто выиграл|сч[её]т матча|когда выйдет|когда начн)"#,
        options: [.caseInsensitive])
    private static let questionRE = try! NSRegularExpression(
        pattern: #"(\?|^(what|who|when|where|which|how|is|are|does|do|tell me|find out|что|кто|когда|где|какой|какая|какие|сколько|как|скажи|узнай)\b)"#,
        options: [.caseInsensitive])
    private static let unknownRE = try! NSRegularExpression(
        pattern: #"(don'?t know|do not know|not sure|no (internet|access|way to know|live data)|can'?t (access|check|browse|look up|know)|cannot (access|check|browse|know)|unable to (check|access|browse)|не знаю|не уверен|нет доступа|не могу (узнать|проверить|посмотреть))"#,
        options: [.caseInsensitive])

    /// A question about something that changes (prices, news, results, "latest") — the model can't know it; Aethera
    /// looks it up in its browser and answers from the page (owner 2026-11-13: "if needed, search, then answer").
    static func needsLiveFacts(_ text: String) -> Bool { matches(questionRE, text) && matches(liveRE, text) }

    /// The model's answer admits it doesn't know — the cue to look it up instead of stopping there.
    static func saysUnknown(_ answer: String) -> Bool { matches(unknownRE, answer) }

    static func isQuestion(_ text: String) -> Bool { matches(questionRE, text) }

    static func isStray(_ text: String) -> Bool {
        text.split(whereSeparator: { $0 == " " }).count <= 1
    }

    // Two kinds of "stop" (sosoj92/jarvis-assistant-vocal, MIT): pause = be quiet and keep listening, the user is about
    // to say something else; dismiss = be quiet and end the conversation, no reply.
    private static let stopRE = wholeUtterance(
        of: #"stop|stop it|wait|hold on|one sec(ond)?|hang on|стоп|подожди|погоди|секунду|секундочку|тсс"#)
    private static let dismissRE = wholeUtterance(
        of: #"shut up|be quiet|quiet|silence|enough|that'?s enough|замолчи|молчи|тихо|хватит|достаточно"#)

    /// "Stop", "wait", "подожди" — silence Aethera now, drop pending answers, keep listening (actions already done stay done).
    static func isStop(_ text: String) -> Bool { matches(stopRE, text) }

    /// "Shut up", "enough", "хватит", "замолчи" — silence Aethera and end the conversation without a reply.
    static func isDismiss(_ text: String) -> Bool { matches(dismissRE, text) }

    private static func matches(_ re: NSRegularExpression, _ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
    }

    /// Barge-in test on a partial transcript while Aethera talks: true when the user said something Aethera isn't
    /// saying. A single word that Aethera is saying could be echo — wait for more words before deciding.
    static func isInterruption(heard: String, spoken: String) -> Bool {
        let h = Speculator.key(heard).split(separator: " ")
        guard !h.isEmpty else { return false }
        if isStop(heard) || isDismiss(heard) { return true }
        let sp = Set(Speculator.key(spoken).split(separator: " "))
        if h.count <= 2 { return !h.allSatisfy(sp.contains) }  // too short to judge order: any foreign word = user
        return !isEcho(heard: heard, spoken: spoken)
    }

    private static let repeatRE = try! NSRegularExpression(
        pattern: #"(what did you (just )?say|say (that|it) again|repeat (that|it|please)|^repeat\b|come again|what was that|previous sentence|повтори|что ты сказал|ещё раз скажи|что-что)"#,
        options: [.caseInsensitive])

    /// "What did you say?", "повтори" — say the last reply again (it answered "I don't know what you meant").
    /// Not when more follows: "What did you say? I asked about time, like what is our…" is a correction — repeating
    /// the wrong answer again was worse (owner 2026-11-13 16:04).
    static func isRepeatRequest(_ text: String) -> Bool {
        guard matches(repeatRE, text), text.count < 80 else { return false }
        let rest = repeatRE.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        let filler: Set = ["sir", "aethera", "ethera", "jarvis", "please", "again", "sorry", "pardon", "what", "so", "the", "last", "your",
                           "you", "just", "it", "that", "one", "more", "time", "сэр", "этера", "айсера", "джарвис", "пожалуйста", "ещё",
                           "еще", "раз", "что", "прости", "извини", "ты"]
        let words = rest.lowercased().split { !$0.isLetter && $0 != "'" }.filter { !filler.contains(String($0)) }
        return words.count <= 2
    }

    private static let yesRE = wholeUtterance(
        of: #"yes|yeah|yep|sure|do it|go ahead|confirm|correct|right|да|ага|давай|конечно|подтверждаю|делай|верно|ha|xa|ha ha|xo'p|xop|mayli|albatta|ха|хоп|майли"#)
    private static let noRE = wholeUtterance(
        of: #"no|nope|don'?t|do not|cancel|stop|never ?mind|нет|не надо|не нужно|отмена|отмени|стоп|yo'?q|yoq|kerak emas|kerakmas|bekor qil|йўқ|йук|ёк"#)

    /// Answers to "Shall I?" — the confirmation for destructive actions is decided by these, in code.
    static func isYes(_ text: String) -> Bool { matches(yesRE, text) }
    static func isNo(_ text: String) -> Bool { matches(noRE, text) }

    /// True when what the mic heard is mostly Aethera's own words (residual echo), not the user.
    /// Echo repeats a stretch of what Aethera said, in order. Shared words are not enough: "Why you don't know?" after
    /// "I don't know why I couldn't find…" was dropped as echo (owner, 2026-11-13).
    static func isEcho(heard: String, spoken: String) -> Bool {
        let h = Speculator.key(heard).split(separator: " ")
        let s = Speculator.key(spoken).split(separator: " ")
        guard h.count >= 3, !s.isEmpty else { return false }
        var best = 0
        var prev = [Int](repeating: 0, count: s.count + 1)
        for i in 1...h.count {
            var cur = [Int](repeating: 0, count: s.count + 1)
            for j in 1...s.count where h[i - 1] == s[j - 1] {
                cur[j] = prev[j - 1] + 1
                best = max(best, cur[j])
            }
            prev = cur
        }
        return best >= 3 && Double(best) >= 0.7 * Double(h.count)
    }
}
