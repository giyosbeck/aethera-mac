import Accelerate
import Foundation
import llama

/// Memory M3: text → a meaning vector (Qwen3-Embedding-0.6B, Apache-2.0, in llama.cpp on Metal), so "where did I
/// leave the car?" finds "the car is parked on level 2" with no shared words, in English and Russian. Loaded while
/// Aethera is in use and freed after a quiet spell (~640 MB).
actor Embedder {
    enum Failure: Error { case notLoaded, tokenize, decode }

    static let shared = Embedder()
    static let maxTokens = 480
    /// Qwen3-Embedding wants an instruction on the query side only.
    static let queryPrefix = "Instruct: Given something the user says, find what they told their assistant before\nQuery: "

    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    private var lastUse = Date.distantPast

    var isLoaded: Bool { ctx != nil }
    static var available: Bool { FileManager.default.fileExists(atPath: ModelPaths.embedding.path) }

    func load() throws {
        guard ctx == nil else { return }
        guard Self.available else { throw Failure.notLoaded }
        llama_backend_init()
        var mp = llama_model_default_params()
        mp.n_gpu_layers = 99
        guard let m = llama_model_load_from_file(ModelPaths.embedding.path, mp) else { throw Failure.notLoaded }
        var cp = llama_context_default_params()
        cp.n_ctx = 512
        cp.n_batch = 512
        cp.n_ubatch = 512  // the whole text in one micro-batch: last-token pooling needs it
        cp.embeddings = true
        cp.pooling_type = LLAMA_POOLING_TYPE_LAST
        cp.n_threads = 2
        cp.n_threads_batch = 2
        guard let c = llama_init_from_model(m, cp) else {
            llama_model_free(m)
            throw Failure.notLoaded
        }
        model = m
        ctx = c
        vocab = llama_model_get_vocab(m)
        lastUse = .now
    }

    func unload() {
        if let ctx { llama_free(ctx) }
        if let model { llama_model_free(model) }
        ctx = nil
        model = nil
        vocab = nil
    }

    /// Frees the model when it hasn't been used for `idle` seconds (called from Aethera's idle timer).
    func unloadIfIdle(_ idle: TimeInterval = 300) {
        if ctx != nil, Date.now.timeIntervalSince(lastUse) > idle { unload() }
    }

    /// A unit-length vector (cosine = dot product).
    func embed(_ text: String, query: Bool = false) throws -> [Float] {
        try load()
        guard let ctx, let vocab, let model else { throw Failure.notLoaded }
        lastUse = .now
        let input = Array(((query ? Self.queryPrefix : "") + text).utf8CString)
        var tokens = [llama_token](repeating: 0, count: input.count + 8)
        let n = llama_tokenize(vocab, input, Int32(input.count - 1), &tokens, Int32(tokens.count), true, true)
        guard n > 0 else { throw Failure.tokenize }
        var used = Array(tokens.prefix(min(Int(n), Self.maxTokens)))
        llama_memory_clear(llama_get_memory(ctx), true)
        let rc = used.withUnsafeMutableBufferPointer { llama_decode(ctx, llama_batch_get_one($0.baseAddress, Int32($0.count))) }
        guard rc == 0, let out = llama_get_embeddings_seq(ctx, 0) else { throw Failure.decode }
        let dim = Int(llama_model_n_embd(model))
        return Self.normalized(Array(UnsafeBufferPointer(start: out, count: dim)))
    }

    static func normalized(_ v: [Float]) -> [Float] {
        var norm: Float = 0
        vDSP_svesq(v, 1, &norm, vDSP_Length(v.count))
        guard norm > 0 else { return v }
        var scale = 1 / norm.squareRoot()
        var out = [Float](repeating: 0, count: v.count)
        vDSP_vsmul(v, 1, &scale, &out, 1, vDSP_Length(v.count))
        return out
    }

    static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        vDSP_dotpr(a, 1, b, 1, &dot, vDSP_Length(a.count))
        return dot
    }
}
