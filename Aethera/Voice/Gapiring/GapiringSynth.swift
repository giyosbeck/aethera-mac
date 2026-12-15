// Adapted from Gapiring for iOS and macOS 0.2.0 (https://github.com/Islomov49/gapiring-ios), Sources/Gapiring/Engine.swift,
// MIT License, Copyright (c) 2026 Gapi (https://gapi.uz) — moved from the package's Objective-C bindings onto the
// onnxruntime C API Aethera already ships, so the app carries one ONNX Runtime, not two. The model it reads is
// CC BY 4.0: "Gapiring by Gapi (https://gapi.uz), an adaptation of Kyutai Pocket TTS
// (https://huggingface.co/kyutai/pocket-tts), CC BY 4.0".
import Foundation
import os

/// Uzbek neural voice (owner 2026-12-15): Gapiring Edge v2, the male voice m1, 24 kHz mono, about 10× faster than real
/// time on two cores. The model does not read digits: `UzbekNumbers.spoken` turns numbers, times and percentages into
/// words first. Files: Aethera.app/Contents/Resources/gapiring (scripts/install-gapiring.sh → models/gapiring, copied
/// by scripts/build.sh). About 200 MB once loaded, so Speaker lets it go with the other neural voices.
final class GapiringSynth: @unchecked Sendable {
    static let sampleRate = 24_000.0
    /// The voice, role and manner the owner heard in the research samples (2026-12-14): m1, the lively assistant,
    /// neutral. The seed keeps a line sounding the same every time.
    static let voice = "m1", role = "assistant", manner = "neutral"
    static let seed: UInt32 = 1
    static let peak: Float = 0.99

    private let engine: GapiringEngine
    /// The model is used from this queue only (one line at a time).
    private let queue = DispatchQueue(label: "uz.aethera.gapiring", qos: .userInitiated)

    static let bundledDirectory: URL? = {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("gapiring", isDirectory: true) else { return nil }
        return isComplete(dir) ? dir : nil
    }()

    static func isComplete(_ dir: URL) -> Bool {
        ["bundle.json", "tokenizer.json", "init_states.onnx", "text_conditioner_int8.onnx", "flow_lm_main_int8.onnx",
         "flow_lm_flow_int8.onnx", "mimi_decoder_int8.onnx", "voices/\(voice).bin"]
            .allSatisfy { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    init(directory: URL, threads: Int32 = 2) throws {
        engine = try GapiringEngine(dir: directory, threads: threads)
    }

    /// PCM (24 kHz) for one sentence, off the main thread. Digits are read as Uzbek words.
    func synthesize(_ text: String) async -> [Float] {
        await withCheckedContinuation { cont in
            queue.async { [self] in
                do {
                    cont.resume(returning: try render(text))
                } catch {
                    Log.app.error("gapiring: \(String(describing: error), privacy: .public)")
                    cont.resume(returning: [])
                }
            }
        }
    }

    /// One sentence as the model makes it (owner 2026-12-15, "make Gapiring streaming"): the first chunk after one
    /// frame (80 ms of audio, ~20 ms of work), so the voice starts while the rest is made instead of after all of it.
    /// The same pieces, gaps and numbers-as-words as `render`. A whole line can't be scaled down once its start is
    /// playing, so a sample over `peak` lowers the gain from that chunk on. Calling `stop` (or dropping the stream)
    /// ends the line at its next chunk, or before it starts if it is still waiting in the queue; a later sentence
    /// already queued with `synthesize` still renders to its end.
    func stream(_ text: String) -> (chunks: AsyncThrowingStream<[Float], Error>, stop: @Sendable () -> Void) {
        let (chunks, cont) = AsyncThrowingStream<[Float], Error>.makeStream()
        let stopped = OSAllocatedUnfairLock(initialState: false)
        let stop: @Sendable () -> Void = { stopped.withLock { $0 = true } }
        cont.onTermination = { _ in stop() }
        queue.async { [self] in
            guard !stopped.withLock({ $0 }) else { cont.finish(); return }
            var gain: Float = 1
            do {
                try pieces(text) { chunk in
                    guard !stopped.withLock({ $0 }) else { return false }
                    let loudest = chunk.reduce(Float(0)) { max($0, abs($1)) }
                    if loudest * gain > Self.peak { gain = Self.peak / loudest }
                    cont.yield(gain == 1 ? chunk : chunk.map { $0 * gain })
                    return true
                }
                cont.finish()
            } catch {
                Log.app.error("gapiring: \(String(describing: error), privacy: .public)")
                cont.finish(throwing: error)
            }
        }
        return (chunks, stop)
    }

    /// Synchronous rendering (call on `queue`, or from a self-test that owns this instance).
    func render(_ text: String) throws -> [Float] {
        var out: [Float] = []
        try pieces(text) { out += $0; return true }
        let loudest = out.reduce(Float(0)) { max($0, abs($1)) }
        if loudest > Self.peak { out = out.map { $0 * (Self.peak / loudest) } }
        return out
    }

    /// The audio of a line in the order it is made, 0.25 s of silence between its pieces; `onChunk` returns false to
    /// end the line there.
    private func pieces(_ text: String, _ onChunk: ([Float]) -> Bool) throws {
        let tags = try GapiringText.tags(role: Self.role, manner: Self.manner)
        let gap = [Float](repeating: 0, count: Int(0.25 * Self.sampleRate))
        for (i, piece) in GapiringText.pieces(UzbekNumbers.spoken(text), role: Self.role).enumerated() {
            if i > 0, !onChunk(gap) { return }
            guard try engine.stream(piece, voice: Self.voice, tags: tags, seed: Self.seed, onChunk: onChunk) else { return }
        }
    }

    /// The token ids the model reads for one piece (for the tests).
    func tokens(_ text: String) throws -> [Int] {
        engine.tokens(text, tags: try GapiringText.tags(role: Self.role, manner: Self.manner))
    }
}

/// The generation loop over the graphs of a model folder: bundle.json, tokenizer.json, init_states.onnx,
/// text_conditioner / flow_lm_main / flow_lm_flow / mimi_decoder (_int8.onnx) and voices/<voice>.bin.
/// One line at a time (not thread-safe).
final class GapiringEngine {
    private struct State { let input: String; let output: String }

    private let dir: URL
    private let ort: OrtRuntime
    private let textCond: OpaquePointer, main: OpaquePointer, flow: OpaquePointer, decoder: OpaquePointer
    private let meta: [String: Any]
    private let tokenizer: GapiringTokenizer
    private let lmStates: [State], mimiStates: [State]
    /// The start states come out of a tiny graph (init_states.onnx) once; a run never changes its inputs, so the same
    /// values serve every line — they must outlive every step that reads them, hence held here.
    private let lmStart: [OrtTensor], mimiStart: [OrtTensor]
    private let emptySequence: OrtTensor, emptyText: OrtTensor
    private var voiceStates: [String: [OrtTensor]] = [:]
    private let ldim: Int
    let sampleRate: Int

    init(dir: URL, threads: Int32) throws {
        self.dir = dir
        let ort = try OrtRuntime(name: "aethera-gapiring", threads: threads)
        self.ort = ort
        guard let m = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("bundle.json"))) as? [String: Any] else {
            throw GapiringError.model("bundle.json: not an object")
        }
        meta = m
        tokenizer = try GapiringTokenizer(json: Data(contentsOf: dir.appendingPathComponent("tokenizer.json")))
        func manifest(_ key: String) throws -> [State] {
            guard let rows = m[key] as? [[String: Any]] else { throw GapiringError.model("bundle.json: \(key)") }
            return try rows.map {
                guard let i = $0["input_name"] as? String, let o = $0["output_name"] as? String else {
                    throw GapiringError.model("bundle.json: \(key) names")
                }
                return State(input: i, output: o)
            }
        }
        lmStates = try manifest("flow_lm_state_manifest")
        mimiStates = try manifest("mimi_state_manifest")
        ldim = try Self.number(m, "latent_dim").intValue
        sampleRate = try Self.number(m, "sample_rate").intValue

        let start = try ort.session(dir.appendingPathComponent("init_states.onnx"))
        defer { ort.release(start) }
        let names = lmStates.map { "lm_" + $0.input } + mimiStates.map { "mimi_" + $0.input } + ["empty_sequence", "empty_text"]
        let out = try ort.run(start, ["seed": try ort.floats([0], [1])], outputs: names)
        func take(_ name: String) throws -> OrtTensor {
            guard let v = out[name] else { throw GapiringError.model("init_states.onnx: no output \(name)") }
            return v
        }
        lmStart = try lmStates.map { try take("lm_" + $0.input) }
        mimiStart = try mimiStates.map { try take("mimi_" + $0.input) }
        emptySequence = try take("empty_sequence")
        emptyText = try take("empty_text")
        // The four graphs last, and released here if one fails: `deinit` does not run when `init` throws, so sessions
        // opened before a later failure used to stay in memory (review 2026-12-15).
        var opened: [OpaquePointer] = []
        do {
            for name in ["text_conditioner_int8", "flow_lm_main_int8", "flow_lm_flow_int8", "mimi_decoder_int8"] {
                opened.append(try ort.session(dir.appendingPathComponent("\(name).onnx")))
            }
        } catch {
            opened.forEach(ort.release)
            throw error
        }
        textCond = opened[0]
        main = opened[1]
        flow = opened[2]
        decoder = opened[3]
    }

    deinit {
        [textCond, main, flow, decoder].forEach { ort.release($0) }
    }

    private static func number(_ m: [String: Any], _ key: String) throws -> NSNumber {
        guard let n = m[key] as? NSNumber else { throw GapiringError.model("bundle.json: \(key)") }
        return n
    }

    /// One step of the backbone: "conditioning", "eos_logit" and the next states.
    private func step(_ sequence: OrtTensor, _ text: OrtTensor, _ states: [OrtTensor]) throws -> (cond: OrtTensor, eos: Float, states: [OrtTensor]) {
        var feed: [String: OrtTensor] = ["sequence": sequence, "text_embeddings": text]
        for (i, s) in lmStates.enumerated() { feed[s.input] = states[i] }
        let out = try ort.run(main, feed, outputs: ["conditioning", "eos_logit"] + lmStates.map(\.output))
        guard let cond = out["conditioning"], let eos = out["eos_logit"] else { throw GapiringError.model("flow_lm_main: outputs") }
        let next = try lmStates.map { s -> OrtTensor in
            guard let v = out[s.output] else { throw GapiringError.model("flow_lm_main: no \(s.output)") }
            return v
        }
        return (cond, try eos.floats()[0], next)
    }

    private func voice(_ voice: String) throws -> [OrtTensor] {
        if let s = voiceStates[voice] { return s }
        guard let shapes = meta["voice_shapes"] as? [String: [NSNumber]], let shape = shapes[voice] else {
            throw GapiringError.unknown("voice \(voice): choose from \(GapiringText.voices)")
        }
        let data = try Data(contentsOf: dir.appendingPathComponent("voices/\(voice).bin"))   // float32, little-endian
        let values = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let emb = try ort.floats(values, shape.map(\.intValue))
        let states = try step(emptySequence, emb, lmStart).states
        voiceStates[voice] = states
        return states
    }

    /// The token ids of one piece with its symbols in front (`GapiringText.tags`).
    func tokens(_ text: String, tags: String) -> [Int] {
        tokenizer.encode(GapiringText.full(text, tags: tags))
    }

    /// Calls `onChunk` with 24 kHz mono float audio as it is made: the first chunk after one frame (80 ms), then every
    /// `chunkFrames` frames. Return false from `onChunk` to stop the line. Returns false when `onChunk` stopped it.
    @discardableResult
    func stream(_ text: String, voice v: String, tags: String, seed: UInt32, chunkFrames: Int = 3,
                onChunk: ([Float]) -> Bool) throws -> Bool {
        var rand = Mulberry32(seed)
        let std = try Self.number(meta, "temperature").doubleValue.squareRoot()
        let ids = tokens(text, tags: tags)
        let perSecond = try Self.number(meta, "tokens_per_second_estimate").doubleValue
        let padding = try Self.number(meta, "gen_seconds_padding").doubleValue
        let maxGen = Int((Double(ids.count) / perSecond + padding) * (try Self.number(meta, "frame_rate").doubleValue))
        let after = (GapiringText.words(text) <= 4 ? 3 : 1) + 2
        let eosThreshold = try Self.number(meta, "eos_threshold").floatValue
        let minFrames = try Self.number(meta, "min_frames_before_eos").intValue
        let fade = try Self.number(meta, "fade_in_samples").intValue

        let tokenIds = try ort.int64s(ids.map(Int64.init), [1, ids.count])
        guard let emb = try ort.run(textCond, ["token_ids": tokenIds], outputs: ["text_embeddings"])["text_embeddings"] else {
            throw GapiringError.model("text_conditioner: no text_embeddings")
        }
        var lm = try step(emptySequence, emb, try voice(v))
        var mimi = mimiStart
        let s0 = try ort.floats([0], [1, 1]), s1 = try ort.floats([1], [1, 1])
        var latent = [Float](repeating: .nan, count: ldim)
        var pending: [[Float]] = []
        var eosStep = -1
        var first = true

        func decode() throws -> [Float] {
            var feed: [String: OrtTensor] = ["latent": try ort.floats(pending.flatMap { $0 }, [1, pending.count, ldim])]
            for (i, s) in mimiStates.enumerated() { feed[s.input] = mimi[i] }
            let out = try ort.run(decoder, feed, outputs: ["audio"] + mimiStates.map(\.output))
            mimi = try mimiStates.map { s -> OrtTensor in
                guard let value = out[s.output] else { throw GapiringError.model("mimi_decoder: no \(s.output)") }
                return value
            }
            guard let a = out["audio"] else { throw GapiringError.model("mimi_decoder: no audio") }
            var audio = try a.floats()
            if first {
                for i in 0..<min(fade, audio.count) { audio[i] *= Float(i) / Float(fade) }
                first = false
            }
            pending.removeAll(keepingCapacity: true)
            return audio
        }

        var go = true
        var n = 0
        while go && n < maxGen {
            lm = try step(try ort.floats(latent, [1, 1, ldim]), emptyText, lm.states)
            if lm.eos > eosThreshold && eosStep == -1 && n >= minFrames { eosStep = n }
            if eosStep != -1 && n >= eosStep + after { break }
            var noise = [Float](repeating: 0, count: ldim)
            var i = 0
            while i < ldim {   // Box-Muller pairs
                let u = max(rand.next(), 1e-12), w = rand.next()
                let r = (-2 * log(u)).squareRoot() * std
                noise[i] = Float(r * cos(2 * Double.pi * w))
                if i + 1 < ldim { noise[i + 1] = Float(r * sin(2 * Double.pi * w)) }
                i += 2
            }
            guard let dirValue = try ort.run(flow, ["c": lm.cond, "s": s0, "t": s1, "x": try ort.floats(noise, [1, ldim])],
                                             outputs: ["flow_dir"])["flow_dir"] else {
                throw GapiringError.model("flow_lm_flow: no flow_dir")
            }
            let dir = try dirValue.floats()
            latent = (0..<ldim).map { noise[$0] + dir[$0] }
            pending.append(latent)
            if first || pending.count >= chunkFrames { go = onChunk(try decode()) }
            n += 1
        }
        if go && !pending.isEmpty { go = onChunk(try decode()) }
        return go
    }
}
