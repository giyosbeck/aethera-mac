import Foundation

/// Text compared the way people search: no case, no accents (ё/е, é/e), no apostrophes — Uzbek "oʻzbek", "o'zbek" and
/// "ozbek" all match each other.
enum TextFold {
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { !"ʻ‘ʼ’'`".contains($0) }
    }
}
