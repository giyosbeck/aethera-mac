import Foundation

/// Uzbek voice commands (owner 2026-11-14: "I speak Uzbek, Aethera understands; it answers in Russian or English as
/// set"). The local router knows English and Russian only — it routed 1 of 12 Uzbek commands — so the 4B reads the
/// Uzbek first: the request in the reply language for the router, and, separately, the words to send or write copied
/// from the original. Those stay Uzbek: a Telegram message dictated in Uzbek goes out in Uzbek. Code checks the copy
/// is really in what he said (Rule 5: the model words, code decides).
enum UzbekCommand {
    struct Reading: Equatable, Sendable {
        /// The request in the reply language, for the router.
        let command: String
        /// Words to send/write/save, exactly as said in Uzbek; nil when there are none (or the copy didn't check out).
        let payload: String?
    }

    /// The router reads English best: Uzbek read into English routed 32 of 40, into Russian 21 of 40 (the 4B copied
    /// the Russian example). So the reading is always English; the reply language is a separate setting.
    static let system = """
    A user talks to a voice assistant on his Mac in Uzbek. Rewrite his request in English for the assistant. \
    Output exactly two lines, nothing else:
    COMMAND: the whole request in plain English, as he would say it to the assistant. Keep names (without Uzbek \
    endings: Aliga → Ali, Akmalni → Akmal), numbers, times, app and site names.
    TEXT: only the words of the message, email, note, reminder or fact itself — copied exactly as he said them in \
    Uzbek, without the command words (yoz, yubor, eslat, yozib qo'y, esingda tut); otherwise NONE.

    Uzbek words on a computer: och = open; yop = close/quit; yoq = turn on/play; o'chir = turn off; to'xtat = pause; \
    keyingi = next; oldingi = previous; aylantir = scroll; pastga = down; tepaga = up; kichraytir = minimize; \
    kattalashtir = maximize; oyna = window; tab = browser tab; ekran = screen; bufer = clipboard; dastur = app; \
    qidir/top = search/find; fayl = file; eslat = remind; taymer = timer; ovoz = volume; balandroq = louder; \
    pasaytir = quieter; qaydnoma/eslatma = note; xat = email; SMS = text message; nima yozgan = what did … write; \
    batareya = battery; disk = disk; kalendar = calendar; uchrashuv = meeting; ertaga = tomorrow; bugun = today; \
    soat 6 da = at 6; daqiqa = minute; soatdan keyin = hours later.

    Uzbek: Akmalga telegramda yoz: soat 8 da qo'ng'iroq qilamiz
    COMMAND: Message Akmal on Telegram: we'll call at 8
    TEXT: soat 8 da qo'ng'iroq qilamiz
    Uzbek: Musiqani o'chir
    COMMAND: Turn the music off
    TEXT: NONE
    Uzbek: Ertaga soat 9 da non olishni eslat
    COMMAND: Remind me tomorrow at 9 to buy bread
    TEXT: non olish
    """

    /// The model's two lines → a reading. The payload is kept only if it is really in what the owner said.
    nonisolated static func parse(_ output: String, original: String) -> Reading? {
        var command: String?
        var payload: String?
        for raw in output.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let m = line.firstMatch(of: #/^(?i:command)\s*:\s*(.+)$/#) {
                command = String(m.output.1).trimmingCharacters(in: CharacterSet(charactersIn: " \"«»"))
            } else if let m = line.firstMatch(of: #/^(?i:text)\s*:\s*(.+)$/#) {
                let t = String(m.output.1).trimmingCharacters(in: CharacterSet(charactersIn: " \"«»."))
                payload = t.uppercased() == "NONE" || t.isEmpty ? nil : t
            }
        }
        guard let command, !command.isEmpty else { return nil }
        return Reading(command: command, payload: payload.flatMap { saidIn(original, $0) ? $0 : nil })
    }

    /// The copy appears in the original, ignoring case, punctuation and apostrophe spellings (o' oʻ o’).
    nonisolated static func saidIn(_ original: String, _ part: String) -> Bool {
        func norm(_ s: String) -> String {
            s.lowercased().replacingOccurrences(of: #"[ʻʼ’‘`´]"#, with: "'", options: .regularExpression)
                .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted)
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
        let p = norm(part)
        return p.count >= 2 && norm(original).contains(p)
    }

    /// The Uzbek words go where the action reads its text: what to send (send intents, 2nd), the reminder's title
    /// (2nd), the note and the fact to remember (1st). Other intents are unchanged.
    nonisolated static func withPayload(_ intent: Intent, _ payload: String?) -> Intent {
        guard let payload else { return intent }
        let slot: Int
        switch intent.tool {
        case .telegramSend, .messageSend, .mailSend, .reminderCreate: slot = 1
        case .notesCreate, .memorySave: slot = 0
        default: return intent
        }
        var args = intent.args
        while args.count <= slot { args.append("") }
        args[slot] = payload
        return Intent(tool: intent.tool, args: args)
    }
}

extension CommandBrain {
    /// The 4B's reading of an Uzbek request (see `UzbekCommand`); nil when the model isn't available or answered
    /// something unusable — the caller then says it didn't understand rather than guessing.
    func readUzbek(_ text: String) async -> UzbekCommand.Reading? {
        let digits = UzbekNumbers.digits(in: text)  // "soat oltida" → "soat 6da": code does numbers, not the model
        guard let out = await digest(system: UzbekCommand.system, key: "uzbek", text: "Uzbek: \(digits)",
                                     maxTokens: min(200, text.count + 80)) else { return nil }
        return UzbekCommand.parse(out, original: digits)
    }
}

/// Uzbek number words → digits, before the model reads the request ("soat oltida" was read as "at 11"). Handles
/// tens + ones ("o'n yetti" → 17, "yigirma uch" → 23) with the case ending kept on ("oltida" → "6da").
enum UzbekNumbers {
    private static let ones = ["bir": 1, "ikki": 2, "uch": 3, "to'rt": 4, "besh": 5, "olti": 6, "yetti": 7, "sakkiz": 8,
                               "to'qqiz": 9]
    private static let tens = ["o'n": 10, "yigirma": 20, "o'ttiz": 30, "qirq": 40, "ellik": 50, "oltmish": 60,
                               "yetmish": 70, "sakson": 80, "to'qson": 90]
    /// Endings a number word takes in speech: -da (at), -ga, -ni, -ta, -dan, -lik, -inchi, -chi.
    private static let endings = ["", "da", "ga", "ni", "ta", "dan", "lik", "inchi", "nchi", "chi", "ning"]

    nonisolated static func digits(in text: String) -> String {
        let norm = text.replacingOccurrences(of: #"[ʻʼ’‘`´]"#, with: "'", options: .regularExpression)
        var out: [String] = []
        var pendingTens: (value: Int, word: String)?
        for word in norm.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
            let lower = word.lowercased()
            let core = lower.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:"))
            let tail = String(lower.dropFirst(core.count))
            if let (n, ending) = parse(core, in: ones) {
                if let t = pendingTens { out.append("\(t.value + n)\(ending)\(tail)"); pendingTens = nil }
                else { out.append("\(n)\(ending)\(tail)") }
                continue
            }
            if let t = pendingTens { out.append("\(t.value)"); pendingTens = nil }
            if let (n, ending) = parse(core, in: tens) {
                if ending.isEmpty, tail.isEmpty { pendingTens = (n, word); continue }  // "o'n" may take "besh" next
                out.append("\(n)\(ending)\(tail)")
                continue
            }
            out.append(word)
        }
        if let t = pendingTens { out.append("\(t.value)") }
        return out.joined(separator: " ")
    }

    private static func parse(_ word: String, in table: [String: Int]) -> (Int, String)? {
        for (stem, n) in table where word.hasPrefix(stem) {
            let ending = String(word.dropFirst(stem.count))
            if endings.contains(ending) || (ending.hasPrefix("i") && endings.contains(String(ending.dropFirst()))) {
                return (n, ending)
            }
        }
        return nil
    }
}
