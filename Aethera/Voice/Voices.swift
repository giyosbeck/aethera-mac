import Foundation

/// The voices Aethera speaks with — one per language, all in this one list (owner 2026-12-14: the picker went). To
/// change a voice (a new Russian or Uzbek model once the owner picks one), change its language's line here; a new
/// kind of engine is one more case and one more branch in `Speaker.renderUncached`. A voice that isn't on this Mac
/// or fails to load gives way to the next one, and every list ends with Apple's, so no language is ever silent.
enum Voices {
    enum Voice: Hashable, Sendable {
        /// tiny-voca (Apache-2.0), bundled with every build — English only.
        case tinyVoca(TinyVocaSynth.Voice)
        /// A Piper voice folder in Application Support/Aethera/Voices (scripts/install-voices.sh) — personal builds
        /// only: sherpa-onnx's text-to-speech carries espeak-ng (GPL-3.0), and release builds leave it out.
        case piper(String)
        /// A system voice by name; any voice of the language when that one isn't installed.
        case apple(String)
    }

    static func chain(for language: SpokenLanguage) -> [Voice] {
        switch language {
        case .english: [.tinyVoca(.m2), .apple("Daniel")]
        case .russian: [.piper("dmitri-ru"), .apple("Milena")]
        }
    }

    /// On this Mac and allowed in this build. sherpa-onnx exits the process on a bad Piper model, so only voices
    /// that scripts/install-voices.sh verified (`metadata.ok`) count.
    static func installed(_ voice: Voice) -> Bool {
        switch voice {
        case .tinyVoca: TinyVocaSynth.bundledDirectory != nil
        case .piper(let folder):
            PiperSynth.isAvailable && FileManager.default.fileExists(
                atPath: PiperSynth.voicesRoot.appendingPathComponent(folder).appendingPathComponent("metadata.ok").path)
        case .apple: true
        }
    }

    /// The voices that can speak `language` here, best first.
    static func usable(for language: SpokenLanguage, installed: (Voice) -> Bool = Voices.installed) -> [Voice] {
        chain(for: language).filter(installed)
    }
}
