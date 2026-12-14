import Foundation

/// Text → the model's phoneme ids and stress, per language: tiny-voca's English and Russian graphs take the same
/// inputs, their phonemes differ. Used from the synth's queue only.
protocol TinyVocaFront: AnyObject {
    /// The pieces read with one model call each (a piece over the token limit is cut further by `shorter`).
    func pieces(_ text: String) -> [String]
    /// Phonemes of one piece; nil when there is nothing in it to pronounce (another script, only signs).
    func phonemize(_ piece: String) throws -> Phonemized?
    /// A piece over the token limit in smaller parts; empty when it can't be cut.
    func shorter(_ piece: String) -> [String]
}

/// English: the Swift dizione port, one piece per sentence with its final mark ensured (tiny_voca/infer.py).
final class TinyVocaEnglishFront: TinyVocaFront {
    let phonemizer: DizionePhonemizer
    init(directory: URL) throws {
        phonemizer = try DizionePhonemizer(directory: directory.appendingPathComponent("phonemizer", isDirectory: true))
    }
    func pieces(_ text: String) -> [String] { [TinyVocaSynth.finished(text)] }
    func phonemize(_ piece: String) throws -> Phonemized? {
        do { return try phonemizer.phonemize(piece) } catch DizioneError.nothingToPronounce { return nil }
    }
    func shorter(_ piece: String) -> [String] { TinyVocaSynth.shorter(piece) }
}

/// Russian: tiny-voca-ru's own frontend, ported to Swift (Aethera/Speech/RussianFrontend) — its sentences in the
/// order its synthesize() reads them, stress from the dictionary and accent.onnx ("lite", no homograph model).
final class TinyVocaRussianFront: TinyVocaFront {
    let frontend: RussianFrontend
    init(directory: URL) throws {
        frontend = try RussianFrontend(directory: directory.appendingPathComponent("frontend", isDirectory: true))
    }
    func pieces(_ text: String) -> [String] { frontend.sentences(text) }
    func phonemize(_ piece: String) throws -> Phonemized? {
        do { return try frontend.phonemize(piece) }
        catch DizioneError.nothingToPronounce { return nil }
        catch RussianFrontendError.emptyText { return nil }
    }
    func shorter(_ piece: String) -> [String] { frontend.splitClause(piece) }
}

/// English neural voice: tiny-voca (n4ze3m/tiny-voca, Apache-2.0, 4.5 M params, 24 kHz mono, voices F2 and M2).
/// The same graph speaks Russian as tiny-voca-ru (egnch/tiny-voca-ru, Apache-2.0, trained on CC BY 4.0 data;
/// voices F and M share the ids 0 and 1) with the Russian front.
/// Text → phoneme ids + stress with the Swift dizione port → one ONNX Runtime call (CPU) per sentence → PCM.
/// Files: Aethera.app/Contents/Resources/tiny-voca (scripts/install-tiny-voca.sh → models/tiny-voca, copied by
/// scripts/build.sh). `finished` and `shorter` are adapted from tiny-voca's src/tiny_voca/infer.py (Apache-2.0,
/// Copyright (c) 2026 Muhammed Nazeem).
final class TinyVocaSynth: @unchecked Sendable {
    enum Voice: Int64, CaseIterable, Sendable {
        case f2 = 0, m2 = 1
        var id: String { self == .m2 ? "tinyvoca:m2" : "tinyvoca:f2" }
    }

    static let sampleRate = 24_000.0
    /// The model takes up to 512 tokens; tiny-voca's own reader keeps 12 in reserve.
    static let tokenLimit = 500
    static let peak: Float = 0.99

    private let api: UnsafePointer<OrtApi>
    private var env: OpaquePointer?
    private var session: OpaquePointer?
    private var memoryInfo: OpaquePointer?
    private let front: TinyVocaFront
    /// Front and ONNX session are used from this queue only (the phonemizers keep per-text state).
    private let queue = DispatchQueue(label: "uz.aethera.tinyvoca", qos: .userInitiated)

    enum Failure: Error { case ort(String) }

    /// The bundled voice, when its files are all there (checked once: the app's resources don't change while it runs).
    static let bundledDirectory: URL? = {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("tiny-voca", isDirectory: true) else { return nil }
        return isComplete(dir) ? dir : nil
    }()

    static func isComplete(_ dir: URL) -> Bool {
        ["model.onnx", "phonemizer/lexicon.tsv", "phonemizer/align.json", "phonemizer/g2p.bin", "phonemizer/g2p.index.json",
         "phonemizer/g2p.json", "phonemizer/homographs.json", "phonemizer/tables/exceptions.txt"]
            .allSatisfy { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    /// The bundled Russian voice (model.onnx, model.json, frontend/), when its files are all there.
    static let bundledRussianDirectory: URL? = {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("tiny-voca-ru", isDirectory: true) else { return nil }
        return isCompleteRussian(dir) ? dir : nil
    }()

    static func isCompleteRussian(_ dir: URL) -> Bool {
        ["model.onnx", "model.json", "frontend/stress.txt.gz", "frontend/accent.onnx"]
            .allSatisfy { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    /// The Russian voice from its folder.
    static func russian(directory: URL, threads: Int32 = 4) throws -> TinyVocaSynth {
        try TinyVocaSynth(model: directory.appendingPathComponent("model.onnx"),
                          front: TinyVocaRussianFront(directory: directory), threads: threads)
    }

    /// The English voice from its folder (model.onnx + phonemizer/).
    convenience init(directory: URL, threads: Int32 = 4) throws {
        try self.init(model: directory.appendingPathComponent("model.onnx"),
                      front: TinyVocaEnglishFront(directory: directory), threads: threads)
    }

    init(model modelURL: URL, front: TinyVocaFront, threads: Int32 = 4) throws {
        guard let base = OrtGetApiBase(), let api = base.pointee.GetApi(UInt32(ORT_API_VERSION)) else {
            throw Failure.ort("onnxruntime API \(ORT_API_VERSION) unavailable")
        }
        self.api = api
        self.front = front
        try check(api.pointee.CreateEnv(ORT_LOGGING_LEVEL_WARNING, "aethera-tinyvoca", &env))
        var opts: OpaquePointer?
        try check(api.pointee.CreateSessionOptions(&opts))
        defer { api.pointee.ReleaseSessionOptions(opts) }
        try check(api.pointee.SetIntraOpNumThreads(opts, threads))
        try check(api.pointee.SetInterOpNumThreads(opts, 1))
        try check(api.pointee.SetSessionExecutionMode(opts, ORT_SEQUENTIAL))
        try check(api.pointee.SetSessionGraphOptimizationLevel(opts, ORT_ENABLE_ALL))
        let model = modelURL.path
        try model.withCString { try check(api.pointee.CreateSession(env, $0, opts, &session)) }
        try check(api.pointee.CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &memoryInfo))
    }

    deinit {
        if let memoryInfo { api.pointee.ReleaseMemoryInfo(memoryInfo) }
        if let session { api.pointee.ReleaseSession(session) }
        if let env { api.pointee.ReleaseEnv(env) }
    }

    /// PCM (24 kHz) for one sentence, off the main thread. `speed` 1.0 = the model's own pace, larger is faster.
    /// Text with nothing English to read (another script, only signs) gives no samples.
    func synthesize(_ text: String, voice: Voice, speed: Float = 1.0) async -> [Float] {
        await withCheckedContinuation { cont in
            queue.async { [self] in
                do {
                    cont.resume(returning: try render(text, voice: voice, speed: speed))
                } catch {
                    Log.app.error("tiny-voca: \(String(describing: error), privacy: .public)")
                    cont.resume(returning: [])
                }
            }
        }
    }

    /// Synchronous rendering (call on `queue` or from a self-test thread that owns this instance).
    func render(_ text: String, voice: Voice, speed: Float = 1.0) throws -> [Float] {
        var out: [Float] = []
        for piece in front.pieces(text) { try read(piece, voice: voice, speed: speed, into: &out) }
        let loudest = out.reduce(Float(0)) { max($0, abs($1)) }
        if loudest > Self.peak { out = out.map { $0 * (Self.peak / loudest) } }
        return out
    }

    private func read(_ piece: String, voice: Voice, speed: Float, into out: inout [Float]) throws {
        guard let phones = try front.phonemize(piece) else { return }
        if phones.ids.count <= Self.tokenLimit {
            out += try run(phones, voice: voice, speed: speed)
            return
        }
        let parts = front.shorter(piece)
        if parts.isEmpty { return }   // one "word" longer than the model takes: skipped, not spoken in half
        for part in parts { try read(part, voice: voice, speed: speed, into: &out) }
    }

    private func run(_ phones: Phonemized, voice: Voice, speed: Float) throws -> [Float] {
        var tokens = phones.ids.map(Int64.init), stress = phones.stress.map(Int64.init)
        var voiceID = [voice.rawValue]
        var speedValue = [speed], pitchShift: [Float] = [0], pitchRange: [Float] = [1]
        var inputs: [OpaquePointer?] = []
        defer { inputs.forEach { api.pointee.ReleaseValue($0) } }
        func tensor<T>(_ data: inout [T], _ shape: [Int64], _ type: ONNXTensorElementDataType) throws {
            var shape = shape
            var value: OpaquePointer?
            try data.withUnsafeMutableBytes { buf in
                try check(api.pointee.CreateTensorWithDataAsOrtValue(memoryInfo, buf.baseAddress, buf.count, &shape,
                                                                      shape.count, type, &value))
            }
            inputs.append(value)
        }
        let n = Int64(tokens.count)
        try tensor(&tokens, [1, n], ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64)
        try tensor(&stress, [1, n], ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64)
        try tensor(&voiceID, [1], ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64)
        try tensor(&speedValue, [1], ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT)
        try tensor(&pitchShift, [1], ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT)
        try tensor(&pitchRange, [1], ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT)
        let inNames: [UnsafeMutablePointer<CChar>] = ["tokens", "stress", "voice", "speed", "pitch_shift", "pitch_range"]
            .map { (name: String) in strdup(name)! }
        let outNames: [UnsafeMutablePointer<CChar>] = [strdup("audio")!]
        defer { (inNames + outNames).forEach { free($0) } }
        var inPointers: [UnsafePointer<CChar>?] = inNames.map { UnsafePointer($0) }
        var outPointers: [UnsafePointer<CChar>?] = outNames.map { UnsafePointer($0) }
        var output: OpaquePointer?
        try check(api.pointee.Run(session, nil, &inPointers, &inputs, inputs.count, &outPointers, 1, &output))
        defer { api.pointee.ReleaseValue(output) }
        var info: OpaquePointer?
        try check(api.pointee.GetTensorTypeAndShape(output, &info))
        defer { api.pointee.ReleaseTensorTypeAndShapeInfo(info) }
        var count = 0
        try check(api.pointee.GetTensorShapeElementCount(info, &count))
        var data: UnsafeMutableRawPointer?
        try check(api.pointee.GetTensorMutableData(output, &data))
        guard let data, count > 0 else { return [] }
        let samples = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count))
        guard samples.allSatisfy(\.isFinite) else { throw Failure.ort("non-finite audio") }
        return samples
    }

    private func check(_ status: OpaquePointer?) throws {
        guard let status else { return }
        let message = api.pointee.GetErrorMessage(status).map { String(cString: $0) } ?? "onnxruntime error"
        api.pointee.ReleaseStatus(status)
        throw Failure.ort(message)
    }

    // MARK: - text (tiny_voca/infer.py)

    private static let space = PyRegex.make("[\\s\u{FEFF}]+")
    private static let textEnd = PyRegex.make("[\\s\u{FEFF}]+$")
    private static let clauseEnd = PyRegex.make("(?<=[,;:—])\\s+")
    private static let closing = Set("\"'”’)]»".unicodeScalars)

    /// `text` with a full stop added when it ends without a mark (without one the audio breaks off).
    static func finished(_ text: String) -> String {
        let body = textEnd.sub(text, template: "")
        if body.isEmpty { return text }
        let last = space.split(body).last ?? ""
        let marked: Bool
        if last.unicodeScalars.contains(where: Py.isAlnumChar) {
            let stripped = Py.strip(last, closing, left: false)
            marked = ".!?…,;:".unicodeScalars.contains { stripped.unicodeScalars.last == $0 }
        } else {
            marked = last.unicodeScalars.contains { ".!?…".unicodeScalars.contains($0) } || [",", ";", ":"].contains(last)
        }
        return marked ? text : body + "."
    }

    /// Smaller pieces: after commas and the like if there are any, else two halves between words.
    static func shorter(_ text: String) -> [String] {
        let pieces = clauseEnd.split(text)
        if pieces.count > 1 { return pieces }
        let words = text.components(separatedBy: " ")
        if words.count < 2 { return [] }
        let half = (words.count + 1) / 2
        return [words[..<half].joined(separator: " "), words[half...].joined(separator: " ")]
    }
}
