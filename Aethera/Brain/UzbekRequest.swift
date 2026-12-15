import Foundation

/// Asking for an action in everyday spoken Uzbek. The verb comes last and is built on: "och" (open) is said as "oching",
/// "ochvor", "ochaver", "ochib ber", "ochib yubor-chi" — and half the nouns are Russian loans ("muzika", "zvuk",
/// "pesnya"). Until 2026-12-15 only the plain forms were known, so of 82 everyday commands the AI had understood, 56
/// were turned into questions, and the answer then promised to do what nobody did.
enum UzbekRequest {
    private static let helped = #"(?:vor|aver)(?:i?ng|gin)?|i?b[ -]?(?:ber|yubor|tur|qo'y|tashla|ko'r|chiq)(?:ing|gin|vor|aver|asanmi|asizmi|a olasanmi|a olasizmi)?"#
    /// What follows a verb's stem when it is a request. A statement has other endings and is left alone: "ochdim",
    /// "ochiq", "yopib uyga ketdim".
    static let ending = "(?:i?ng|gin|" + helped + #")?(?:[ -]?chi)?\b"#
    /// The same, for stems that are also plain words: "qara" is "look, …", "top" is in "top 10".
    private static let helpedEnding = "(?:" + helped + #")(?:[ -]?chi)?\b"#

    private static let start = #"(?:ishga )?tushir|zapusk qil|yoq|kir|o't|qayt"#
    private static let open = regex("(?:och|" + start + ")" + ending + "|(?:qara|ko'r|top)" + helpedEnding
        + #"|top(?:ing|gin)?[.!?]*$|(?:qidir|izla|ko'rsat)(?!\w*(?:di|gan|yap))|(?:poisk|gugl|google?) qil"# + ending
        + "|gugl")
    private static let app = regex("(?:och|yop|berkit|yashir|chiq|o'chir|to'xtat|ko'rsat|" + start + ")" + ending)
    private static let music = regex(#"musiqa|muzika|muzon|qo'shiq|ashula|kuy\b|trek|klip|pesnya|pauza|keyingi|oldingi|avvalgi|"#
        + "(?:qo'y|yoq|o'chir|to'xtat|davom ettir|o'tkaz|almashtir|qaytar)" + ending)
    private static let volume = regex(#"(?:ovoz|zvuk|tovush|gromkost)(?:i|ni|ini)?\b|(?:baland|past|sekin)roq|"#
        + "(?:(?:baland|past|sekin) qil|pasaytir|kamaytir|tushir|ko'tar|balandlat|kuchaytir|oshir|o'chir|yoq)" + ending)
    private static let timer = regex(#"taymer\w*\b.*\d|\d.*\btaymer|(?:qo'y|qil|belgila|boshla|o'lcha|vaqt ol)"# + ending)
    private static let dashboard = regex("(?:yasa|tuz|chiz|tayyorla|yarat|qil|ko'rsat|chiqar)" + ending)

    private static func regex(_ words: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: #"\b(?:"# + words + ")", options: [.caseInsensitive])
    }

    /// Whether `command` asks, in Uzbek, for the kind of action `tool` does.
    static func asks(for tool: Tool, in command: String) -> Bool {
        let words: NSRegularExpression
        switch tool {
        case .browserOpen, .webSearch: words = open
        case .appControl: words = app
        case .musicControl: words = music
        case .volumeSet: words = volume
        case .timerSet: words = timer
        case .dashboardMake: words = dashboard
        case .fileFind, .systemInfo, .fileQuery, .documentRead, .appWindow, .answer: return false
        }
        let said = UzbekText.normalizedApostrophes(command)
        return words.firstMatch(in: said, range: NSRange(said.startIndex..., in: said)) != nil
    }
}
