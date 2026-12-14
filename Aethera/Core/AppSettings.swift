import Foundation
import Observation

@MainActor
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    /// Auto memory (owner 2026-11-14): after a conversation Aethera keeps what matters — facts about him, how he wants
    /// it to behave, what's going on. Off: it learns nothing new.
    var autoMemory: Bool {
        didSet { defaults.set(autoMemory, forKey: "memory.auto") }
    }

    var onboardingCompleted: Bool {
        didSet { defaults.set(onboardingCompleted, forKey: "onboarding.completed") }
    }

    /// After Aethera answers, keep listening for a follow-up until the user goes quiet.
    var followUp: Bool {
        didSet { defaults.set(followUp, forKey: "jarvis.followUp") }
    }

    /// Voice processing on the mic (macOS echo cancellation): lets the user talk over Aethera. Off only for mics
    /// where it misbehaves — then Aethera may hear itself (the echo guard drops its own words).
    var echoCancellation: Bool {
        didSet { defaults.set(echoCancellation, forKey: "jarvis.echoCancellation") }
    }

    /// How much dictated text is cleaned up before it is typed (VoiceOS has Raw / Light / Polished).
    enum DictationPolish: String, CaseIterable, Identifiable {
        case raw, light, polished
        var id: String { rawValue }
        var title: String {
            switch self {
            case .raw: String(localized: "Raw — exactly what was heard, nothing leaves this Mac")
            case .light: String(localized: "Light — your AI adds punctuation and drops fillers (≈1–2 s)")
            case .polished: String(localized: "Polished — your AI also fixes grammar and wording")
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

    /// The dictation key (owner 2026-12-14): hold fn (default), fn with a double tap for hands-free, or the user's
    /// own key. Replaces the 2026-11-16 hands-free switch ("dictation.handsFree": on → fnDoubleTap).
    var dictationKey: DictationKeyMode {
        didSet {
            defaults.set(dictationKey.rawValue, forKey: "dictation.key")
            onDictationKey?()
        }
    }

    /// The user's own key for `DictationKeyMode.custom` (nil until one is recorded: fn stays in charge).
    var dictationShortcut: DictationShortcut? {
        didSet {
            defaults.set(dictationShortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: "dictation.shortcut")
            onDictationKey?()
        }
    }

    @ObservationIgnored var onDictationKey: (() -> Void)?

    /// Before the choice existed (2026-12-14): the hands-free switch as stored, and unset it was on — so a Mac that
    /// already finished the tour keeps its double tap; a new install starts with hold fn.
    nonisolated static func earlierDictationKey(handsFree: Bool?, installed: Bool) -> DictationKeyMode {
        (handsFree ?? installed) ? .fnDoubleTap : .fnHold
    }

    /// The key that dictates, as shown: "fn", "Right ⌥", "⌃⌥D".
    var dictationKeyLabel: String {
        dictationKey == .custom ? dictationShortcut?.label ?? "fn" : "fn"
    }

    /// Everything the Mac plays is silenced while dictating, so the microphone hears only the voice (Coucou idea,
    /// SystemMute). The key is read by SystemMute itself.
    var dictationMutesMac: Bool {
        didSet { defaults.set(dictationMutesMac, forKey: SystemMute.enabledKey) }
    }

    /// The dictation level per app (bundle id → level): mail polished, code and terminals exactly as said.
    /// Apps not listed use `dictationPolish`. Edited on the Dictations page.
    var dictationAppStyles: [String: DictationPolish] {
        didSet { defaults.set(dictationAppStyles.mapValues(\.rawValue), forKey: "dictation.appStyles") }
    }

    /// Nothing here sends text to the AI (owner 2026-12-14: Mail's Polished preset went).
    static let defaultAppStyles: [String: DictationPolish] = [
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
    /// The reply language when the owner speaks Uzbek. Uzbek, in the Uzbek voice, since 2026-12-15 (owner: "in UZ
    /// mode the reply is Uzbek text in the Gapiring voice"); Russian or English stay a choice (owner 2026-11-14: "I
    /// talk Uzbek; answer in Russian or English, whichever is chosen" — when Uzbek had no voice).
    enum UzbekReply: String, CaseIterable, Identifiable {
        case uzbek, russian, english
        var id: String { rawValue }
        var title: String {
            switch self {
            case .uzbek: String(localized: "Uzbek")
            case .russian: String(localized: "Russian")
            case .english: String(localized: "English")
            }
        }
        var language: SpokenLanguage {
            switch self {
            case .uzbek: .uzbek
            case .russian: .russian
            case .english: .english
            }
        }
    }

    var uzbekReply: UzbekReply {
        didSet { defaults.set(uzbekReply.rawValue, forKey: "uzbek.reply") }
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

    /// Lets the app load the Uzbek model as soon as it is picked: Kotib's first load on a Mac took minutes (Core ML
    /// compiled it once; Kotib was removed 2026-12-04), which must not land on the first press.
    @ObservationIgnored var onLanguage: ((AssistantLanguage) -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        autoMemory = defaults.object(forKey: "memory.auto") as? Bool ?? true
        onboardingCompleted = defaults.bool(forKey: "onboarding.completed")
        followUp = defaults.object(forKey: "jarvis.followUp") as? Bool ?? true
        echoCancellation = defaults.object(forKey: "jarvis.echoCancellation") as? Bool ?? true
        // Raw by default since 2026-12-14: the words stay on this Mac unless the user picks a level that uses the AI.
        dictationPolish = DictationPolish(rawValue: defaults.string(forKey: "dictation.polish") ?? "") ?? .raw
        dictationKey = DictationKeyMode(rawValue: defaults.string(forKey: "dictation.key") ?? "")
            ?? Self.earlierDictationKey(handsFree: defaults.object(forKey: "dictation.handsFree") as? Bool,
                                        installed: defaults.bool(forKey: "onboarding.completed"))
        dictationShortcut = defaults.data(forKey: "dictation.shortcut")
            .flatMap { try? JSONDecoder().decode(DictationShortcut.self, from: $0) }
        dictationMutesMac = defaults.object(forKey: SystemMute.enabledKey) as? Bool ?? true
        dictationAppStyles = (defaults.dictionary(forKey: "dictation.appStyles") as? [String: String])
            .map { $0.compactMapValues(DictationPolish.init(rawValue:)) } ?? Self.defaultAppStyles
        // The old dictation-only choice carries over: Uzbek stays Uzbek; anything else starts Mixed (as it was).
        language = AssistantLanguage(rawValue: defaults.string(forKey: "assistant.language") ?? "")
            ?? (defaults.string(forKey: "dictation.language") == "uzbek" ? .uzbek : .automatic)
        uzbekReply = UzbekReply(rawValue: defaults.string(forKey: "uzbek.reply") ?? "") ?? .uzbek
        powerMode = PowerMode(rawValue: defaults.string(forKey: "power.mode") ?? "") ?? .auto
    }
}
