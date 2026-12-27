import Foundation

/// What an action did. `facts` is plain English for the AI: it words them, and the router is shown what was done.
/// `line` is the same said in the reply's language from code, spoken whenever the AI's wording can't be used — the
/// Uzbek voice read the English facts out instead (owner's log, 2026-12-16).
struct Told: Sendable, Equatable {
    let facts: String
    let line: String

    /// One of Persona's lines, in both.
    init(_ l: SpokenLanguage, _ line: (SpokenLanguage) -> String) {
        self.init(facts: line(.english), line: line(l))
    }

    /// Words that are already in the reply's language, for both.
    init(said: String) { self.init(facts: said, line: said) }

    init(facts: String, line: String) {
        self.facts = facts
        self.line = line
    }

    /// Several actions asked for in one sentence.
    static func together(_ all: [Told]) -> Told {
        Told(facts: all.map(\.facts).joined(separator: " "), line: all.map(\.line).joined(separator: " "))
    }
}

/// What the actions on this Mac came to, in every reply language. Lists keep ": a; b; c." — the notch card reads it.
extension Persona {
    // MARK: - This Mac

    static func battery(_ b: (level: Int, charging: Bool, plugged: Bool)?, _ l: SpokenLanguage) -> String {
        guard let b else {
            return pick(l, ru: "У этого Mac нет данных о батарее.", uz: "Bu Macʼda batareya haqida maʼlumot yoʻq.",
                        en: "This Mac has no battery information.")
        }
        if b.charging { return pick(l, ru: "Заряд \(b.level)%, заряжается.", uz: "Batareya \(b.level)%, quvvatlanyapti.", en: "Battery at \(b.level)%, charging.") }
        return b.plugged
            ? pick(l, ru: "Заряд \(b.level)%, питание от сети.", uz: "Batareya \(b.level)%, tokka ulangan.", en: "Battery at \(b.level)%, plugged in.")
            : pick(l, ru: "Заряд \(b.level)%, работает от батареи.", uz: "Batareya \(b.level)%, tokka ulanmagan.", en: "Battery at \(b.level)%, on battery.")
    }

    /// `space` in gigabytes; nil when macOS doesn't say.
    static func disk(_ space: (free: Int64, total: Int64)?, _ l: SpokenLanguage) -> String {
        guard let s = space else {
            return pick(l, ru: "Не удалось узнать место на диске.", uz: "Diskdagi joyni bilib boʻlmadi.", en: "Couldn't read the disk space.")
        }
        return pick(l, ru: "Свободно \(s.free) ГБ из \(s.total) ГБ.", uz: "\(s.total) gigabaytdan \(s.free) gigabayt joy boʻsh.",
                    en: "\(s.free) GB free of \(s.total) GB.")
    }

    static func running(_ apps: [String], front: String?, _ l: SpokenLanguage) -> String {
        let names = apps.prefix(8).joined(separator: ", ")
        return pick(l, ru: "Открыто программ: \(apps.count) — \(names). Впереди: \(front ?? "ничего").",
                    uz: "\(apps.count) ta ilova ochiq: \(names). Oldinda: \(front ?? "hech narsa").",
                    en: "\(apps.count) apps open: \(names). In front: \(front ?? "none").")
    }

    static func front(_ app: String?, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Впереди: \(app ?? "ничего").", uz: "Oldinda: \(app ?? "hech narsa").", en: "In front: \(app ?? "nothing").")
    }

    // MARK: - Sound

    static func volume(_ percent: Int?, _ l: SpokenLanguage) -> String {
        guard let p = percent else {
            return pick(l, ru: "Не удалось узнать громкость.", uz: "Ovoz balandligini bilib boʻlmadi.", en: "Couldn't read the volume.")
        }
        return pick(l, ru: "Громкость \(p)%.", uz: "Ovoz balandligi \(p)%.", en: "Volume is at \(p)%.")
    }

    static func volumeSet(_ percent: Int, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Громкость теперь \(percent)%.", uz: "Ovoz balandligini \(percent)% qildim.", en: "Volume set to \(percent)%.")
    }

    static func muted(_ on: Bool, _ l: SpokenLanguage) -> String {
        on ? pick(l, ru: "Звук выключен.", uz: "Ovozni oʻchirdim.", en: "Sound muted.")
            : pick(l, ru: "Звук включён.", uz: "Ovozni yoqdim.", en: "Sound unmuted.")
    }

    static func noSoundOutput(_ l: SpokenLanguage) -> String {
        pick(l, ru: "Не нашёл, куда выводится звук.", uz: "Ovoz chiqaradigan qurilma topilmadi.", en: "Couldn't find the sound output.")
    }

    static func cannotMute(_ l: SpokenLanguage) -> String {
        pick(l, ru: "Звук этого устройства нельзя выключить.", uz: "Bu qurilmaning ovozini oʻchirib boʻlmaydi.",
             en: "This output can't be muted.")
    }

    static func cannotSetVolume(_ l: SpokenLanguage) -> String {
        pick(l, ru: "Громкость этого устройства нельзя изменить.", uz: "Bu qurilmaning ovoz balandligini oʻzgartirib boʻlmaydi.",
             en: "This output's volume can't be changed.")
    }

    static func notALevel(_ said: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Громкость не изменилась: «\(said)» — это не уровень.", uz: "Ovoz oʻzgarmadi: «\(said)» — daraja emas.",
             en: "The volume was not changed: \"\(said)\" is not a level.")
    }

    // MARK: - Apps

    static func switched(_ app: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Переключился на \(app).", uz: "\(app) ilovasiga oʻtdim.", en: "Switched to \(app).")
    }

    static func hidden(_ app: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Скрыл \(app).", uz: "\(app) ilovasini yashirdim.", en: "\(app) hidden.")
    }

    static func quitting(_ app: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Закрываю \(app).", uz: "\(app) ilovasini yopyapman.", en: "Quitting \(app).")
    }

    static func didNotQuit(_ app: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "\(app) не закрылся.", uz: "\(app) ilovasi yopilmadi.", en: "\(app) didn't quit.")
    }

    static func notRunning(_ app: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "\(app) не запущен.", uz: "\(app) ilovasi ochiq emas.", en: "\(app) isn't running.")
    }

    static func onlyQuitHideSwitch(_ app: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "С \(app) ничего не сделал: я умею только закрыть программу, скрыть или переключиться на неё.",
             uz: "\(app) bilan hech narsa qilmadim: ilovani faqat yopa, yashira yoki oldinga chiqara olaman.",
             en: "Nothing was done to \(app): Aethera can only quit, hide or switch to an app.")
    }

    // MARK: - Player

    static func playerUntouched(_ l: SpokenLanguage) -> String {
        pick(l, ru: "С плеером ничего не сделал.", uz: "Pleyer bilan hech narsa qilmadim.", en: "Nothing was done to the player.")
    }

    static func fullScreenOnlyYouTube(_ l: SpokenLanguage) -> String {
        pick(l, ru: "Полный экран работает только для видео YouTube, открытого впереди в Chrome или Safari.",
             uz: "Toʻliq ekran faqat oldinda turgan Chrome yoki Safariʼdagi YouTube videosi uchun ishlaydi.",
             en: "Full screen works for a YouTube video open in Chrome or Safari in front.")
    }

    static func youTubeKey(fullScreen: Bool, _ l: SpokenLanguage) -> String {
        fullScreen
            ? pick(l, ru: "Переключил полный экран у видео на YouTube.", uz: "YouTube videosining toʻliq ekranini almashtirdim.",
                   en: "Switched the YouTube video's full screen.")
            : pick(l, ru: "Нажал паузу или воспроизведение в плеере YouTube.", uz: "YouTube pleyerida ijro yoki pauza tugmasini bosdim.",
                   en: "Pressed play/pause in the YouTube player.")
    }

    // MARK: - YouTube by name

    /// Said at once, while the video is being looked for: it promises nothing.
    static func looking(_ l: SpokenLanguage) -> String {
        pick(l, ru: "Сейчас поищу.", uz: "Hozir qidiraman.", en: "Let me look.")
    }

    /// What came of it. "Opened", never "playing": whether a browser starts it by itself is not known. Nor is a video said
    /// to be someone's latest: the search doesn't say so; only a channel's own page is in that order.
    static func youTube(_ words: String, _ found: YouTubeFinder.Found, title: String?, command: String, _ l: SpokenLanguage) -> String {
        let opened = switch found {
        case .video:
            title.map { pick(l, ru: "Открыл на YouTube: «\($0)».", uz: "YouTubeʼda ochdim: «\($0)».", en: "Opened on YouTube: \"\($0)\".") }
                ?? pick(l, ru: "Открыл на YouTube первое видео по запросу «\(words)».", uz: "YouTubeʼda «\(words)» boʻyicha birinchi videoni ochdim.",
                        en: "Opened the first YouTube video found for \"\(words)\".")
        case .channel(_, let name?):
            pick(l, ru: "Открыл на YouTube видео канала «\(name)»: самое новое — первое.",
                 uz: "YouTubeʼda «\(name)» kanalining videolarini ochdim: eng yangisi birinchi.",
                 en: "Opened the videos of the YouTube channel \"\(name)\", the newest one first; no single video was picked.")
        case .channel(_, nil):  // its address is a number: what it is called isn't known
            pick(l, ru: "Открыл на YouTube видео канала, который нашёлся по запросу «\(words)»: самое новое — первое.",
                 uz: "YouTubeʼda «\(words)» boʻyicha topilgan kanalning videolarini ochdim: eng yangisi birinchi.",
                 en: "Opened the videos of the YouTube channel found for \"\(words)\", the newest one first; no single video was picked.")
        case .nothing:
            pick(l, ru: "Открыл на YouTube список результатов по запросу «\(words)»: одно видео выбрать не удалось.",
                 uz: "YouTubeʼda «\(words)» boʻyicha natijalar roʻyxatini ochdim: aniq bitta videoni tanlay olmadim.",
                 en: "Opened YouTube's list of results for \"\(words)\"; no single video was picked.")
        }
        guard command.range(of: #"(?i)spotif|спотиф"#, options: .regularExpression) != nil else { return opened }
        return opened + " " + pick(l, ru: "(В Spotify песню по названию не включить, поэтому она на YouTube.)",
                                   uz: "(Spotifyʼda qoʻshiqni nomi bilan qoʻyib boʻlmaydi, shuning uchun YouTubeʼda.)",
                                   en: "(A song can't be started by its name in Spotify, so it is on YouTube.)")
    }

    // MARK: - Files

    static func notFound(_ query: String, in folder: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Не нашёл «\(query)» в папке \(folder).", uz: "\(folder) papkasida «\(query)» topilmadi.",
             en: "Couldn't find \(query) in \(folder).")
    }

    static func cannotRead(_ name: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "Не удалось прочитать \(name).", uz: "\(name) ochilmadi, oʻqib boʻlmadi.", en: "Couldn't read \(name).")
    }

    /// How many things of a kind (all of them when it is nil) are in a folder of `all` things.
    typealias Counted = (count: Int, kind: FileKind?, all: Int, folder: String)

    private static func counted(_ c: Counted, _ l: SpokenLanguage) -> String {
        let total = c.kind == nil ? "" : pick(l, ru: " (всего в папке: \(c.all))", uz: " (hammasi \(c.all) ta)", en: " (of \(c.all) items)")
        return "\(FileKind.noun(c.kind, l))\(total)"
    }

    static func files(_ c: Counted, _ l: SpokenLanguage) -> String {
        pick(l, ru: "В папке \(c.folder) \(FileKind.noun(c.kind, l)): \(c.count)\(c.kind == nil ? "" : " (всего в папке: \(c.all))").",
             uz: "\(c.folder) papkasida \(c.count) ta \(counted(c, l)) bor.", en: "\(c.count) \(counted(c, l)) in \(c.folder).")
    }

    static func files(_ c: Counted, megabytes: Int64, _ l: SpokenLanguage) -> String {
        pick(l, ru: "В папке \(c.folder) \(FileKind.noun(c.kind, l)): \(c.count), вместе \(megabytes) МБ без вложенных папок.",
             uz: "\(c.folder) papkasida \(c.count) ta \(counted(c, l)), jami \(megabytes) megabayt, ichki papkalarsiz.",
             en: "\(c.folder) holds \(c.count) \(counted(c, l)), \(megabytes) MB in files at the top level.")
    }

    static func files(_ c: Counted, newest names: [String], _ l: SpokenLanguage) -> String {
        let list = names.prefix(5).joined(separator: "; ")
        return pick(l, ru: "В папке \(c.folder) \(FileKind.noun(c.kind, l)) \(c.count), новые: \(list).",
                    uz: "\(c.folder) papkasida \(c.count) ta \(counted(c, l)) bor, eng yangilari: \(list).",
                    en: "\(c.count) \(counted(c, l)) in \(c.folder), newest: \(list).")
    }

    static func newest(_ names: [String], _ kind: FileKind?, in folder: String, _ l: SpokenLanguage) -> String {
        let list = names.prefix(3).joined(separator: "; ")
        return pick(l, ru: "Самое новое в папке \(folder): \(list).", uz: "\(folder) papkasidagi eng yangilari: \(list).",
                    en: "Newest \(FileKind.noun(kind, l)) in \(folder): \(list).")
    }

    static func noFiles(_ kind: FileKind?, in folder: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "В папке \(folder) нет \(FileKind.noun(kind, l)).", uz: "\(folder) papkasida \(FileKind.noun(kind, l)) yoʻq.",
             en: "No \(FileKind.noun(kind, l)) in \(folder).")
    }

    static func noText(_ file: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "В файле \(file) нет текста, возможно, это скан PDF.", uz: "\(file) ichida oʻqiladigan matn yoʻq, skanerlangan PDF boʻlsa kerak.",
             en: "\(file) has no text to read (maybe a scanned PDF).")
    }

    static func noTable(_ file: String, _ l: SpokenLanguage) -> String {
        pick(l, ru: "В файле \(file) нет таблицы: для дашборда нужен Excel или CSV.",
             uz: "\(file) ichida jadval yoʻq: dashboard uchun Excel yoki CSV fayl kerak.",
             en: "\(file) has no table to make a dashboard from — it needs an Excel or CSV file.")
    }

    static func dashboard(_ file: String, rows: Int, chart: (label: String, value: String)?, folder: String, _ l: SpokenLanguage) -> String {
        let drawn = chart.map { pick(l, ru: ", диаграмма \($0.value) по \($0.label)", uz: ", \($0.label) boʻyicha \($0.value) diagrammasi bilan",
                                     en: ", a chart of \($0.value) by \($0.label)") } ?? ""
        return pick(l, ru: "Сделал дашборд из \(file): строк \(rows)\(drawn); лежит в \(folder).",
                    uz: "\(file) boʻyicha dashboard tayyorladim: \(rows) qator\(drawn); \(folder) papkasida turibdi.",
                    en: "Made a dashboard from \(file): \(rows) rows\(drawn); saved in \(folder).")
    }

    // MARK: - Aethera Studio, its own window

    static func windowNotReady(_ l: SpokenLanguage) -> String {
        pick(l, ru: "Aethera Studio ещё не готова.", uz: "Aethera Studio hali tayyor emas.", en: "Aethera Studio isn't ready yet.")
    }

    static func window(_ section: AppSection, _ l: SpokenLanguage) -> String {
        if section == .home {
            return pick(l, ru: "Открыл Aethera Studio.", uz: "Aethera Studioni ochdim.", en: "Opened Aethera Studio.")
        }
        let name = switch section {
        case .conversations: pick(l, ru: "разговоры", uz: "suhbatlar", en: section.rawValue)
        case .dictations: pick(l, ru: "диктовки", uz: "diktovkalar", en: section.rawValue)
        case .home: AppName.studio
        case .video: pick(l, ru: "видео", uz: "video", en: section.rawValue)
        case .subtitles: pick(l, ru: "субтитры", uz: "subtitrlar", en: section.rawValue)
        case .dashboards: pick(l, ru: "дашборды", uz: "dashboardlar", en: section.rawValue)
        case .works: pick(l, ru: "работы", uz: "ishlar", en: section.rawValue)
        case .settings: pick(l, ru: "настройки", uz: "sozlamalar", en: section.rawValue)
        case .memory: pick(l, ru: "память", uz: "xotira", en: section.rawValue)
        case .skills: pick(l, ru: "умения", uz: "imkoniyatlar", en: section.rawValue)
        }
        return pick(l, ru: "Открыл Aethera Studio: \(name).", uz: "Aethera Studioni ochdim: \(name).", en: "Opened Aethera Studio at \(name).")
    }
}
