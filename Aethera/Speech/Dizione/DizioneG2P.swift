// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/g2p.py.
import Accelerate
import Foundation

/// The unknown-word model: letters → CMUdict phonemes. Letter embeddings (each letter given `slots` positions),
/// residual convolutions, a bidirectional GRU and a CTC output read greedily — one forward pass per word, float32.
/// Weights: g2p.npz re-packed by bench/tinyvoca_pack_g2p.py as g2p.bin (raw little-endian float32) + g2p.index.json.
final class DizioneG2P: @unchecked Sendable {
    struct Tensor {
        let values: [Float]
        let shape: [Int]
    }

    let letters: [Unicode.Scalar: Int]
    let symbols: [String]
    let slots: Int
    let convs: Int
    let layers: Int
    private let w: [String: Tensor]

    init(directory: URL) throws {
        let settingsData = try Data(contentsOf: directory.appendingPathComponent("g2p.json"))
        let indexData = try Data(contentsOf: directory.appendingPathComponent("g2p.index.json"))
        guard let settings = try JSONSerialization.jsonObject(with: settingsData) as? [String: Any],
              let index = try JSONSerialization.jsonObject(with: indexData) as? [String: [String: Any]],
              let letterText = settings["letters"] as? String, let symbols = settings["symbols"] as? [String],
              let slots = settings["slots"] as? Int, let convs = settings["convs"] as? Int,
              let layers = settings["layers"] as? Int
        else { throw DizioneError.badData("g2p.json / g2p.index.json") }
        let raw = try Data(contentsOf: directory.appendingPathComponent("g2p.bin"))
        let floats: [Float] = raw.withUnsafeBytes { buf in
            (0..<(raw.count / 4)).map { Float(bitPattern: UInt32(littleEndian: buf.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) }
        }
        var w: [String: Tensor] = [:]
        for (name, info) in index {
            guard let offset = info["offset"] as? Int, let shape = info["shape"] as? [Int] else {
                throw DizioneError.badData("g2p.index.json \(name)")
            }
            let size = shape.reduce(1, *)
            guard offset >= 0, offset + size <= floats.count else { throw DizioneError.badData("g2p.bin too short for \(name)") }
            w[name] = Tensor(values: Array(floats[offset..<(offset + size)]), shape: shape)
        }
        self.w = w
        var map: [Unicode.Scalar: Int] = [:]
        for (i, c) in letterText.unicodeScalars.enumerated() { map[c] = i + 1 }
        letters = map
        self.symbols = symbols
        self.slots = slots
        self.convs = convs
        self.layers = layers
        // The conv blocks are not used by the shipped model (convs = 0) and are not ported: refuse a model that needs them.
        guard convs == 0 else { throw DizioneError.badData("g2p model with \(convs) conv blocks is not supported") }
        for layer in 0..<layers {
            for suffix in ["", "_reverse"] {
                for part in ["weight_ih", "weight_hh", "bias_ih", "bias_hh"] where w["gru__\(part)_l\(layer)\(suffix)"] == nil {
                    throw DizioneError.badData("g2p weight gru__\(part)_l\(layer)\(suffix) missing")
                }
            }
        }
        for name in ["embed__weight", "slot", "out__weight", "out__bias"] where w[name] == nil {
            throw DizioneError.badData("g2p weight \(name) missing")
        }
    }

    /// The word reduced to the letters the model knows (accents removed).
    func spellable(_ word: String) -> String {
        let plain = word.lowercased().decomposedStringWithCompatibilityMapping
        let kept = String(String.UnicodeScalarView(plain.unicodeScalars.filter { letters[$0] != nil }))
        return Py.strip(kept, ["'"])
    }

    /// y (rows × out) = x (rows × in) · Wᵀ + b, W stored (out × in) as in PyTorch.
    private func linear(_ x: [Float], rows: Int, _ weight: Tensor, _ bias: Tensor) -> [Float] {
        let out = weight.shape[0], inner = weight.shape[1]
        var y = [Float](repeating: 0, count: rows * out)
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(rows), Int32(out), Int32(inner),
                    1, x, Int32(inner), weight.values, Int32(inner), 0, &y, Int32(out))
        for r in 0..<rows { for o in 0..<out { y[r * out + o] += bias.values[o] } }   // product first, then the bias
        return y
    }

    private func gru(_ x: [Float], frames: Int, layer: Int, reverse: Bool) -> [Float] {
        let suffix = reverse ? "_reverse" : ""
        let wih = w["gru__weight_ih_l\(layer)\(suffix)"]!, whh = w["gru__weight_hh_l\(layer)\(suffix)"]!
        let bih = w["gru__bias_ih_l\(layer)\(suffix)"]!, bhh = w["gru__bias_hh_l\(layer)\(suffix)"]!
        let size = whh.shape[1]
        let inputs = linear(x, rows: frames, wih, bih)
        var state = [Float](repeating: 0, count: size)
        var out = [Float](repeating: 0, count: frames * size)
        var recurrent = [Float](repeating: 0, count: 3 * size)
        let order = reverse ? Array((0..<frames).reversed()) : Array(0..<frames)
        for t in order {
            cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(3 * size), Int32(size), 1, whh.values, Int32(size),
                        state, 1, 0, &recurrent, 1)
            for k in 0..<(3 * size) { recurrent[k] += bhh.values[k] }
            let base = t * 3 * size
            for k in 0..<size {
                let reset = 1 / (1 + expf(-(inputs[base + k] + recurrent[k])))
                let update = 1 / (1 + expf(-(inputs[base + size + k] + recurrent[size + k])))
                let candidate = tanhf(inputs[base + 2 * size + k] + reset * recurrent[2 * size + k])
                state[k] = (1 - update) * candidate + update * state[k]
            }
            for k in 0..<size { out[t * size + k] = state[k] }
        }
        return out
    }

    /// Logits (frames × symbols+1) for a spellable word.
    func logits(_ word: String) -> (values: [Float], frames: Int, width: Int) {
        let ids = word.unicodeScalars.map { letters[$0]! }
        let embed = w["embed__weight"]!, slot = w["slot"]!
        let width = embed.shape[1]
        let frames = ids.count * slots
        var x = [Float](repeating: 0, count: frames * width)
        for (i, id) in ids.enumerated() {
            for s in 0..<slots {
                for d in 0..<width {
                    x[(i * slots + s) * width + d] = embed.values[id * width + d] + slot.values[s * width + d]
                }
            }
        }
        var features = width
        for layer in 0..<layers {
            let forward = gru(x, frames: frames, layer: layer, reverse: false)
            let backward = gru(x, frames: frames, layer: layer, reverse: true)
            let size = forward.count / frames
            var joined = [Float](repeating: 0, count: frames * 2 * size)
            for t in 0..<frames {
                for k in 0..<size {
                    joined[t * 2 * size + k] = forward[t * size + k]
                    joined[t * 2 * size + size + k] = backward[t * size + k]
                }
            }
            x = joined
            features = 2 * size
        }
        _ = features
        let outW = w["out__weight"]!, outB = w["out__bias"]!
        return (linear(x, rows: frames, outW, outB), frames, outW.shape[0])
    }

    /// CMUdict symbols with stress digits for `word` (letters and apostrophes).
    func predict(_ word: String) -> [String] {
        let word = spellable(word)
        guard !word.isEmpty else { return [] }
        let (values, frames, width) = logits(word)
        var out: [String] = []
        var previous = 0
        for t in 0..<frames {
            var label = 0
            for j in 1..<width where values[t * width + j] > values[t * width + label] { label = j }
            if label != previous && label != 0 { out.append(symbols[label - 1]) }
            previous = label
        }
        return out
    }
}
