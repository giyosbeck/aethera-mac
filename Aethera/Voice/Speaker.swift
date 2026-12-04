import AVFoundation

/// Aethera's voice. Text is rendered to PCM (tiny-voca for English, Piper neural voices, or Apple voices via `write`)
/// and played through
/// a `VoiceOutput` — in Aethera mode that is the microphone's engine, so echo cancellation lets the user interrupt.
/// Sentences are pipelined: the next one renders while the current one plays. `stop()` is immediate.
@MainActor
final class Speaker: NSObject {
    private let settings: AppSettings
    private var piperCache: [String: PiperSynth] = [:]
    /// tiny-voca loads once, off the main thread (~0.6 s); nil inside when its files are missing or broken.
    private var tinyVoca: Task<TinyVocaSynth?, Never>?
    private let renderer = AVSpeechSynthesizer()
    private let standalone = StandaloneOutput()
    private var recorderOutput: RecorderOutput?
    private var generation = 0
    private(set) var isSpeaking = false
    /// What Aethera is saying right now (echo guard: the mic must not take Aethera's own words as a command).
    private(set) var currentText = ""

    /// Breath between sentences — back-to-back sentences sounded robotic.
    private static let sentencePause = 0.22
    /// Volume while the user might be talking over Aethera (until it's clear whether they are).
    private static let duckedVolume: Float = 0.12
    /// Short replies rendered once and replayed ("Yes, sir?", "Very well.") — idea from Mycroft's TTS cache.
    private var phraseCache: [String: PCMChunk] = [:]

    init(settings: AppSettings) {
        self.settings = settings
        super.init()
    }

    /// Aethera mode: play through the microphone's engine (echo-cancelled).
    func attach(recorder: AudioRecorder) {
        recorderOutput = RecorderOutput(recorder: recorder)
    }

    func say(_ text: String, language: SpokenLanguage) async {
        // Uzbek pieces (a Telegram message, a mail) are read with the Russian voice in Cyrillic — see UzbekText.
        let pieces = UzbekText.pieces(text)
        guard pieces.contains(where: \.uzbek) else {
            await speak(text, voiceID: voiceID(for: language), language: language)
            return
        }
        for p in pieces {
            let l: SpokenLanguage = p.uzbek ? .russian : language
            await speak(p.uzbek ? UzbekText.forRussianVoice(p.text) : p.text, voiceID: voiceID(for: l), language: l)
        }
    }

    private func voiceID(for language: SpokenLanguage) -> String? {
        VoiceCatalog.resolve(language == .russian ? settings.voiceRU : settings.voiceEN, for: language)
    }

    /// Settings "Play" button: any voice, any text.
    func preview(_ text: String, voiceID: String?, language: SpokenLanguage) {
        Task { await speak(text, voiceID: VoiceCatalog.resolve(voiceID, for: language), language: language) }
    }

    /// Loads Piper models and pre-renders the fixed short replies (called when Aethera turns on).
    func warmUp() {
        for l in [SpokenLanguage.english, .russian] {
            let id = VoiceCatalog.resolve(l == .russian ? settings.voiceRU : settings.voiceEN, for: l)
            if let folder = id.flatMap({ VoiceOption(id: $0, name: "", detail: "").piperFolder }) {
                _ = piperSynth(folder)
            }
            if id.flatMap(TinyVocaSynth.Voice.init(id:)) != nil { _ = tinyVocaSynth() }
        }
    }

    /// Renders short lines ahead of time so they play instantly (the model-written "I'm listening" variants).
    func prerender(_ lines: [String], language: SpokenLanguage) async {
        let id = VoiceCatalog.resolve(language == .russian ? settings.voiceRU : settings.voiceEN, for: language)
        for line in lines { _ = await render(line, id, language, first: true) }
    }

    /// Counts stops from outside (barge-in, "stop") — a reply spoken in parts must not go on after one.
    private(set) var interruptions = 0

    /// Stop talking now (barge-in, "stop"). Never cancels the action that was being confirmed.
    func stop() {
        interruptions += 1
        halt()
    }

    private func halt() {
        generation += 1
        isSpeaking = false
        currentText = ""
        output.stopPlayback()
        standalone.stopPlayback()
    }

    /// Quieter while the user may be interrupting; back to normal if it was only echo or noise.
    func duck(_ on: Bool) {
        guard isSpeaking || !on else { return }
        output.setVolume(on ? Self.duckedVolume : 1)
    }

    private var output: VoiceOutput {
        if let r = recorderOutput, r.isAvailable { return r }
        return standalone
    }

    private func speak(_ text: String, voiceID: String?, language: SpokenLanguage) async {
        halt()
        let gen = generation
        isSpeaking = true
        currentText = text
        defer { if gen == generation { isSpeaking = false; currentText = "" } }
        let sentences = SpeechAudio.sentences(text)
        let target = output
        target.setVolume(1)
        var next: Task<PCMChunk?, Never>? = Task { await render(sentences[0], voiceID, language, first: true) }
        for i in sentences.indices {
            let buf = await next?.value
            next = i + 1 < sentences.count
                ? Task { await render(sentences[i + 1], voiceID, language, first: false) } : nil
            guard gen == generation else { return }
            guard let buf else { continue }
            await target.play(buf)
        }
    }

    private func render(_ sentence: String, _ voiceID: String?, _ language: SpokenLanguage,
                        first: Bool) async -> PCMChunk? {
        let key = "\(voiceID ?? "-")|\(settings.speechRate)|\(sentence)"
        if first, let hit = phraseCache[key] { return hit }
        let chunk = await renderUncached(sentence, voiceID, language, first: first)
        if first, let chunk, sentence.split(separator: " ").count <= 10 {
            if phraseCache.count >= 64 { phraseCache.removeAll() }
            phraseCache[key] = chunk
        }
        return chunk
    }

    private func renderUncached(_ sentence: String, _ voiceID: String?, _ language: SpokenLanguage,
                                first: Bool) async -> PCMChunk? {
        let pause = first ? 0 : Self.sentencePause
        if let voice = voiceID.flatMap(TinyVocaSynth.Voice.init(id:)), let synth = await tinyVocaSynth().value {
            // The pace slider is the model's own speed (1.0 = as trained, larger = faster).
            let samples = await synth.synthesize(sentence, voice: voice, speed: Float(settings.speechRate))
            return SpeechAudio.buffer(samples, sampleRate: TinyVocaSynth.sampleRate, pause: pause).map(PCMChunk.init)
        }
        if let folder = voiceID.flatMap({ VoiceOption(id: $0, name: "", detail: "").piperFolder }),
           let synth = piperSynth(folder) {
            let samples = await synth.synthesize(sentence, speed: Float(settings.speechRate))
            return SpeechAudio.buffer(samples, sampleRate: synth.sampleRate, pause: pause).map(PCMChunk.init)
        }
        let u = AVSpeechUtterance(string: sentence)
        u.voice = Self.voice(id: voiceID, language: language)
        u.rate = AVSpeechUtteranceDefaultSpeechRate * Float(settings.speechRate)
        let parts = await renderApple(u)
        return SpeechAudio.join(parts.map(\.buffer), pause: pause).map(PCMChunk.init)
    }

    /// Apple voices rendered to buffers (not spoken directly) so they go through the echo-cancelled engine too.
    private func renderApple(_ u: AVSpeechUtterance) async -> [PCMChunk] {
        final class Box: @unchecked Sendable { var parts: [PCMChunk] = []; var done = false }
        let box = Box()
        return await withCheckedContinuation { cont in
            // AVFoundation calls back on its own queue: @Sendable keeps the closure off the MainActor (an isolated
            // closure traps there in Swift 6, as PIMActions.remindersDue did on 2026-11-17).
            renderer.write(u) { @Sendable buf in
                guard let pcm = buf as? AVAudioPCMBuffer, !box.done else { return }
                if pcm.frameLength == 0 {
                    box.done = true
                    cont.resume(returning: box.parts)
                } else {
                    box.parts.append(PCMChunk(buffer: pcm))
                }
            }
        }
    }

    /// Lets the neural voices go (tiny-voca ~95 MB, each Piper voice tens of MB); the next sentence loads them again
    /// in well under a second. A sentence being rendered keeps its own reference and finishes.
    func releaseVoices() {
        guard tinyVoca != nil || !piperCache.isEmpty else { return }
        tinyVoca = nil
        piperCache = [:]
        Log.app.notice("voices released")
    }

    private func tinyVocaSynth() -> Task<TinyVocaSynth?, Never> {
        if let tinyVoca { return tinyVoca }
        let task = Task.detached(priority: .userInitiated) { () -> TinyVocaSynth? in
            guard let dir = TinyVocaSynth.bundledDirectory else { return nil }
            do {
                return try TinyVocaSynth(directory: dir)
            } catch {
                Log.app.error("tiny-voca did not load (English falls back to Apple): \(String(describing: error), privacy: .public)")
                return nil
            }
        }
        tinyVoca = task
        return task
    }

    private func piperSynth(_ folder: String) -> PiperSynth? {
        if let s = piperCache[folder] { return s }
        let s = PiperSynth(voiceDir: PiperSynth.voicesRoot.appendingPathComponent(folder, isDirectory: true),
                           prosody: PiperSynth.chosen[folder])
        piperCache[folder] = s
        return s
    }

    /// The saved Apple voice, else Daniel (en-GB) / Milena (ru-RU), else any voice of that language.
    static func voice(id: String?, language: SpokenLanguage) -> AVSpeechSynthesisVoice? {
        if let id, let v = AVSpeechSynthesisVoice(identifier: id) { return v }
        let preferred = language == .russian ? "Milena" : "Daniel"
        return AVSpeechSynthesisVoice.speechVoices().first { $0.name == preferred && $0.language == language.bcp47 }
            ?? AVSpeechSynthesisVoice(language: language.bcp47)
    }

    /// Apple voices offered in Settings for one language (best quality first).
    static func choices(for language: SpokenLanguage) -> [AVSpeechSynthesisVoice] {
        let prefix = language == .russian ? "ru" : "en"
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { v in
            v.language.hasPrefix(prefix) && !v.voiceTraits.contains(.isNoveltyVoice)
        }
        return voices.sorted { a, b in
            a.quality.rawValue != b.quality.rawValue ? a.quality.rawValue > b.quality.rawValue : a.name < b.name
        }
    }
}
