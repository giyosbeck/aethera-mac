import Foundation
import Testing
@testable import Aethera

/// Uzbek mode said "Opened YouTube's list of results for…" in the Uzbek voice (owner's log, 2026-12-16): the AI's wording
/// had been refused, and what was left to say was the English facts.
@Suite("What an action came to is always said in the reply's language")
struct ActionLinesTests {
    private static let page = URL(fileURLWithPath: "/")

    /// Everything a tool's action can come to. A switch without `default`: a new tool doesn't compile until it has lines.
    private static func outcomes(_ tool: Tool, _ l: SpokenLanguage) -> [Told] {
        func told(_ lines: [(SpokenLanguage) -> String]) -> [Told] { lines.map { Told(l, $0) } }
        return switch tool {
        case .browserOpen, .webSearch:
            told([{ Persona.opening("Safari", $0) }, { Persona.searching("ob-havo", $0) }, { Persona.failed($0) }, { Persona.notFound("Figma", $0) }])
        case .youtubePlay:
            told([YouTubeFinder.Found.video(page), .channel(page, name: "Ali Vali"), .channel(page, name: nil), .nothing].flatMap { found in
                [nil, "Ali Vali - Bahor"].flatMap { title in
                    ["Ali Valini qo'y", "Spotifyda Ali Valini qo'y"].map { said in
                        { Persona.youTube("Ali Vali oxirgi video", found, title: title, command: said, $0) }
                    }
                }
            } + [Persona.looking])
        case .musicControl:
            told(["pause", "next", "previous", "play"].map { action in { Persona.music(action, $0) } }
                + ["play", "pause"].map { action in { Persona.nothingToPlay(action, $0) } }
                + [Persona.playerUntouched, Persona.fullScreenOnlyYouTube, { Persona.youTubeKey(fullScreen: true, $0) }, { Persona.youTubeKey(fullScreen: false, $0) }])
        case .timerSet:
            told([{ Persona.timerSet("5 minutes", seconds: 300, $0) }, { Persona.timerSet("1 h 30 min", seconds: 5400, $0) }, Persona.didNotCatch])
        case .fileFind:
            told([{ Persona.found("hisobot.pdf", $0) }, { Persona.notFound("hisobot", $0) }, { Persona.notFound("hisobot", in: "Downloads", $0) }])
        case .systemInfo:
            told([{ Persona.battery(nil, $0) }, { Persona.battery((84, true, true), $0) }, { Persona.battery((84, false, true), $0) },
                  { Persona.battery((84, false, false), $0) }, { Persona.disk(nil, $0) }, { Persona.disk((112, 494), $0) },
                  { Persona.running(["Safari", "Telegram"], front: "Safari", $0) }, { Persona.running([], front: nil, $0) },
                  { Persona.front("Safari", $0) }, { Persona.front(nil, $0) }, { Persona.volume(40, $0) }, { Persona.volume(nil, $0) },
                  { Persona.now(Date(timeIntervalSince1970: 1_765_800_000), date: true, $0) }])
        case .volumeSet:
            told([{ Persona.volumeSet(40, $0) }, { Persona.muted(true, $0) }, { Persona.muted(false, $0) }, Persona.noSoundOutput,
                  Persona.cannotMute, Persona.cannotSetVolume, { Persona.notALevel("banan", $0) }])
        case .appControl:
            told([{ Persona.switched("Telegram", $0) }, { Persona.hidden("Telegram", $0) }, { Persona.quitting("Telegram", $0) },
                  { Persona.didNotQuit("Telegram", $0) }, { Persona.notRunning("Telegram", $0) }, { Persona.onlyQuitHideSwitch("Telegram", $0) }])
        case .fileQuery:
            told([nil, FileKind.image, .pdf].flatMap { kind -> [(SpokenLanguage) -> String] in
                let c: Persona.Counted = (12, kind, 37, "Downloads")
                return [{ Persona.files(c, $0) }, { Persona.files(c, megabytes: 420, $0) }, { Persona.files(c, newest: ["ijara.pdf", "narxlar.pdf"], $0) },
                        { Persona.newest(["ijara.pdf", "narxlar.pdf"], kind, in: "Downloads", $0) }, { Persona.noFiles(kind, in: "Downloads", $0) }]
            } + [{ Persona.cannotRead("Downloads", $0) }])
        case .documentRead:
            told([Persona.whichFile, { Persona.cannotRead("hisobot.pdf", $0) }, { Persona.noText("hisobot.pdf", $0) }])
        case .dashboardMake:
            told([{ Persona.noTable("hisobot.pdf", $0) }, { Persona.dashboard("savdo.xlsx", rows: 30, chart: nil, folder: "Documents/Aethera", $0) },
                  { Persona.dashboard("savdo.xlsx", rows: 30, chart: ("oy", "summa"), folder: "Documents/Aethera", $0) }])
        case .appWindow:
            told([Persona.windowNotReady] + AppSection.allCases.map { section in { Persona.window(section, $0) } })
        case .answer, .speakLanguage, .endTalk, .noise:
            told([{ Persona.aiTrouble(LLMError.offline, $0) }, { Persona.aiTrouble(LLMError.notConnected, $0) }, Persona.didNotCatch])
        }
    }

    private struct Offline: Error {}

    @Test("Every tool, every language: with the AI silent or answering badly, his language is what he hears", arguments: Tool.allCases)
    func noEnglishFacts(_ tool: Tool) async {
        let bad: [(String, @Sendable (String, String) async throws -> String)] = [
            ("offline", { _, _ in throw Offline() }), ("empty", { _, _ in "" }),
            ("the facts read back", { _, user in String(user.split(separator: "\n")[0].dropFirst(7)) }),
            ("an app's name and English", { _, _ in "Telegram closed." }), ("a name", { _, _ in "Telegram." }),
            ("something else", { _, _ in "Sure, I sent it and deleted the rest!" }),
        ]
        for l in [SpokenLanguage.uzbek, .russian, .english] {
            for told in Self.outcomes(tool, l) {
                let named = told.facts.contains("Telegram")
                for (how, ai) in bad where (l != .english || ["offline", "empty", "something else"].contains(how))
                    && (named || !["an app's name and English", "a name"].contains(how)) {
                    let said = await CommandBrain(ai: ai).phrase(told, userSaid: "Ali Valini qo'y", previous: "", language: l)
                    #expect(said == told.line, "\(how), \(l.rawValue): \(said)")
                }
            }
        }
    }

    @Test("A line from code is written in its own language, not left in English", arguments: Tool.allCases)
    func ownWords(_ tool: Tool) {
        let cyrillic = { (s: String) in s.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) } }
        let en = Self.outcomes(tool, .english), ru = Self.outcomes(tool, .russian), uz = Self.outcomes(tool, .uzbek)
        for (en, (ru, uz)) in zip(en, zip(ru, uz)) {
            #expect(en.line == en.facts && ru.facts == en.facts && uz.facts == en.facts)
            #expect(cyrillic(ru.line), "\(ru.line)")
            #expect(uz.line != en.line && !cyrillic(uz.line), "\(uz.line)")
            for line in [ru.line, uz.line] { #expect(CommandBrain.englishWords(line) == 0, "\(line)") }
            #expect(uz.line.range(of: #"[OoGg]['’‘`]"#, options: .regularExpression) == nil, "write oʻ/gʻ in \(uz.line)")
        }
    }

    @Test("A good wording in his language is used as it is: \"YouTube's\" in the facts is the name YouTube")
    func goodWording() async {
        let told = Told(.uzbek) { Persona.youTube("Ali Vali", .nothing, title: nil, command: "", $0) }
        #expect(told.facts.contains("YouTube's list"))
        let uz = "YouTubeda «Ali Vali» boʻyicha natijalar roʻyxatini ochdim, aniq video tanlanmadi."
        #expect(await CommandBrain(ai: { _, _ in uz }).phrase(told, userSaid: "", previous: "", language: .uzbek) == uz)
        let ru = "Открыл на YouTube список результатов «Ali Vali», ни одно видео не выбрано."
        #expect(await CommandBrain(ai: { _, _ in ru }).phrase(told, userSaid: "", previous: "", language: .russian) == ru)
    }

    @Test("He never waits for a second request: one wording is asked for, whatever comes back")
    func oneRequest() async {
        actor Count { var n = 0; func add() { n += 1 } }
        let count = Count()
        let told = Told(.uzbek) { Persona.quitting("Telegram", $0) }
        _ = await CommandBrain(ai: { _, _ in await count.add(); return "Done." }).phrase(told, userSaid: "", previous: "", language: .uzbek)
        #expect(await count.n == 1)
    }

    @Test("A timer's length is said in Russian, however the router wrote it")
    func russianTimer() {
        #expect(Persona.timerSet("5 minutes", seconds: 300, .russian) == "Таймер на 5 минут.")
        #expect([60, 120, 660, 1260, 3600, 5400, 30].map(Persona.russianDuration)
            == ["1 минуту", "2 минуты", "11 минут", "21 минуту", "1 час", "1 час 30 минут", "30 секунд"])
    }
}
