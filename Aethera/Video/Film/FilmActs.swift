import Foundation

/// Our own living pictures (`Resources/Film/acts.js`): each acts one thought out instead of naming it. The script picks
/// one by its meaning; without an AI the words of the sentence do.
struct FilmAct: Equatable, Sendable {
    let name: String
    /// For the AI.
    let meaning: String
    /// How words that call for it begin; "=" ends a word that must stand alone.
    let stems: [FilmLanguage: [String]]

    private init(_ name: String, _ meaning: String, _ english: String, _ russian: String, _ uzbek: String) {
        (self.name, self.meaning) = (name, meaning)
        stems = [.english: english, .russian: russian, .uzbek: uzbek].mapValues { $0.split(separator: " ").map(String.init) }
    }

    static func named(_ name: String?) -> FilmAct? {
        let asked = name?.lowercased().trimmingCharacters(in: .whitespaces)
        return all.first { $0.name == asked }
    }

    /// The picture a sentence calls for: the one most of its words ask for; of equal ones the word that comes first decides.
    static func fitting(_ text: String, _ language: FilmLanguage) -> FilmAct? {
        let one = text.lowercased().replacingOccurrences(of: "[ʼ’'`]", with: "ʻ", options: .regularExpression)
        let words = one.components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "ʻ")).inverted).filter { !$0.isEmpty }
        let found = all.compactMap { act -> (act: FilmAct, hits: Int, first: Int)? in
            let stems = act.stems[language] ?? []
            let hits = words.indices.filter { i in stems.contains { (words[i] + "=").hasPrefix($0) } }
            return hits.first.map { (act, hits.count, $0) }
        }
        return found.max { ($0.hits, -$0.first) < ($1.hits, -$1.first) }?.act
    }

    /// "leak (something is lost bit by bit), …"
    static let list = all.map { "\($0.name) (\($0.meaning))" }.joined(separator: ", ")

    static let all: [FilmAct] = [
        .init("leak", "something is lost bit by bit", "leak losing loses lost waste", "утеч утек потер теря убыт", "yoʻqot isrof zarar"),
        .init("fill", "something is saved up", "saving savings collect", "накоп копит собира", "yigʻ jamgʻar toʻpla"),
        .init("scale", "two things are weighed", "compar balance worth weigh", "весы баланс сравн", "tarozi muvozanat solishtir arziy"),
        .init("domino", "one thing topples the next", "domino consequence crisis", "домино последств кризис", "oqibat inqiroz"),
        .init("funnel", "many come in, few remain", "funnel sales lead= leads=", "воронк продаж лиды лидов", "voronka sotuv savdo"),
        .init("gears", "parts drive one another", "process mechanism automat system", "механизм автомат процесс систем", "mexanizm avtomat jarayon tizim"),
        .init("climb", "step by step to the top", "career step= steps= stage= stages=", "карьер ступен шаг= шага= шагов= этап", "bosqich qadam koʻtaril"),
        .init("plant", "something grows from a seed", "grow invest seed", "рост= роста= растёт растет растут вырас инвест", "oʻsadi oʻsish oʻsdi sarmoya urugʻ"),
        .init("rocket", "a launch", "launch startup rocket", "запуск запуст стартап ракет", "startap raketa"),
        .init("hourglass", "time runs out", "deadline wait= waiting", "ждать ждет ждёт срок= сроки= дедлайн", "muddat kutish kutadi"),
        .init("iceberg", "most of it is hidden", "hidden unseen iceberg", "скрыт невидим айсберг", "yashirin koʻrinmas aysberg"),
        .init("puzzle", "the missing piece fits", "puzzle solution solve missing", "пазл решен решит", "boshqotirma yechim yechish"),
        .init("bridge", "two sides are joined", "bridge connect gap=", "мост= моста= соедин", "koʻprik bogʻla"),
        .init("spread", "one reaches many", "viral spread network marketing", "распростран сеть= сети= реклам маркетинг", "tarqal tarmoq reklama marketing"),
        .init("fork", "a choice between two ways", "choice choose decision decide", "выбор выбра развил", "tanlov tanla qaror"),
        .init("lock", "something is made safe", "security secure protect password", "защит безопас парол", "himoya xavfsiz parol"),
        .init("idea", "a tangle becomes a clear idea", "idea understand learn", "идея= идеи= идею= идей= понят понима учит", "gʻoya tushun oʻrgan"),
        .init("target", "hitting the goal", "goal target focus", "цель= цели= целью= фокус", "maqsad nishon diqqat"),
        .init("drain", "strength runs out", "tired exhaust", "устал истощ", "charcha holsiz"),
        .init("charge", "strength comes back", "energy power recharge caffeine coffee", "энерг заряд кофе", "energiya quvvat kuch kofe"),
        .init("magnet", "people or things are drawn in", "attract magnet", "притяг привле магнит", "jalb magnit"),
        .init("chat", "a talk", "talk message chat question conversation", "разговор сообщ вопрос общен", "suhbat xabar savol muloqot"),
        .init("receipt", "a bill that gets longer", "cost= costs expense tax= taxes bill= bills=", "чек= расход налог", "chek= xarajat soliq"),
        .init("rise", "a line goes up", "profit income= revenue increase", "прибыл доход выруч", "foyda daromad tushum"),
        .init("clock", "hours pass, speed", "hour= hours= fast= faster quick speed minute", "часы= часов= часа= быстр скорост минут", "soat tez= tezroq daqiqa tezlik"),
        .init("belt", "made one after another", "production factory delivery", "производ завод= завода= фабрик достав", "ishlab zavod fabrika yetkaz"),
        .init("eye", "watching, control", "watch= watching control camera monitor", "контрол наблюд камер", "nazorat kuzat kamera"),
        .init("pulse", "health, a heartbeat", "health heart doctor", "здоров сердц врач", "sogʻliq yurak shifokor"),
        .init("city", "buildings go up", "city= cities building company", "город строит компан", "shahar bino qurilish kompaniya"),
        .init("route", "a way from one place to another", "travel trip= trips= route", "путешеств маршрут", "sayohat safar"),
        .init("crowd", "one among many people", "people team= crowd staff", "люди= людей= команд сотрудник", "odam jamoa xodim"),
        .init("wall", "an obstacle is broken through", "problem obstacle barrier", "проблем преград барьер", "muammo toʻsiq"),
        .init("coins", "money piles up", "money cash coin salary", "деньг денег монет зарплат", "pul= pulni puli pulga tanga maosh"),
        .init("robot", "a machine that thinks", "robot artificial computer", "робот искусствен компьютер", "sunʻiy robot kompyuter dastur"),
        .init("book", "knowledge, a story", "book= books= history knowledge story", "книг истори знани", "kitob tarix bilim"),
        .init("win", "a prize", "win= wins= winner success", "победа победи успех", "gʻalaba muvaffaqiyat gʻolib")
    ]
}
