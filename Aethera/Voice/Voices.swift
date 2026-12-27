import Foundation

/// The voices Aethera speaks with — one per language, all in this one list (owner 2026-12-14: the picker went;
/// 2026-12-15: Gapiring for Uzbek, tiny-voca-ru's male voice for Russian). To change a voice, change its language's
/// line here; a new kind of engine is one more case and one more branch in `Speaker.renderUncached`. A voice that isn't on this Mac or fails to load gives
/// way to the next one. English and Russian end with Apple's; macOS has no Uzbek voice, so without Gapiring an Uzbek
/// piece is not spoken (Russian or English letters read as Uzbek were gibberish — owner review 2026-12-14).
enum Voices {
    enum Voice: Hashable, Sendable {
        /// tiny-voca (Apache-2.0), bundled with every build — English only.
        case tinyVoca(TinyVocaSynth.Voice)
        /// tiny-voca-ru (Apache-2.0, data CC BY 4.0), its male voice M, bundled with every build — Russian only.
        case tinyVocaRussian
        /// Gapiring Edge (CC BY 4.0), bundled with every build — Uzbek only.
        case gapiring
        /// A system voice by name; any voice of the language when that one isn't installed.
        case apple(String)
    }

    static func chain(for language: SpokenLanguage) -> [Voice] {
        switch language {
        case .english: [.tinyVoca(.m2), .apple("Daniel")]
        case .russian: [.tinyVocaRussian, .apple("Milena")]
        case .uzbek: [.gapiring]
        }
    }

    /// In this build (the neural voices are bundled; Apple's are the system's).
    static func installed(_ voice: Voice) -> Bool {
        switch voice {
        case .tinyVoca: TinyVocaSynth.bundledDirectory != nil
        case .tinyVocaRussian: TinyVocaSynth.bundledRussianDirectory != nil
        case .gapiring: GapiringSynth.bundledDirectory != nil
        case .apple: true
        }
    }

    /// The voices that can speak `language` here, best first.
    static func usable(for language: SpokenLanguage, installed: (Voice) -> Bool = Voices.installed) -> [Voice] {
        chain(for: language).filter(installed)
    }

    typealias Reader = @Sendable (String) async -> ([Float], Double)?

    /// A voice as text in, samples out: for the videos Aethera makes and for the self-tests. The neural voices only.
    static func reader(_ voice: Voice) -> Reader? {
        switch voice {
        case .tinyVoca(let v):
            guard let dir = TinyVocaSynth.bundledDirectory, let synth = try? TinyVocaSynth(directory: dir) else { return nil }
            return { text in (await synth.synthesize(text, voice: v, speed: Speaker.pace), TinyVocaSynth.sampleRate) }
        case .tinyVocaRussian:
            guard let dir = TinyVocaSynth.bundledRussianDirectory, let synth = try? TinyVocaSynth.russian(directory: dir)
            else { return nil }
            return { text in (await synth.synthesize(text, voice: .m2, speed: Speaker.pace), TinyVocaSynth.sampleRate) }
        case .gapiring:
            guard let dir = GapiringSynth.bundledDirectory, let synth = try? GapiringSynth(directory: dir) else { return nil }
            return { text in (await synth.synthesize(text), GapiringSynth.sampleRate) }
        case .apple:
            return nil
        }
    }
}
