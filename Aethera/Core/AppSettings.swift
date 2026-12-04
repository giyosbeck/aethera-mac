import Foundation
import Observation

/// How much the app records. Personal phase = everything useful for analysis/training (owner decision 2026-11-12);
/// the commercial version will default to minimal — the switch exists from day one.
enum DataCollectionLevel: String, CaseIterable, Identifiable, Sendable {
    case full, minimal
    var id: String { rawValue }

    var title: String {
        switch self {
        case .full: String(localized: "Everything (personal)")
        case .minimal: String(localized: "Minimal")
        }
    }

    var detail: String {
        switch self {
        case .full: String(localized: "Audio, transcripts, timings and outcomes — used to analyse usage and train Aethera on your voice.")
        case .minimal: String(localized: "Only timings and errors. No audio, no text.")
        }
    }

    var keepsAudio: Bool { self == .full }
    var keepsText: Bool { self == .full }
}

@MainActor
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    var dataLevel: DataCollectionLevel {
        didSet { defaults.set(dataLevel.rawValue, forKey: "data.level") }
    }

    /// Auto memory (owner 2026-11-14): after a conversation Aethera keeps what matters — facts about him, how he wants
    /// it to behave, what's going on. Off: only what he asks it to remember.
    var autoMemory: Bool {
        didSet { defaults.set(autoMemory, forKey: "memory.auto") }
    }

    /// Notes (calls and meetings): keep each recording's audio next to its note. Off by default — the audio is deleted
    /// once the note is written; never kept while Data is Minimal (NotesController.keepsAudio).
    var notesKeepAudio: Bool {
        didSet { defaults.set(notesKeepAudio, forKey: "notes.keepAudio") }
    }

    var onboardingCompleted: Bool {
        didSet { defaults.set(onboardingCompleted, forKey: "onboarding.completed") }
    }

    /// Always-on "Aethera" wake word (owner choice). Off = fn dictation only, mic closed at idle.
    var listeningEnabled: Bool {
        didSet { defaults.set(listeningEnabled, forKey: "jarvis.enabled") }
    }

    /// After Aethera answers, keep listening a few seconds for a follow-up without repeating "Aethera".
    var followUp: Bool {
        didSet { defaults.set(followUp, forKey: "jarvis.followUp") }
    }

    /// Voice processing on the mic (macOS echo cancellation): lets the user talk over Aethera. Off only for mics
    /// where it misbehaves — then Aethera may hear itself (the echo guard drops its own words).
    var echoCancellation: Bool {
        didSet { defaults.set(echoCancellation, forKey: "jarvis.echoCancellation") }
    }

    /// Listen to what the Mac itself plays (system audio tap), so a video saying "Aethera" doesn't wake it and a
    /// call or video on the speakers isn't taken for commands. Asks macOS for system-audio permission once.
    var ignoreComputerAudio: Bool {
        didSet { defaults.set(ignoreComputerAudio, forKey: "jarvis.ignoreComputerAudio") }
    }

    /// Voice match for the name (NameMatcher): the distance threshold set by the voice lesson; 0 = off (no lesson yet,
    /// or his takes and his other speech couldn't be told apart).
    var wakeVoiceThreshold: Double {
        didSet { defaults.set(wakeVoiceThreshold, forKey: "wake.voice.threshold") }
    }

    /// Wake-word spellings learned from the owner's own recordings (Settings → Aethera → Teach Aethera my voice).
    /// Own key since the name became "Aethera" (2026-11-14): the old list held "Jarvis" spellings.
    var wakeLearned: [String] {
        didSet {
            defaults.set(wakeLearned, forKey: "wake.aethera.learned")
            WakePhrase.setLearned(wakeLearned)
        }
    }

    /// How much dictated text is cleaned up before it is typed (VoiceOS has Raw / Light / Polished).
    enum DictationPolish: String, CaseIterable, Identifiable {
        case raw, light, polished
        var id: String { rawValue }
        var title: String {
            switch self {
            case .raw: String(localized: "Raw — exactly what was heard")
            case .light: String(localized: "Light — fillers removed, punctuation added (≈1–2 s)")
            case .polished: String(localized: "Polished — also grammar and wording fixed")
            }
        }
        /// The level's name alone (per-app pickers).
        var short: String {
            switch self {
            case .raw: String(localized: "Raw")
            case .light: String(localized: "Light")
            case .polished: String(localized: "Polished")
            }
        }
    }

    var dictationPolish: DictationPolish {
        didSet { defaults.set(dictationPolish.rawValue, forKey: "dictation.polish") }
    }

    /// Two quick fn taps keep dictation listening until the next fn press (owner approved the Coucou-style
    /// dictation keys 2026-11-16). Off: a short fn tap is simply ignored, as before.
    var dictationHandsFree: Bool {
        didSet { defaults.set(dictationHandsFree, forKey: "dictation.handsFree") }
    }

    /// Everything the Mac plays is silenced while dictating, so the microphone hears only the voice (Coucou idea,
    /// SystemMute). The key is read by SystemMute itself.
    var dictationMutesMac: Bool {
        didSet { defaults.set(dictationMutesMac, forKey: SystemMute.enabledKey) }
    }

    /// Ask the update feed for a newer version at launch (off until the owner agrees; never on a timer).
    var checkForUpdates: Bool {
        didSet { defaults.set(checkForUpdates, forKey: "updates.check") }
    }

    /// The dictation level per app (bundle id → level): mail polished, code and terminals exactly as said.
    /// Apps not listed use `dictationPolish`. Edited on the Dictations page.
    var dictationAppStyles: [String: DictationPolish] {
        didSet { defaults.set(dictationAppStyles.mapValues(\.rawValue), forKey: "dictation.appStyles") }
    }

    static let defaultAppStyles: [String: DictationPolish] = [
        "com.apple.mail": .polished,
        "com.apple.Terminal": .raw, "com.googlecode.iterm2": .raw, "dev.warp.Warp-Stable": .raw,
        "com.microsoft.VSCode": .raw, "com.todesktop.230313mzl4w4u92": .raw, "com.apple.dt.Xcode": .raw,
        "com.anthropic.claudefordesktop": .raw,
    ]

    /// The level for the app in front (nil = the default level).
    func polish(for bundleID: String?) -> DictationPolish {
        bundleID.flatMap { dictationAppStyles[$0] } ?? dictationPolish
    }

    /// Aethera's language (owner 2026-11-14: "pick one language in Settings — everything works in it: talking,
    /// dictation, replies; it still understands content in other languages; switch by voice too"). Mixed is the
    /// earlier behaviour: each utterance is checked for Uzbek, which is slower and sometimes guesses wrong.
    enum AssistantLanguage: String, CaseIterable, Identifiable {
        case russian, english, uzbek, automatic
        var id: String { rawValue }
        /// Shown in Settings and onboarding: each language by its own name (never translated), Mixed translated.
        var title: String {
            switch self {
            case .russian: "Русский"
            case .english: "English"
            case .uzbek: "Oʻzbekcha"
            case .automatic: String(localized: "Mixed — detects each time (slower)")
            }
        }
        /// The notch's language button.
        var code: String {
            switch self {
            case .russian: "RU"
            case .english: "EN"
            case .uzbek: "UZ"
            case .automatic: "MIX"
            }
        }
        /// The Uzbek model may be needed: load it ahead, so no key press waits for the load.
        var usesUzbek: Bool { self == .uzbek || self == .automatic }
        /// The fixed reply language; nil = follow what was said (Mixed).
        func reply(_ uzbekReply: UzbekReply) -> SpokenLanguage? {
            switch self {
            case .russian: .russian
            case .english: .english
            case .uzbek: uzbekReply.language
            case .automatic: nil
            }
        }
        /// The notch button's next language.
        var next: AssistantLanguage {
            switch self {
            case .russian: .english
            case .english: .uzbek
            case .uzbek: .automatic
            case .automatic: .russian
            }
        }
    }

    var language: AssistantLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: "assistant.language")
            onLanguage?(language)
        }
    }
    /// The reply language when the owner speaks Uzbek (owner 2026-11-14: "I talk Uzbek; answer in Russian or English,
    /// whichever is chosen") — the voices and the reply models speak Russian and English only.
    /// F3 (owner-approved plan 2026-11-12): the day's line in the notch the first time the Mac is used in the morning.
    enum MorningBriefing: String, CaseIterable, Identifiable {
        case off, notch, spoken
        var id: Self { self }
        var title: String {
            switch self {
            case .off: String(localized: "Off")
            case .notch: String(localized: "In the notch")
            case .spoken: String(localized: "In the notch, and say it")
            }
        }
    }

    var morningBriefing: MorningBriefing {
        didSet { defaults.set(morningBriefing.rawValue, forKey: "briefing.morning") }
    }

    enum UzbekReply: String, CaseIterable, Identifiable {
        case russian, english
        var id: String { rawValue }
        var title: String { self == .russian ? String(localized: "Russian") : String(localized: "English") }
        var language: SpokenLanguage { self == .russian ? .russian : .english }
    }

    var uzbekReply: UzbekReply {
        didSet { defaults.set(uzbekReply.rawValue, forKey: "uzbek.reply") }
    }


    /// Where research mode searches the web (owner 2026-11-14: "Tavily and SearXNG — both — as options in Settings").
    /// Automatic = the first that can run: Tavily, Brave, SearXNG, DuckDuckGo.
    enum ResearchSearch: String, CaseIterable, Identifiable {
        case automatic, tavily, browser, searxng, brave, duckDuckGo
        var id: String { rawValue }
        var engine: WebSearch.Engine? {
            switch self {
            case .automatic: nil
            case .tavily: .tavily
            case .browser: .browser
            case .searxng: .searxng
            case .brave: .brave
            case .duckDuckGo: .duckDuckGo
            }
        }
        var title: String { engine?.displayTitle ?? String(localized: "Automatic — best available") }
    }

    var researchSearch: ResearchSearch {
        didSet { defaults.set(researchSearch.rawValue, forKey: "research.search") }
    }

    /// F5 (plan 2026-11-12): how long Aethera keeps its models in memory. Auto: Aethera on power, Battery on battery or
    /// in Low Power Mode.
    enum PowerMode: String, CaseIterable, Identifiable, Sendable {
        case auto, fast = "jarvis", economy, battery  // stored raw value kept
        var id: Self { self }
        var title: String {
            switch self {
            case .auto: String(localized: "Auto")
            case .fast: String(localized: "Fast — quickest replies")
            case .economy: String(localized: "Economy — frees memory soon")
            case .battery: String(localized: "Battery — least power")
            }
        }
    }

    var powerMode: PowerMode {
        didSet {
            defaults.set(powerMode.rawValue, forKey: "power.mode")
            onPowerMode?()
        }
    }

    @ObservationIgnored var onPowerMode: (() -> Void)?

    /// Lets the app load the Uzbek model as soon as it is picked: its first load on a Mac takes minutes (Core ML
    /// compiles it once), which must not land on the first press.
    @ObservationIgnored var onLanguage: ((AssistantLanguage) -> Void)?

    /// Sites the owner asks to OPEN go to Aethera's browser instead of his (off by default: "open YouTube" = his own
    /// browser). Lookups and the agent always use Aethera's browser.
    var ownBrowser: Bool {
        didSet {
            defaults.set(ownBrowser, forKey: "jarvis.openInOwnBrowser")
            BrowserOpener.useOwnBrowser = ownBrowser
        }
    }

    /// Cloud tier (owner 2026-11-15): general questions and simple action results go to Groq with the user's own free
    /// key — 3–6× faster than the local 4B. Off until the user turns it on (onboarding or Settings); never messages,
    /// mail, memory or screen text (CloudPolicy).
    var cloudEnabled: Bool {
        didSet { defaults.set(cloudEnabled, forKey: "cloud.enabled") }
    }

    /// Which model speaks (answers and the wording of every reply). Understanding commands always uses the 2B.
    enum TalkModel: String, CaseIterable, Identifiable {
        case fast2B, natural4B
        var id: String { rawValue }
        var path: URL { self == .natural4B ? ModelPaths.talkLLM4B : ModelPaths.routerLLM }
        var title: String {
            self == .natural4B ? String(localized: "Natural — Qwen 4B (~0.3–0.9 s, +2.7 GB RAM)")
                : String(localized: "Fast — Qwen 2B (~0.15–0.45 s)")
        }
        static let changed = Notification.Name("uz.aethera.talkModelChanged")
    }

    var talkModel: TalkModel {
        didSet {
            defaults.set(talkModel.rawValue, forKey: "brain.talkModel")
            NotificationCenter.default.post(name: TalkModel.changed, object: nil)
        }
    }

    /// Wake-word sensitivity (sherpa keywords_threshold): lower = catches more, more false wakes. F0 default 0.15.
    var wakeThreshold: Double {
        didSet { defaults.set(wakeThreshold, forKey: "jarvis.wakeThreshold") }
    }

    /// Speaking pace: 1.0 = the voice's natural speed. Default 0.88 — the owner found 1.0 "so fast, robotic".
    var speechRate: Double {
        didSet { defaults.set(speechRate, forKey: "voice.pace") }
    }

    /// AVSpeechSynthesisVoice identifiers; nil = default (Daniel en-GB / Milena ru-RU).
    var voiceEN: String? {
        didSet { defaults.set(voiceEN, forKey: "voice.en") }
    }

    var voiceRU: String? {
        didSet { defaults.set(voiceRU, forKey: "voice.ru") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        dataLevel = DataCollectionLevel(rawValue: defaults.string(forKey: "data.level") ?? "") ?? .full
        autoMemory = defaults.object(forKey: "memory.auto") as? Bool ?? true
        notesKeepAudio = defaults.bool(forKey: "notes.keepAudio")
        onboardingCompleted = defaults.bool(forKey: "onboarding.completed")
        // Off for a new Mac (owner 2026-11-14: not always listening — the notch Talk button and fn); onboarding offers it.
        listeningEnabled = defaults.object(forKey: "jarvis.enabled") as? Bool ?? false
        followUp = defaults.object(forKey: "jarvis.followUp") as? Bool ?? true
        wakeThreshold = defaults.object(forKey: "jarvis.wakeThreshold") as? Double ?? 0.15
        echoCancellation = defaults.object(forKey: "jarvis.echoCancellation") as? Bool ?? true
        ignoreComputerAudio = defaults.object(forKey: "jarvis.ignoreComputerAudio") as? Bool ?? true
        wakeLearned = defaults.stringArray(forKey: "wake.aethera.learned") ?? []
        wakeVoiceThreshold = defaults.object(forKey: "wake.voice.threshold") as? Double ?? 0
        dictationPolish = DictationPolish(rawValue: defaults.string(forKey: "dictation.polish") ?? "") ?? .light
        dictationHandsFree = defaults.object(forKey: "dictation.handsFree") as? Bool ?? true
        dictationMutesMac = defaults.object(forKey: SystemMute.enabledKey) as? Bool ?? true
        checkForUpdates = defaults.bool(forKey: "updates.check")
        dictationAppStyles = (defaults.dictionary(forKey: "dictation.appStyles") as? [String: String])
            .map { $0.compactMapValues(DictationPolish.init(rawValue:)) } ?? Self.defaultAppStyles
        // The old dictation-only choice carries over: Uzbek stays Uzbek; anything else starts Mixed (as it was).
        language = AssistantLanguage(rawValue: defaults.string(forKey: "assistant.language") ?? "")
            ?? (defaults.string(forKey: "dictation.language") == "uzbek" ? .uzbek : .automatic)
        researchSearch = ResearchSearch(rawValue: defaults.string(forKey: "research.search") ?? "") ?? .automatic
        uzbekReply = UzbekReply(rawValue: defaults.string(forKey: "uzbek.reply") ?? "") ?? .russian
        morningBriefing = MorningBriefing(rawValue: defaults.string(forKey: "briefing.morning") ?? "") ?? .notch
        powerMode = PowerMode(rawValue: defaults.string(forKey: "power.mode") ?? "") ?? .auto
        ownBrowser = defaults.object(forKey: "jarvis.openInOwnBrowser") as? Bool ?? false
        cloudEnabled = defaults.object(forKey: "cloud.enabled") as? Bool ?? false
        // 4B speaks by default (owner 2026-11-13: "4b model working good — do it default"); 2B if 4B isn't installed.
        talkModel = TalkModel(rawValue: defaults.string(forKey: "brain.talkModel") ?? "") ?? .natural4B
        // "voice.pace" (2026-11-13): 1.0 = the chosen voice's own pace. The old "voice.rate" (0.88) meant something
        // else — sherpa ignored the voice's pace whenever it wasn't 1.0 — so it is not carried over.
        speechRate = defaults.object(forKey: "voice.pace") as? Double ?? 1.0
        voiceEN = defaults.string(forKey: "voice.en")
        voiceRU = defaults.string(forKey: "voice.ru")
    }
}
