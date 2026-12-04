// Adapted from dizione (https://github.com/n4ze3m/dizione), Apache License 2.0,
// Copyright (c) 2026 Muhammed Nazeem — src/dizione/symbols.py.
import Foundation

/// One phone of the inventory with its lexical stress (0 none, 1 primary, 2 secondary).
struct Ph: Hashable, Sendable {
    var phone: String
    var stress: Int
    init(_ phone: String, _ stress: Int = 0) {
        self.phone = phone
        self.stress = stress
    }
}

typealias Phones = [Ph]

/// The phone inventory and the token sequence built from it. 59 phones of American English, 12 punctuation marks
/// and 5 special tokens; the order is append-only (tiny-voca's `vocab` in config.json is this list).
enum DizioneSymbols {
    static let pad = "<pad>", bos = "<bos>", eos = "<eos>", sp = "<sp>", unk = "<unk>"
    static let specials = [pad, bos, eos, sp, unk]
    static let punctuation = [",", ".", "?", "!", ";", ":", "\"", "'", "(", ")", "—", "…"]
    static let consonants = ["p", "b", "t", "d", "k", "ɡ", "f", "v", "θ", "ð", "s", "z", "ʃ", "ʒ", "h",
                             "m", "n", "ŋ", "l", "ɹ", "j", "w", "tʃ", "dʒ", "ɾ", "ʔ"]
    static let vowels = ["ə", "ɐ", "ɚ", "ᵻ", "ɪ", "i", "iː", "ɛ", "æ", "ʌ", "ɑː", "ɔ", "ɔː", "ʊ", "uː", "ɜː",
                         "eɪ", "aɪ", "ɔɪ", "oʊ", "aʊ", "iə", "oː",
                         "ɑːɹ", "ɔːɹ", "oːɹ", "ɪɹ", "ɛɹ", "ʊɹ", "aɪɚ", "aɪə", "əl", "n̩"]
    static let phones = consonants + vowels
    static let symbols = specials + punctuation + phones
    static let symbolToID: [String: Int] = Dictionary(uniqueKeysWithValues: symbols.enumerated().map { ($1, $0) })
    static let phoneSet = Set(phones)
    static let vowelSet = Set(vowels)
    static let punctuationSet = Set(punctuation)
}

struct Phonemized: Sendable, Equatable {
    let symbols: [String]
    let ids: [Int]
    let stress: [Int]
    let unknown: [String]
}

enum DizioneError: Error, Equatable {
    case nothingToPronounce
    case badData(String)
}

/// A run of words or one punctuation mark, in order (`symbols.tokenize`'s input).
enum Piece: Equatable {
    case mark(String)
    case words([Phones])
}

extension DizioneSymbols {
    /// Token sequence from pieces: words separated by `<sp>`, repeated punctuation collapsed.
    static func tokenize(_ pieces: [Piece]) throws -> Phonemized {
        var symbols = [bos], stress = [0], unknown: [String] = []
        for piece in pieces {
            switch piece {
            case .mark(let value):
                if symbols.last != value {
                    symbols.append(value)
                    stress.append(0)
                }
            case .words(let words):
                for word in words {
                    if let last = symbols.last, phoneSet.contains(last) || last == unk {
                        symbols.append(sp)
                        stress.append(0)
                    }
                    for p in word {
                        if phoneSet.contains(p.phone) {
                            symbols.append(p.phone)
                            stress.append(p.stress)
                        } else {
                            unknown.append(p.phone)
                            symbols.append(unk)
                            stress.append(0)
                        }
                    }
                }
            }
        }
        symbols.append(eos)
        stress.append(0)
        guard symbols.contains(where: { phoneSet.contains($0) || $0 == unk }) else { throw DizioneError.nothingToPronounce }
        return Phonemized(symbols: symbols, ids: symbols.map { symbolToID[$0] ?? 4 }, stress: stress, unknown: unknown)
    }
}
