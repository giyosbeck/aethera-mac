import AVFoundation

/// Aethera's voice. Text is rendered to PCM by the language's voice from `Voices` (tiny-voca, tiny-voca-ru, Gapiring, or Apple via
/// `write`) and played through
/// a `VoiceOutput` — in Aethera mode that is the microphone's engine, so echo cancellation lets the user interrupt.
/// Sentences are pipelined: the next one renders while the current one plays. `stop()` is immediate.
@MainActor
final class Speaker: NSObject {
    private let settings: AppSettings
    /// Gapiring loads once, off the main thread; ~200 MB while loaded, so it goes with `releaseVoices`.
    private var gapiring: Task<GapiringSynth?, Never>?
    /// tiny-voca loads once, off the main thread (~0.6 s); nil inside when its files are missing or broken.
    private var tinyVoca: Task<TinyVocaSynth?, Never>?
    /// tiny-voca-ru the same way (its frontend's dictionary and accent model load with it, ~0.15 s).
    private var tinyVocaRu: Task<TinyVocaSynth?, Never>?
    private let renderer = AVSpeechSynthesizer()
    private let standalone = StandaloneOutput()
    private var recorderOutput: RecorderOutput?
    private var generation = 0
    private(set) var isSpeaking = false
    /// What Aethera is saying right now (echo guard: the mic must not take Aethera's own words as a command).
    private(set) var currentText = ""
    /// How loud the voice is at each moment (the character on the notch moves with it).
    let envelope = VoiceEnvelope()

    /// Breath between sentences — back-to-back sentences sounded robotic.
    private static let sentencePause = 0.22
    /// Audio a streamed sentence has ready before it starts: a busy main thread right after the voice starts (the notch
    /// redrawing for the reply) must not leave the player without audio mid-word (review 2026-12-15). Two chunks.
    private static let streamLead = 0.25
    /// Volume while the user might be talking over Aethera (until it's clear whether they are).
    private static let duckedVolume: Float = 0.12
    /// Short replies rendered once and replayed ("Yes, sir?", "Very well.") — idea from Mycroft's TTS cache.
    private var phraseCache: [String: PCMChunk] = [:]
    /// Ends the Gapiring sentence being streamed (its model stops at the next chunk).
    private var stopStream: (@Sendable () -> Void)?

    /// One output for everything instead of the microphone's engine or the standalone one (`--selftest-first-sound`).
    private let fixedOutput: (any VoiceOutput)?

    /// Instead of the voices, which a test build doesn't carry.
    private let fixedVoice: ((String) -> PCMChunk?)?

    init(settings: AppSettings, output: (any VoiceOutput)? = nil, voice: ((String) -> PCMChunk?)? = nil) {
        self.settings = settings
        self.fixedOutput = output
        self.fixedVoice = voice
        super.init()
    }

    /// Aethera mode: play through the microphone's engine (echo-cancelled).
    func attach(recorder: AudioRecorder) {
        recorderOutput = RecorderOutput(recorder: recorder)
    }

    /// Returns when the first sound was handed to the player; nil when none was (cut before it, or no voice).
    @discardableResult
    func say(_ text: String, language: SpokenLanguage) async -> ContinuousClock.Instant? {
        let parts = Self.voiced(text, language: language)
        let stops = interruptions
        let sound = FirstSound()
        for part in parts {
            guard interruptions == stops else { break }   // "stop" in the middle ends the whole reply
            // So does a newer reply cutting in: the rest of this one must not cut it in turn (review 2026-12-15).
            guard await speak(part.text, language: part.language, sound: sound) else { break }
        }
        return sound.at
    }

    /// When a reply's first audio went to the player — its own, so a newer reply never stamps an older one.
    @MainActor
    private final class FirstSound {
        private(set) var at: ContinuousClock.Instant?
        func note() { if at == nil { at = .now } }
    }

    /// Which voice reads which part of a reply (owner 2026-12-15; until then Uzbek pieces were skipped). Uzbek
    /// pieces — a quoted message, a file name, or a whole Uzbek reply — go to the Uzbek voice in Latin letters, the
    /// only ones it reads; in an Uzbek reply a Russian quote keeps the Russian voice and the rest stays Uzbek.
    /// Neighbours for the same voice are joined, so a reply is cut only where the voice changes.
    /// Outside an Uzbek reply a piece must be plainly Uzbek — mostly Uzbek words, or its own letters (oʻ ў қ ғ ҳ) —
    /// so "I called O'Brien today." stays English (review 2026-12-15).
    nonisolated static func voiced(_ text: String, language: SpokenLanguage) -> [(text: String, language: SpokenLanguage)] {
        let pieces = UzbekText.sentences(text).map { p in
            (text: p.text, uzbek: p.uzbek && (language == .uzbek || UzbekText.mostlyUzbek(p.text)
                || p.text.range(of: "[ʻўқғҳЎҚҒҲ]", options: .regularExpression) != nil))
        }
        guard language == .uzbek || pieces.contains(where: \.uzbek) else { return [(text, language)] }
        var parts: [(text: String, language: SpokenLanguage)] = []
        for p in pieces {
            let voice: SpokenLanguage = p.uzbek ? .uzbek
                : language == .uzbek && SpokenLanguage.detect(p.text) == .russian ? .russian : language
            let said = voice == .uzbek ? UzbekText.latin(p.text) : p.text
            if let last = parts.last, last.language == voice {
                parts[parts.count - 1] = (last.text + " " + said, voice)
            } else {
                parts.append((said, voice))
            }
        }
        return parts
    }

    /// Speaking pace (1.0 = the voice's own speed). The owner's 0.86 for everyone since the pace slider went
    /// (2026-12-14); 1.0 sounded "so fast, robotic" to him.
    static let pace: Float = 0.86

    /// Loads each language's neural voice (called when Aethera turns on); the Uzbek one (~200 MB) only for someone who
    /// talks Uzbek.
    func warmUp(uzbek: Bool) {
        for l in [SpokenLanguage.english, .russian] + (uzbek ? [.uzbek] : []) {
            switch Voices.usable(for: l).first {
            case .tinyVoca: _ = tinyVocaSynth()
            case .tinyVocaRussian: _ = tinyVocaRussianSynth()
            case .gapiring: _ = gapiringSynth()
            case .apple, nil: break
            }
        }
    }

    /// Renders short lines ahead of time so they play instantly (the model-written "I'm listening" variants).
    func prerender(_ lines: [String], language: SpokenLanguage) async {
        let voices = Voices.usable(for: language)
        for line in lines { _ = await render(line, voices, language, first: true) }
    }

    /// Counts stops from outside (barge-in, "stop") — a reply spoken in parts must not go on after one.
    private(set) var interruptions = 0

    /// Stop talking now (barge-in, "stop"). Never cancels the action that was being confirmed.
    func stop() {
        interruptions += 1
        halt()
    }

    private func halt() {
        stopStream?()
        stopStream = nil
        generation += 1
        isSpeaking = false
        currentText = ""
        output.stopPlayback()
        standalone.stopPlayback()
        envelope.stop()
    }

    /// Quieter while the user may be interrupting; back to normal if it was only echo or noise.
    func duck(_ on: Bool) {
        guard isSpeaking || !on else { return }
        output.setVolume(on ? Self.duckedVolume : 1)
    }

    private var output: VoiceOutput {
        if let fixedOutput { return fixedOutput }
        if let r = recorderOutput, r.isAvailable { return r }
        return standalone
    }

    /// Says `text` in one voice; false when it was cut (a stop, or a newer reply).
    private func speak(_ text: String, language: SpokenLanguage, sound: FirstSound) async -> Bool {
        let voices = Voices.usable(for: language)
        halt()
        let gen = generation
        isSpeaking = true
        currentText = text
        defer { if gen == generation { isSpeaking = false; currentText = "" } }
        let sentences = SpeechAudio.sentences(text)
        let target = output
        target.setVolume(1)
        var next: Task<PCMChunk?, Never>?
        var from = 0
        if let synth = await streamingVoice(sentences[0], voices) {
            guard gen == generation else { return false }   // cut while the voice loaded: start nothing
            // Gapiring starts the first sentence while it makes the rest of it (~0.3 s sooner); the next sentence
            // renders behind it on the same queue, as before.
            let stream = synth.stream(sentences[0])
            stopStream = stream.stop
            if sentences.count > 1 { next = Task { await render(sentences[1], voices, language, first: false) } }
            guard await playStreamed(stream.chunks, key: cacheKey(sentences[0], voices, short: true), to: target, gen: gen,
                                     sound: sound)
            else { return false }
            from = 1
        } else {
            next = Task { await render(sentences[0], voices, language, first: true) }
        }
        for i in sentences.indices.dropFirst(from) {
            let buf = await next?.value
            next = i + 1 < sentences.count
                ? Task { await render(sentences[i + 1], voices, language, first: false) } : nil
            guard gen == generation else { return false }
            guard let buf else { continue }
            sound.note()
            envelope.queue(buf.buffer)
            await target.play(buf)
            guard gen == generation else { return false }   // cut: don't wait for the next sentence to be rendered
            envelope.played()
        }
        return gen == generation
    }

    /// Gapiring, loaded, for a first sentence that is not already in the phrase cache — else nil (the whole-sentence
    /// path: other voices render a sentence in a few tens of ms).
    private func streamingVoice(_ sentence: String, _ voices: [Voices.Voice]) async -> GapiringSynth? {
        guard fixedVoice == nil, case .gapiring? = voices.first, cacheKey(sentence, voices, short: false).flatMap({ phraseCache[$0] }) == nil
        else { return nil }
        return await gapiringSynth().value
    }

    /// Queues each chunk as it comes (waiting for each to finish would leave a gap before the next), then waits for the
    /// last to play. True when the sentence played to its end; a short one is kept in the phrase cache then.
    private func playStreamed(_ chunks: AsyncThrowingStream<[Float], Error>, key: String?, to target: VoiceOutput,
                              gen: Int, sound: FirstSound) async -> Bool {
        var all: [Float] = []
        var held: [PCMChunk] = [], heldSeconds = 0.0, started = false
        var whole = true
        do {
            for try await samples in chunks {
                guard gen == generation else { return false }   // a late chunk must not restart a stopped player
                guard let buf = SpeechAudio.buffer(samples, sampleRate: GapiringSynth.sampleRate) else { continue }
                if key != nil { all += samples }
                if started {
                    envelope.queue(buf)
                    target.enqueue(PCMChunk(buffer: buf))
                } else {
                    held.append(PCMChunk(buffer: buf))
                    heldSeconds += Double(samples.count) / GapiringSynth.sampleRate
                    if heldSeconds >= Self.streamLead {
                        sound.note()
                        held.forEach { envelope.queue($0.buffer) }
                        held.forEach(target.enqueue)
                        held = []
                        started = true
                    }
                }
            }
        } catch {
            whole = false   // the model failed mid-line (logged): what came is played, none of it is kept
        }
        // A cancelled task ends the loop without an error: count it as a cut, so a partial line is never kept.
        guard gen == generation, !Task.isCancelled else { return false }
        if !held.isEmpty { sound.note() }
        held.forEach { envelope.queue($0.buffer) }
        held.forEach(target.enqueue)   // a line shorter than the lead
        stopStream = nil
        // A few silent samples after the last chunk: when they have played, everything before them has.
        if let tail = SpeechAudio.buffer([Float](repeating: 0, count: 240), sampleRate: GapiringSynth.sampleRate) {
            await target.play(PCMChunk(buffer: tail))
        }
        guard gen == generation else { return false }
        envelope.played()
        if whole, let key, let buf = SpeechAudio.buffer(all, sampleRate: GapiringSynth.sampleRate) {
            remember(PCMChunk(buffer: buf), key)
        }
        return true
    }

    /// The phrase-cache key of a sentence; nil (`short`) when it is too long to keep.
    private func cacheKey(_ sentence: String, _ voices: [Voices.Voice], short: Bool) -> String? {
        if short, sentence.split(separator: " ").count > 10 { return nil }
        return "\(voices.first.map { "\($0)" } ?? "-")|\(sentence)"
    }

    private func remember(_ chunk: PCMChunk, _ key: String) {
        if phraseCache.count >= 64 { phraseCache.removeAll() }
        phraseCache[key] = chunk
    }

    private func render(_ sentence: String, _ voices: [Voices.Voice], _ language: SpokenLanguage,
                        first: Bool) async -> PCMChunk? {
        if first, let key = cacheKey(sentence, voices, short: false), let hit = phraseCache[key] { return hit }
        let chunk = await renderUncached(sentence, voices, language, first: first)
        if first, let chunk, let key = cacheKey(sentence, voices, short: true) { remember(chunk, key) }
        return chunk
    }

    /// The first voice in `voices` that loads speaks the sentence (`Voices` keeps the order).
    private func renderUncached(_ sentence: String, _ voices: [Voices.Voice], _ language: SpokenLanguage,
                                first: Bool) async -> PCMChunk? {
        if let fixedVoice { return fixedVoice(sentence) }
        let pause = first ? 0 : Self.sentencePause
        for voice in voices {
            switch voice {
            case .tinyVoca(let v):
                guard let synth = await tinyVocaSynth().value else { continue }
                // The pace is the model's own speed (1.0 = as trained, larger = faster).
                let samples = await synth.synthesize(sentence, voice: v, speed: Self.pace)
                return SpeechAudio.buffer(samples, sampleRate: TinyVocaSynth.sampleRate, pause: pause).map(PCMChunk.init)
            case .tinyVocaRussian:
                guard let synth = await tinyVocaRussianSynth().value else { continue }
                // The male voice M (id 1, as tiny-voca's M2); numbers become words in its own frontend.
                let samples = await synth.synthesize(sentence, voice: .m2, speed: Self.pace)
                return SpeechAudio.buffer(samples, sampleRate: TinyVocaSynth.sampleRate, pause: pause).map(PCMChunk.init)
            case .gapiring:
                // Its own pace (no speed input); digits become Uzbek words inside.
                guard let synth = await gapiringSynth().value else { continue }
                let samples = await synth.synthesize(sentence)
                return SpeechAudio.buffer(samples, sampleRate: GapiringSynth.sampleRate, pause: pause).map(PCMChunk.init)
            case .apple(let name):
                let u = AVSpeechUtterance(string: sentence)
                u.voice = Self.appleVoice(named: name, language: language)
                u.rate = AVSpeechUtteranceDefaultSpeechRate * Self.pace
                let parts = await renderApple(u)
                return SpeechAudio.join(parts.map(\.buffer), pause: pause).map(PCMChunk.init)
            }
        }
        return nil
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

    /// Lets the neural voices go (tiny-voca ~95 MB, tiny-voca-ru ~60 MB, Gapiring ~200 MB); the next sentence
    /// loads them again in well under a second. A sentence being rendered keeps its own reference and finishes.
    func releaseVoices() {
        guard tinyVoca != nil || tinyVocaRu != nil || gapiring != nil else { return }
        tinyVoca = nil
        tinyVocaRu = nil
        gapiring = nil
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

    private func tinyVocaRussianSynth() -> Task<TinyVocaSynth?, Never> {
        if let tinyVocaRu { return tinyVocaRu }
        let task = Task.detached(priority: .userInitiated) { () -> TinyVocaSynth? in
            guard let dir = TinyVocaSynth.bundledRussianDirectory else { return nil }
            do {
                return try TinyVocaSynth.russian(directory: dir)
            } catch {
                Log.app.error("tiny-voca-ru did not load (Russian falls back to Apple): \(String(describing: error), privacy: .public)")
                return nil
            }
        }
        tinyVocaRu = task
        return task
    }

    private func gapiringSynth() -> Task<GapiringSynth?, Never> {
        if let gapiring { return gapiring }
        let task = Task.detached(priority: .userInitiated) { () -> GapiringSynth? in
            guard let dir = GapiringSynth.bundledDirectory else { return nil }
            do {
                return try GapiringSynth(directory: dir)
            } catch {
                Log.app.error("Gapiring did not load (Uzbek is not spoken): \(String(describing: error), privacy: .public)")
                return nil
            }
        }
        gapiring = task
        return task
    }

    /// An Apple voice by name (Daniel, Milena), else any voice of that language.
    static func appleVoice(named name: String, language: SpokenLanguage) -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices().first { $0.name == name && $0.language == language.bcp47 }
            ?? AVSpeechSynthesisVoice(language: language.bcp47)
    }
}
