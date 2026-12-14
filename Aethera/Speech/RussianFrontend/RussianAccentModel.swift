// Adapted from tiny-voca-ru (https://github.com/yilbegan/tiny-voca-ru @ ce5da76), Apache License 2.0 —
// tiny-voca-ru by Evgeniy Chetvertkov (its LICENSE/NOTICE carry no separate copyright line), based on tiny-voca,
// Copyright 2026 Muhammed Nazeem — src/tiny_voca_ru/frontend/stress.py (`accent_input_ids`, `stress_from_logits`,
// `_predict`). The model, accent.onnx, is ruaccent's nn_accent/model.onnx (https://github.com/Den4ikAI/ruaccent,
// MIT License, Copyright 2026 Denis Petrov — models/tiny-voca-ru/frontend/LICENSE-ruaccent).
import Foundation

/// Stress for a word the dictionary does not know: ruaccent's character model (accent.onnx) on ONNX Runtime,
/// one thread, as Python runs it. Not thread-safe: one caller (TinyVocaSynth's queue).
final class RuAccentModel: @unchecked Sendable {
    /// ruaccent's character vocabulary in id order.
    static let vocab: [String] = ["[pad]", "[unk]", "[bos]", "[eos]", "'", "-", ".", "?", "`", "c", "e", "\u{301}"]
        + "абвгдежзийклмнопрстуфхцчшщъыьэюяё".unicodeScalars.map { String($0) }
    static let ids: [Unicode.Scalar: Int64] = Dictionary(uniqueKeysWithValues:
        vocab.enumerated().filter { $0.element.unicodeScalars.count == 1 }.map { ($0.element.unicodeScalars.first!, Int64($0.offset)) })
    /// max_position_embeddings (60) minus [bos] and [eos].
    static let maxLetters = 58
    static let vowels = Set("аеёиоуыэюя".unicodeScalars)
    /// Python caches every word for the life of the process; a long-running app keeps the last few thousand.
    static let cacheLimit = 4096

    enum Failure: Error { case ort(String) }

    /// The embedded onnxruntime's version ("1.28.2"): the parity fixture must come from the same minor version.
    static var runtimeVersion: String {
        guard let base = OrtGetApiBase(), let version = base.pointee.GetVersionString() else { return "" }
        return String(cString: version)
    }

    private let api: UnsafePointer<OrtApi>
    private var env: OpaquePointer?
    private var session: OpaquePointer?
    private var memoryInfo: OpaquePointer?
    private var cache: [String: String?] = [:]

    init(url: URL) throws {
        guard let base = OrtGetApiBase(), let api = base.pointee.GetApi(UInt32(ORT_API_VERSION)) else {
            throw Failure.ort("onnxruntime API \(ORT_API_VERSION) unavailable")
        }
        self.api = api
        try check(api.pointee.CreateEnv(ORT_LOGGING_LEVEL_WARNING, "aethera-ru-accent", &env))
        var opts: OpaquePointer?
        try check(api.pointee.CreateSessionOptions(&opts))
        defer { api.pointee.ReleaseSessionOptions(opts) }
        try check(api.pointee.SetIntraOpNumThreads(opts, 1))
        try check(api.pointee.SetInterOpNumThreads(opts, 1))
        try check(api.pointee.SetSessionExecutionMode(opts, ORT_SEQUENTIAL))
        try check(api.pointee.SetSessionGraphOptimizationLevel(opts, ORT_ENABLE_ALL))
        try url.path.withCString { try check(api.pointee.CreateSession(env, $0, opts, &session)) }
        try check(api.pointee.CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &memoryInfo))
    }

    deinit {
        if let memoryInfo { api.pointee.ReleaseMemoryInfo(memoryInfo) }
        if let session { api.pointee.ReleaseSession(session) }
        if let env { api.pointee.ReleaseEnv(env) }
    }

    /// `accent_input_ids`: [bos] + one id per letter ([unk] = 1 for anything else) + [eos].
    static func inputIDs(_ word: String) -> [Int64] {
        [2] + RuText.lower(word).unicodeScalars.map { ids[$0] ?? 1 } + [3]
    }

    /// `stress_from_logits`: "+" before the vowel most likely to carry primary stress (class 1), Python's
    /// arithmetic: p = 1 / sum(exp(x - row[1])) in doubles, summed the way CPython's sum() does it, first max wins.
    static func stressFromLogits(_ word: String, _ logits: [[Float]]) -> String {
        var best: Int?
        var bestP = -1.0
        for (i, c) in RuText.lower(word).unicodeScalars.enumerated() where vowels.contains(c) {
            let row = logits[i + 1].map(Double.init)
            let p = 1.0 / pythonSum(row.map { exp($0 - row[1]) })
            if p > bestP { best = i; bestP = p }
        }
        guard let best else { return word }
        return word.py(nil, best) + "+" + word.py(best)
    }

    /// CPython 3.12+ `sum()` of floats from the int 0: Neumaier-compensated.
    static func pythonSum(_ xs: [Double]) -> Double {
        guard var f = xs.first else { return 0 }
        var c = 0.0
        for x in xs.dropFirst() {
            let t = f + x
            c += abs(f) >= abs(x) ? (f - t) + x : (x - t) + f
            f = t
        }
        if c != 0 && c.isFinite { f += c }
        return f
    }

    /// `_predict(word)`: nil for words over 58 letters or without a vowel; cached per word.
    func predict(_ word: String) throws -> String? {
        if let hit = cache[word] { return hit }
        let letters = word.unicodeScalars
        guard letters.count <= Self.maxLetters, letters.contains(where: { Self.vowels.contains($0) }) else {
            remember(word, nil)
            return nil
        }
        let result = Self.stressFromLogits(word, try logits(Self.inputIDs(word)))
        remember(word, result)
        return result
    }

    private func remember(_ word: String, _ value: String?) {
        if cache.count >= Self.cacheLimit { cache.removeAll(keepingCapacity: true) }
        cache[word] = .some(value)
    }

    /// One run: input_ids, attention_mask (ones) and token_type_ids (zeros), int64 [1, n] -> logits [1, n, classes].
    func logits(_ ids: [Int64]) throws -> [[Float]] {
        var inputIDs = ids, mask = [Int64](repeating: 1, count: ids.count), types = [Int64](repeating: 0, count: ids.count)
        var inputs: [OpaquePointer?] = []
        defer { inputs.forEach { api.pointee.ReleaseValue($0) } }
        func tensor(_ data: inout [Int64]) throws {
            var shape: [Int64] = [1, Int64(data.count)]
            var value: OpaquePointer?
            try data.withUnsafeMutableBytes { buf in
                try check(api.pointee.CreateTensorWithDataAsOrtValue(memoryInfo, buf.baseAddress, buf.count, &shape,
                                                                      shape.count, ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64,
                                                                      &value))
            }
            inputs.append(value)
        }
        try tensor(&inputIDs)
        try tensor(&mask)
        try tensor(&types)
        let inNames: [UnsafeMutablePointer<CChar>] = (["input_ids", "attention_mask", "token_type_ids"] as [String]).map { strdup($0)! }
        let outNames: [UnsafeMutablePointer<CChar>] = [strdup("logits")!]
        defer { (inNames + outNames).forEach { free($0) } }
        var inPointers: [UnsafePointer<CChar>?] = inNames.map { UnsafePointer($0) }
        var outPointers: [UnsafePointer<CChar>?] = outNames.map { UnsafePointer($0) }
        var output: OpaquePointer?
        try check(api.pointee.Run(session, nil, &inPointers, &inputs, inputs.count, &outPointers, 1, &output))
        defer { api.pointee.ReleaseValue(output) }
        var info: OpaquePointer?
        try check(api.pointee.GetTensorTypeAndShape(output, &info))
        defer { api.pointee.ReleaseTensorTypeAndShapeInfo(info) }
        var rank = 0
        try check(api.pointee.GetDimensionsCount(info, &rank))
        var dims = [Int64](repeating: 0, count: rank)
        try check(api.pointee.GetDimensions(info, &dims, rank))
        guard rank == 3, dims[0] == 1, dims[1] == Int64(ids.count), dims[2] > 1 else {
            throw Failure.ort("accent.onnx: logits shape \(dims)")
        }
        var data: UnsafeMutableRawPointer?
        try check(api.pointee.GetTensorMutableData(output, &data))
        guard let data else { throw Failure.ort("accent.onnx: no logits") }
        let classes = Int(dims[2])
        let values = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: ids.count * classes)
        return (0..<ids.count).map { Array(values[($0 * classes)..<(($0 + 1) * classes)]) }
    }

    private func check(_ status: OpaquePointer?) throws {
        guard let status else { return }
        let message = api.pointee.GetErrorMessage(status).map { String(cString: $0) } ?? "onnxruntime error"
        api.pointee.ReleaseStatus(status)
        throw Failure.ort(message)
    }
}
