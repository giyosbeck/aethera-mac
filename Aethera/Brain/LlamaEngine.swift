import Foundation
import llama

/// Thin, in-process wrapper over llama.cpp for short generations.
/// Key trick (measured in F0): a fixed prompt prefix (system prompt) is decoded once, its sequence state is
/// snapshotted, and every request restores that snapshot and decodes only its own few tokens.
actor LlamaEngine {
    struct Result: Sendable {
        let text: String
        let promptTokens: Int
        let generatedTokens: Int
        let milliseconds: Int
    }

    enum EngineError: Error { case loadFailed, contextFailed, tokenizeFailed, decodeFailed, notLoaded, promptTooLong }

    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    private var snapshots: [String: [UInt8]] = [:]
    /// A second, larger context on the same weights for long one-off prompts (research reads whole pages; the chat
    /// context is 2048 tokens). Created on first use, freed by `releaseScratch()`.
    private var scratch: OpaquePointer?
    private var scratchSize: UInt32 = 0

    var isLoaded: Bool { ctx != nil }
    static let batchSize = 1024

    func load(path: String, contextSize: UInt32 = 2048, threads: Int32 = 4) throws {
        guard ctx == nil else { return }
        llama_backend_init()
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 99  // whole model on Metal
        guard let m = llama_model_load_from_file(path, mp) else { throw EngineError.loadFailed }
        var cp = llama_context_default_params()
        cp.n_ctx = contextSize
        cp.n_batch = UInt32(Self.batchSize)
        cp.n_threads = threads
        cp.n_threads_batch = threads
        guard let c = llama_init_from_model(m, cp) else {
            llama_model_free(m)
            throw EngineError.contextFailed
        }
        model = m
        ctx = c
        vocab = llama_model_get_vocab(m)
    }

    func unload() {
        releaseScratch()
        if let ctx { llama_free(ctx) }
        if let model { llama_model_free(model) }
        ctx = nil
        model = nil
        vocab = nil
        snapshots = [:]
    }

    /// Decodes `text` from an empty context and keeps the resulting state under `key`. Idempotent.
    func preparePrefix(_ key: String, text: String) throws {
        guard snapshots[key] == nil else { return }
        guard let ctx else { throw EngineError.notLoaded }
        llama_memory_clear(llama_get_memory(ctx), true)
        try decode(try tokenize(text), in: ctx)
        let size = llama_state_seq_get_size(ctx, 0)
        var buf = [UInt8](repeating: 0, count: size)
        let written = buf.withUnsafeMutableBufferPointer { llama_state_seq_get_data(ctx, $0.baseAddress, size, 0) }
        snapshots[key] = Array(buf.prefix(written))
    }

    /// Restores the `prefixKey` snapshot, appends `suffix`, and generates. `temperature` 0 = greedy (routing must be
    /// deterministic); > 0 = top-k/top-p sampling for spoken replies — greedy said the very same sentence 4 times in a
    /// row ("I don't know because I don't have access to your location data", owner 2026-11-13).
    func generate(prefixKey: String, suffix: String, grammar: String?, maxTokens: Int, temperature: Float = 0,
                  stop: (@Sendable (String) -> Bool)? = nil) throws -> Result {
        guard let ctx, vocab != nil, let snap = snapshots[prefixKey] else { throw EngineError.notLoaded }
        let start = ContinuousClock.now
        llama_memory_clear(llama_get_memory(ctx), true)
        _ = snap.withUnsafeBufferPointer { llama_state_seq_set_data(ctx, $0.baseAddress, snap.count, 0) }
        let promptTokens = try tokenize(suffix)
        try decode(promptTokens, in: ctx)

        let (bytes, generated) = try sampleLoop(ctx, grammar: grammar, maxTokens: maxTokens, temperature: temperature,
                                                stop: stop)
        let ms = start.duration(to: .now)
        return Result(text: String(decoding: bytes, as: UTF8.self), promptTokens: promptTokens.count,
                      generatedTokens: generated,
                      milliseconds: Int(ms.components.seconds * 1000 + ms.components.attoseconds / 1_000_000_000_000_000))
    }

    /// One long prompt on the scratch context (no prefix snapshot): research reads pages of ~1.5k tokens each.
    /// Throws `promptTooLong` instead of letting llama.cpp abort when prompt + output would not fit.
    func complete(_ prompt: String, grammar: String?, maxTokens: Int, contextSize: UInt32 = 8192,
                  temperature: Float = 0) throws -> Result {
        guard let model else { throw EngineError.notLoaded }
        if scratch == nil || scratchSize < contextSize {
            releaseScratch()
            var cp = llama_context_default_params()
            cp.n_ctx = contextSize
            cp.n_batch = UInt32(Self.batchSize)
            cp.n_threads = 4
            cp.n_threads_batch = 4
            guard let c = llama_init_from_model(model, cp) else { throw EngineError.contextFailed }
            scratch = c
            scratchSize = contextSize
        }
        guard let scratch else { throw EngineError.contextFailed }
        let start = ContinuousClock.now
        llama_memory_clear(llama_get_memory(scratch), true)
        let tokens = try tokenize(prompt)
        guard tokens.count + maxTokens < Int(scratchSize) else { throw EngineError.promptTooLong }
        try decode(tokens, in: scratch)
        let (bytes, generated) = try sampleLoop(scratch, grammar: grammar, maxTokens: maxTokens,
                                                temperature: temperature, stop: nil)
        let ms = start.duration(to: .now)
        return Result(text: String(decoding: bytes, as: UTF8.self), promptTokens: tokens.count,
                      generatedTokens: generated,
                      milliseconds: Int(ms.components.seconds * 1000 + ms.components.attoseconds / 1_000_000_000_000_000))
    }

    /// Token count of `text` (research sizes page chunks to fit the scratch context).
    func tokenCount(_ text: String) throws -> Int { try tokenize(text).count }

    func releaseScratch() {
        if let scratch { llama_free(scratch) }
        scratch = nil
        scratchSize = 0
    }

    private func sampleLoop(_ ctx: OpaquePointer, grammar: String?, maxTokens: Int, temperature: Float,
                            stop: (@Sendable (String) -> Bool)?) throws -> ([UInt8], Int) {
        guard let vocab else { throw EngineError.notLoaded }
        let grammarSampler = grammar.flatMap { llama_sampler_init_grammar(vocab, $0, "root") }
        defer { if let grammarSampler { llama_sampler_free(grammarSampler) } }
        let nVocab = Int(llama_vocab_n_tokens(vocab))

        var bytes: [UInt8] = []
        var generated = 0
        while generated < maxTokens {
            if Task.isCancelled { break }  // stale speculation: the user kept talking
            guard let logits = llama_get_logits_ith(ctx, -1) else { throw EngineError.decodeFailed }
            let tok = temperature > 0 && grammarSampler == nil
                ? Self.sample(logits: logits, nVocab: nVocab, temperature: temperature)
                : Self.pick(logits: logits, nVocab: nVocab, grammar: grammarSampler)
            if let grammarSampler { llama_sampler_accept(grammarSampler, tok) }
            if llama_vocab_is_eog(vocab, tok) { break }
            bytes += piece(tok)
            generated += 1
            if let stop, stop(String(decoding: bytes, as: UTF8.self)) { break }
            try decode([tok], in: ctx)
        }
        return (bytes, generated)
    }

    // MARK: - Low level

    /// Greedy pick with a lazy grammar check (what llama.cpp's own server does): take the argmax, ask the grammar
    /// about that ONE token, and only constrain the full ~248k-token vocabulary when it is rejected.
    /// Applying the grammar to the whole vocabulary every step made routing ~2x slower (576 vs ~300 ms p50).
    private static func pick(logits: UnsafeMutablePointer<Float>, nVocab: Int,
                             grammar: UnsafeMutablePointer<llama_sampler>?) -> llama_token {
        var best = 0
        for i in 1..<nVocab where logits[i] > logits[best] { best = i }
        guard let grammar else { return llama_token(best) }
        var single = llama_token_data(id: llama_token(best), logit: logits[best], p: 0)
        let accepted = withUnsafeMutablePointer(to: &single) { ptr -> Bool in
            var arr = llama_token_data_array(data: ptr, size: 1, selected: -1, sorted: false)
            llama_sampler_apply(grammar, &arr)
            return ptr.pointee.logit.isFinite
        }
        if accepted { return llama_token(best) }
        var all = (0..<nVocab).map { llama_token_data(id: llama_token($0), logit: logits[$0], p: 0) }
        all.withUnsafeMutableBufferPointer { buf in
            var arr = llama_token_data_array(data: buf.baseAddress, size: buf.count, selected: -1, sorted: false)
            llama_sampler_apply(grammar, &arr)
        }
        return all.max { $0.logit < $1.logit }?.id ?? llama_token(best)
    }

    /// Top-k 40, then top-p 0.9 at `temperature` — varied wording while staying on the likely words.
    private static func sample(logits: UnsafeMutablePointer<Float>, nVocab: Int, temperature: Float) -> llama_token {
        let k = 40
        var top: [(id: Int, logit: Float)] = []
        top.reserveCapacity(k + 1)
        var floor = -Float.infinity
        for i in 0..<nVocab where logits[i] > floor || top.count < k {
            let item = (id: i, logit: logits[i])
            let at = top.firstIndex { $0.logit < item.logit } ?? top.count
            top.insert(item, at: at)
            if top.count > k { top.removeLast() }
            if top.count == k { floor = top[k - 1].logit }
        }
        let maxLogit = top[0].logit
        let weights = top.map { exp(($0.logit - maxLogit) / temperature) }
        let total = weights.reduce(0, +)
        var kept: [(id: Int, w: Float)] = []
        var mass: Float = 0
        for (t, w) in zip(top, weights) {
            kept.append((t.id, w))
            mass += w / total
            if mass >= 0.9 { break }
        }
        var r = Float.random(in: 0..<kept.reduce(0) { $0 + $1.w })
        for c in kept {
            r -= c.w
            if r <= 0 { return llama_token(c.id) }
        }
        return llama_token(kept[0].id)
    }

    private func tokenize(_ text: String) throws -> [llama_token] {
        guard let vocab else { throw EngineError.notLoaded }
        let utf8 = Array(text.utf8CString)
        var tokens = [llama_token](repeating: 0, count: utf8.count + 16)
        let n = llama_tokenize(vocab, utf8, Int32(utf8.count - 1), &tokens, Int32(tokens.count), false, true)
        guard n >= 0 else { throw EngineError.tokenizeFailed }
        return Array(tokens.prefix(Int(n)))
    }

    /// Decodes in slices of at most `batchSize` tokens: llama.cpp aborts the whole process (GGML_ASSERT n_tokens ≤
    /// n_batch) on a longer batch — the router prompt passed 1024 tokens when computer-use tools were added.
    private func decode(_ tokens: [llama_token], in ctx: OpaquePointer) throws {
        var start = 0
        while start < tokens.count {
            var slice = Array(tokens[start..<min(start + Self.batchSize, tokens.count)])
            let rc = slice.withUnsafeMutableBufferPointer { buf in
                llama_decode(ctx, llama_batch_get_one(buf.baseAddress, Int32(buf.count)))
            }
            guard rc == 0 else { throw EngineError.decodeFailed }
            start += slice.count
        }
    }

    private func piece(_ token: llama_token) -> [UInt8] {
        guard let vocab else { return [] }
        var buf = [CChar](repeating: 0, count: 64)
        let n = llama_token_to_piece(vocab, token, &buf, Int32(buf.count), 0, false)
        guard n > 0 else { return [] }
        return buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }
    }
}
