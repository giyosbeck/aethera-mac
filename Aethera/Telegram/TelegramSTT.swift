import Foundation
import Observation

/// Voice to text on the Telegram page, like Telegram Premium's button (owner 2026-11-26): one click under a voice,
/// round video or audio, in Uzbek, Russian or English, all on this Mac (nothing leaves it). Uzbek is tinyasr's uz
/// model, Russian and English its en-ru-uk model; Auto follows the dictation rule (tinylid first).
/// Texts are kept while the app runs; they are not written to disk (the messages themselves live in TDLib's
/// encrypted database).
@MainActor
@Observable
final class TelegramSTT {
    static let shared = TelegramSTT()

    enum Language: String, CaseIterable, Identifiable, Sendable {
        case auto, uz, ru, en
        var id: String { rawValue }
        var label: String {
            switch self {
            case .auto: String(localized: "Auto")
            case .uz: "UZ"
            case .ru: "RU"
            case .en: "EN"
            }
        }
    }

    enum State: Equatable {
        case working
        case done(String, uzbek: Bool)
        case failed
    }

    private(set) var states: [String: State] = [:]
    /// The app's own model copies (AetheraApp sets them): one of each for everything.
    @ObservationIgnored var uzbek: UzbekTranscriber?
    @ObservationIgnored var russianEnglish: Transcriber?
    @ObservationIgnored var auto: AutoDictationEngine?

    nonisolated static func key(chat: Int64, message: Int64) -> String { "\(chat):\(message)" }

    func state(chat: Int64, message: Int64) -> State? { states[Self.key(chat: chat, message: message)] }

    /// Starts once per message and language; a second click while it works does nothing.
    func transcribe(chat: Int64, message: Int64, file: TelegramService.FileRef, language: Language) {
        let key = Self.key(chat: chat, message: message)
        guard states[key] != .working else { return }
        states[key] = .working
        Task {
            let heard = await hear(file, language: language)
            let text = heard?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            states[key] = text.isEmpty ? .failed : .done(text, uzbek: heard?.uzbek ?? false)
        }
    }

    /// Downloads the file if needed, decodes it and hears it; nil when Telegram, the audio or the model failed.
    /// The page's button and the Claude bridge (TelegramBridge) both come here.
    func hear(_ file: TelegramService.FileRef, language: Language) async -> Transcriber.Output? {
        guard let path = await TelegramService.shared.localPath(file, priority: 32),
              let audio = try? await CRMVoice.samples(URL(fileURLWithPath: path)), !audio.isEmpty else { return nil }
        return await run(audio, language)
    }

    private func run(_ samples: [Float], _ language: Language) async -> Transcriber.Output? {
        switch Self.engine(for: language) {
        case .uzbek: try? await uzbek?.transcribe(samples)
        case .russianEnglish: try? await russianEnglish?.transcribe(samples)
        case .auto: try? await auto?.transcribe(samples)
        }
    }

    enum Engine: Equatable { case uzbek, russianEnglish, auto }

    /// Uzbek has its own model; the Russian/English one hears both (and tells them apart itself).
    nonisolated static func engine(for language: Language) -> Engine {
        switch language {
        case .uz: .uzbek
        case .ru, .en: .russianEnglish
        case .auto: .auto
        }
    }
}
