import AppKit

/// The phrases read aloud in "Teach Aethera my voice" (owner 2026-11-14: "6 English, 6 Russian, 6 Uzbek — calling it
/// different ways, with a command or plain speech — so it adapts to the user"). The name sits where it will in real
/// use: alone, after a greeting, and in front of a command.
enum WakeCalibrationScript {
    struct Take: Equatable, Sendable {
        let language: String
        let phrase: String
        /// Long enough for the whole phrase at an easy pace; the name alone needs less.
        var seconds: Double { phrase.count <= 8 ? 2.4 : phrase.count <= 16 ? 3.0 : 4.2 }
    }

    static let takes: [Take] = [
        ("English", ["Aethera", "Hey Aethera", "Aethera, open Safari", "Aethera, what time is it?",
                     "Aethera, set a timer for five minutes", "Aethera, read my last message"]),
        ("Russian", ["Aethera", "Привет, Aethera", "Aethera, открой Телеграм", "Aethera, который час?",
                     "Aethera, поставь таймер на пять минут", "Aethera, что нового в почте?"]),
        ("Uzbek", ["Aethera", "Salom, Aethera", "Aethera, Telegramni och", "Aethera, soat necha boʻldi?",
                   "Aethera, besh daqiqaga taymer qoʻy", "Aethera, bugun qanday rejalarim bor?"]),
    ].flatMap { language, phrases in phrases.map { Take(language: language, phrase: $0) } }

    /// "English 5 of 6, Russian 6 of 6, Uzbek 4 of 6" — how often the transcript wake knew the name, per language.
    static func perLanguage(_ understood: [Bool]) -> String {
        var order: [String] = []
        var counts: [String: (hit: Int, all: Int)] = [:]
        for (take, ok) in zip(takes, understood) {
            if counts[take.language] == nil { order.append(take.language) }
            let c = counts[take.language] ?? (0, 0)
            counts[take.language] = (c.hit + (ok ? 1 : 0), c.all + 1)
        }
        return order.compactMap { l in counts[l].map { String(localized: "\(shown(l)) \($0.hit) of \($0.all)") } }
            .joined(separator: ", ")
    }

    /// A take's language as shown on screen (the takes keep the English name).
    static func shown(_ language: String) -> String {
        switch language {
        case "English": String(localized: "English")
        case "Russian": String(localized: "Russian")
        case "Uzbek": String(localized: "Uzbek")
        default: language
        }
    }

    /// The keyword model's strictest sensitivity that still catches at least 90% of the takes (fewer false wakes from
    /// videos); nil when none does.
    static func strictest(_ results: [(threshold: Float, caught: Int)], of all: Int) -> (threshold: Float, caught: Int)? {
        let need = Int((Double(all) * 0.9).rounded(.up))
        return results.first { $0.caught >= need }
    }
}

/// Settings → Aethera → "Teach Aethera my voice": the owner reads 18 short phrases (6 English, 6 Russian, 6 Uzbek).
/// Each recording teaches (1) how the speech model spells his "Aethera" — new spellings wake the transcript path from now on —
/// and (2) which keyword-model sensitivity still catches him with the fewest false wakes. Recordings stay in memory.
extension AssistantController {
    /// Strictest first.
    static let calibrationThresholds: [Float] = [0.20, 0.15, 0.10, 0.05]

    /// Runs the takes; `progress` gets a line to show for each step. Returns the result as one line.
    func calibrateWake(progress: @escaping @MainActor (String) -> Void) async -> String {
        guard phase != .off else { return String(localized: "Turn on “Listen for Aethera” first.") }
        if phase == .session { endSession() }
        let wasSuspended = suspended
        suspended = true  // no wakes while the owner says the name on purpose
        defer { suspended = wasSuspended }
        if recorder.isCapturing { _ = recorder.endCapture() }

        let takes = WakeCalibrationScript.takes
        var clips: [[Float]] = []
        var heard: [String] = []
        for (i, take) in takes.enumerated() {
            progress(String(localized: """
                \(WakeCalibrationScript.shown(take.language)), \(i + 1) of \(takes.count) — after the click, say: “\(take.phrase)”
                """))
            NSSound(named: "Tink")?.play()
            try? await Task.sleep(for: .milliseconds(250))  // the click is over before recording starts
            recorder.beginCapture(preRoll: 0)
            try? await Task.sleep(for: .seconds(take.seconds))
            let clip = recorder.endCapture()
            clips.append(clip)
            heard.append((try? await transcriber.transcribe(clip).text) ?? "")
            try? await Task.sleep(for: .milliseconds(400))
        }
        progress(String(localized: "Checking…"))

        let boosted = clips.map { InputGain().process($0) }  // the live keyword model hears the gain-boosted mic
        let dir = ModelPaths.kws
        let thresholds = Self.calibrationThresholds
        let results = await Task.detached(priority: .userInitiated) {
            thresholds.map { t in (threshold: t, caught: WakeWordDetector.caught(boosted, modelDir: dir, threshold: t)) }
        }.value
        let all = takes.count
        let chosen = WakeCalibrationScript.strictest(results, of: all)

        // His voice: takes kept on this Mac, matched against his other speech for a threshold (NameMatcher).
        progress(String(localized: "Learning your voice…"))
        try? WakeSamples.save(zip(takes, clips).map { ($0, $1) })
        let negatives = await WakeSamples.ownSpeech()
        let saved = WakeSamples.load()
        let (matcher, voiceFit) = await Task.detached(priority: .userInitiated) {
            WakeSamples.fit(saved, negatives: negatives)
        }.value
        settings.wakeVoiceThreshold = Double(voiceFit.threshold ?? 0)
        nameMatcher = matcher

        let learned = heard.compactMap(WakePhrase.spellingToLearn(from:))
        let newWords = Array(Set(learned.filter { !settings.wakeLearned.contains($0) })).sorted()
        if !newWords.isEmpty { settings.wakeLearned = Array(Set(settings.wakeLearned + newWords)).sorted() }
        let understood = heard.map(WakePhrase.startsWithWake)

        var parts = [String(localized: "Recognised “Aethera”: \(WakeCalibrationScript.perLanguage(understood)).")]
        if voiceFit.threshold != nil {
            parts.append(String(localized: """
                Voice match on: it knows your “Aethera” in \(voiceFit.caught) of \(voiceFit.takes) takes and woke on \
                \(voiceFit.falseMatches) of \(voiceFit.others) things you said that weren't the name.
                """))
        } else {
            parts.append(String(localized: """
                Voice match off: your takes and your other speech were too alike to tell apart — try the lesson \
                again in a quieter place.
                """))
        }
        if !newWords.isEmpty {
            parts.append(String(localized: "Learned your way of saying it: \(newWords.joined(separator: ", "))."))
        }
        let restart: Bool
        if let (t, n) = chosen {
            parts.append(String(localized: "Keyword model catches you \(n) of \(all) at sensitivity \(String(format: "%.2f", t))."))
            restart = abs(settings.wakeThreshold - Double(t)) > 0.001
            settings.wakeThreshold = Double(t)
        } else {
            parts.append(String(localized: "Keyword model missed too many takes — the transcript wake still listens for your spelling."))
            restart = false
        }
        Log.assistant.notice("voice match: \(voiceFit.caught)/\(voiceFit.takes) takes, \(voiceFit.falseMatches)/\(voiceFit.others) others, threshold \(voiceFit.threshold ?? 0)")
        Log.assistant.notice("wake calibration: understood \(understood.filter { $0 }.count)/\(all), learned \(newWords.count), keyword \(results.map { "\($0.threshold):\($0.caught)" }.joined(separator: " "), privacy: .public)")
        if restart {
            suspended = wasSuspended
            disable()
            await enable()
        }
        return parts.joined(separator: " ")
    }
}
