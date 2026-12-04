import Foundation

/// The team's voices (owner 2026-11-19, with the team's consent): one fingerprint per person — the mean diarizer
/// embedding of their own single-speaker voice notes in the team's group — so a dialogue says "Botir: …" instead of
/// "Spiker 1: …". Made and kept only on this Mac (Application
/// Support/Aethera/voiceprints.json): never in the repo, never sent to the CRM or anywhere else.
struct VoicePrints: Codable, Sendable, Equatable {
    /// Name → unit-length fingerprint.
    var people: [String: [Float]]

    /// A voice is named only when it is at least this close to one person's print… Measured 2026-11-19 on 170 team voice
    /// notes (half built the prints, half tested): same person median 0.83, another person never above 0.57; at
    /// 0.60 / 0.10 → 77 of 84 named right, 0 wrong, 7 left unnamed. On recorded calls the caller scored 0.76–0.82, the
    /// other side ≤ 0.30.
    nonisolated static let sure: Float = 0.60
    /// …and this much closer to that person than to anyone else; otherwise it stays "Spiker N".
    nonisolated static let margin: Float = 0.10

    nonisolated static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera", isDirectory: true).appendingPathComponent("voiceprints.json")
    }

    nonisolated static func load(from url: URL = url) -> VoicePrints? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(VoicePrints.self, from: data)
    }

    /// Whose voice `embedding` is, or nil when no one is close enough or two people are nearly as close.
    nonisolated func name(for embedding: [Float]) -> String? {
        let scores = people.map { (name: $0.key, score: Self.cosine($0.value, embedding)) }.sorted { $0.score > $1.score }
        guard let best = scores.first, best.score >= Self.sure else { return nil }
        let runnerUp = scores.count > 1 ? scores[1].score : -1
        return best.score - runnerUp >= Self.margin ? best.name : nil
    }

    nonisolated static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in a.indices {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        return na > 0 && nb > 0 ? dot / (na.squareRoot() * nb.squareRoot()) : -1
    }

    /// One speaker's fingerprint in a recording: the mean of their turns' embeddings, longer turns counting more.
    nonisolated static func centroid(_ turns: [SpeakerTurn]) -> [Float]? {
        let own = turns.filter { !$0.embedding.isEmpty }
        guard let dim = own.first?.embedding.count else { return nil }
        var sum = [Float](repeating: 0, count: dim)
        for turn in own where turn.embedding.count == dim {
            let length = turn.embedding.reduce(0) { $0 + $1 * $1 }.squareRoot()
            guard length > 0 else { continue }
            let weight = Float(max(turn.end - turn.start, 0)) / length
            for k in sum.indices { sum[k] += turn.embedding[k] * weight }
        }
        let norm = sum.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return norm > 0 ? sum.map { $0 / norm } : nil
    }
}
