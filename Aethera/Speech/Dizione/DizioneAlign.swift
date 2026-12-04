// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/align.py (run-time part; training stays in Python).
import Foundation

/// Which letters spell which phoneme: every phoneme gets a run of 0–4 letters, in order, so the runs spell the
/// word ("thought" TH AO T → th|ough|t). The (phoneme, letters) log-probabilities come from align.json.
struct DizioneAligner: Sendable {
    static let maxRun = 4
    static let unseen = -14.0
    let table: [String: [String: Double]]

    /// ARPABET symbol without its stress digit.
    static func base(_ symbol: String) -> String {
        var s = Substring(symbol)
        while let last = s.last, "012".contains(last) { s = s.dropLast() }
        return String(s)
    }

    func score(_ phone: String, _ run: String) -> Double {
        if let value = table[phone]?[run] { return value }
        return Self.unseen - 2.0 * Double(abs(run.pyLen - 1))
    }

    /// One run of letters per phoneme, or nil when the word is too long for the pronunciation ("dept").
    func align(_ word: String, _ phones: [String]) -> [String]? {
        let phones = phones.map(Self.base)
        let letters = Array(word.unicodeScalars)
        let n = letters.count, count = phones.count
        guard count > 0, n <= Self.maxRun * count else { return nil }
        func run(_ a: Int, _ b: Int) -> String { String(String.UnicodeScalarView(letters[a..<b])) }
        let low = -1e18
        var best = [[Double]](repeating: [Double](repeating: low, count: n + 1), count: count + 1)
        var step = [[Int]](repeating: [Int](repeating: 0, count: n + 1), count: count + 1)
        best[0][0] = 0.0
        for j in 1...count {
            let phone = phones[j - 1]
            for i in 0...n {
                for k in 0...min(Self.maxRun, i) where best[j - 1][i - k] > low {
                    let value = best[j - 1][i - k] + score(phone, run(i - k, i))
                    if value > best[j][i] {
                        best[j][i] = value
                        step[j][i] = k
                    }
                }
            }
        }
        guard best[count][n] > low else { return nil }
        var runs: [String] = []
        var i = n
        for j in stride(from: count, to: 0, by: -1) {
            let k = step[j][i]
            runs.append(run(i - k, i))
            i -= k
        }
        return runs.reversed()
    }
}
