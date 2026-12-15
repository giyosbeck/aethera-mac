import Foundation
import Testing
@testable import Aethera

@Suite("SiteResolver")
struct SiteResolverTests {
    @Test("Spoken site names in either language open the right domain")
    func knownSites() {
        #expect(SiteResolver.url(for: "YouTube")?.absoluteString == "https://youtube.com")
        #expect(SiteResolver.url(for: "инстаграм")?.absoluteString == "https://instagram.com")
        #expect(SiteResolver.url(for: "github.com")?.absoluteString == "https://github.com")
    }

    @Test("An unknown name becomes a search, never a guessed (possibly wrong) domain")
    func unknownSearches() {
        let url = SiteResolver.url(for: "Aethera prices")
        #expect(url?.host == "www.google.com")
        #expect(url?.query?.contains("Aethera") == true)
    }

    @Test("'in Chrome' / 'в хроме' picks the browser")
    func browser() {
        #expect(SiteResolver.browser(in: "Open YouTube in Chrome") == .chrome)
        #expect(SiteResolver.browser(in: "открой ютуб в сафари") == .safari)
        #expect(SiteResolver.browser(in: "open github") == .systemDefault)
    }
}

@Suite("EventLog Aethera fields")
struct EventLogAssistantTests {
    @Test("Aethera rows keep routing time, intent and reply for later analysis")
    func roundTrip() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let log = try EventLog(url: url)
        let e = EventLog.Entry(kind: "jarvis", app: nil, transcript: "open youtube", output: "", audioMs: 1200,
                               sttMs: 120, insertMs: 0, totalMs: 640, confidence: 0.9, audioFile: nil, error: nil,
                               routeMs: 2, intent: #"{"t":"browser_open","a":["YouTube"]}"#,
                               reply: "Opening youtube.com, sir.")
        try await log.append(e)
        #expect(try await log.recent(limit: 1).first == e)
    }

    @Test("The delay he heard lands in its own turn's row, and a turn nobody heard stays empty — not 0 ms")
    func firstSound() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let log = try EventLog(url: url)
        let turn = { (hold: Int?) in
            EventLog.Entry(kind: "jarvis", app: nil, transcript: "", output: "", audioMs: 0, sttMs: 0, insertMs: 0,
                           totalMs: 0, confidence: 0, audioFile: nil, holdMs: hold)
        }
        let spoken = try await log.append(turn(1230))
        try await log.append(turn(nil))
        await log.setFirstSound(2900, id: spoken)  // the next turn was already logged: its row must not get it
        let rows = try await log.recent(limit: 2)
        #expect(rows.map(\.firstSoundMs) == [nil, 2900])
        #expect(rows.map(\.holdMs) == [nil, 1230])
    }

    @Test("The logged delay starts at his last word: the closing silence and the extra wait are in it")
    func heardDelay() {
        #expect(AssistantController.heardDelay(endpointToSound: 1000, holdMs: 1230) == 1000 + 1230 + 350)
        #expect(AssistantController.heardDelay(endpointToSound: 1000, holdMs: 0) == 1350)
    }
}

@Suite("InputGain")
struct InputGainTests {
    func rms(_ s: [Float]) -> Float { AudioRecorder.rms(s) }
    func tone(_ amp: Float, _ n: Int = 1_600) -> [Float] { (0..<n).map { amp * sin(Float($0) * 0.2) } }

    @Test("A quiet mic (owner: ≈ −40 dBFS) is lifted toward ≈ −20 dBFS so the wake word can hear it")
    func liftsQuietSpeech() {
        let g = InputGain()
        var out: [Float] = []
        for _ in 0..<30 { out = g.process(tone(0.012)) }
        #expect(rms(out) > 0.05)
    }

    @Test("Loud input is never driven into clipping (fast attack) — loud audio broke without it")
    func noClippingOnLoudInput() {
        let g = InputGain()
        for _ in 0..<5 { _ = g.process(tone(0.01)) }   // gain has risen for a quiet room
        let out = g.process(tone(0.5))                  // then someone speaks loudly
        #expect(out.allSatisfy { abs($0) <= 1 })
        #expect(rms(out) < 0.5)
    }
}

@Suite("AppleScript runner")
struct ScriptRunnerTests {
    @Test("Results come back as plain text, quotes and newlines inside the script survive stdin")
    func returnsText() async {
        let r = await ScriptActions.run("set a to \"say \\\"hi\\\"\"\nreturn a & \" ok\"")
        #expect(r.error == nil)
        #expect(r.output == "say \"hi\" ok")
    }

    @Test("A script that never answers is killed at the limit — a hung Mail must not freeze every later command")
    func hungScriptTimesOut() async {
        let start = Date.now
        let r = await ScriptActions.run("delay 10\nreturn \"late\"", timeout: 0.5)
        #expect(r.output == nil)
        #expect(r.error?.hasPrefix("timed out") == true)
        #expect(Date.now.timeIntervalSince(start) < 3)
    }

    @Test("Script errors are reported, not swallowed as an empty answer")
    func errorsSurface() async {
        let r = await ScriptActions.run("error \"boom\"")
        #expect(r.output == nil)
        #expect(r.error?.contains("boom") == true)
    }
}

@Suite("Screen, window, tab, clipboard, Trash, memory and dictation-recall commands are gone (2026-12-14)")
struct GoneCommandTests {
    @Test("Their phrasings never become a look-alike action by rule (a quit, a search, a count, a track skip) — at most a reply")
    func noLookAlike() {
        for u in ["Type Hello, I'll be there at 5.", "Напечатай Привет", "Press enter", "нажми энтер", "press save",
                  "scroll down", "прокрути наверх", "листай", "What's on my screen?", "Что у меня на экране?",
                  "Summarize this page", "Take a screenshot", "Make this more formal", "Сократи это",
                  "What did I just dictate?", "Что я только что надиктовал?", "Type it again", "Вставь это ещё раз",
                  "Close this window", "Minimize the window", "сверни окно", "What tabs are open?", "Close this tab",
                  "Switch to the GitHub tab", "Close all tabs", "Закрой все вкладки",
                  "What's in my clipboard?", "Delete the invoices in Downloads", "удали старые файлы",
                  "Remember that my car is on level 2", "What do you know about me?", "Forget my car",
                  "Off the record", "Next slide", "следующий слайд"] {
            let tool = RuleRouter.route(u)?.tool
            #expect(tool == nil || tool == .answer, "\(u) → \(String(describing: tool))")
        }
    }

    @Test("A site opened in a new tab or window is still opened — only tab control itself is gone")
    func newTabStillOpens() {
        for u in ["Открой ютуб в новой вкладке", "Go to youtube.com in a new tab", "Open GitHub in a new window",
                  "Открой гугл в новом окне"] {
            #expect(RuleRouter.route(u)?.tool == .browserOpen, "\(u)")
        }
    }

    @Test("Full screen stays as the YouTube player's own f key, under music and video — window full screen is gone")
    func fullscreen() {
        for u in ["Full screen the video", "make it full screen", "exit full screen", "видео на весь экран"] {
            #expect(RuleRouter.route(u) == Intent(tool: .musicControl, args: ["fullscreen"]), "\(u)")
        }
        #expect(Intent(tool: .musicControl, args: ["fullscreen"]).guarded(for: "full screen please").tool == .musicControl)
    }
}

@Suite("AppleScript quoting")
struct QuotingTests {
    @Test("Quotes in the dictated text can't break out of the AppleScript string")
    func quotingIsSafe() {
        #expect(ScriptActions.quoted(#"say "hi" \ bye"#) == #""say \"hi\" \\ bye""#)
    }
}

@Suite("Dictation polish")
struct DictationPolishTests {
    @Test("'Make it louder' is the volume, not a text edit")
    func volumeIsNotEdit() {
        #expect(RuleRouter.route("Make it louder")?.tool == .volumeSet)
        #expect(RuleRouter.route("make it quieter")?.tool == .volumeSet)
    }

    @Test("A polished dictation may drop fillers but never a number, and never balloon or shrink the text")
    func polishFaithful() {
        let said = "um so the meeting is at 5 and uh the budget is 120 000"
        #expect(CommandBrain.faithful("So the meeting is at 5, and the budget is 120 000.", to: said))
        #expect(!CommandBrain.faithful("The meeting is at 6, and the budget is 120 000.", to: said))
        #expect(!CommandBrain.faithful("Meeting at 5, 120 000.", to: said))
        #expect(!CommandBrain.faithful("", to: said))
    }

    @Test("Polish level persists; Raw is the default — dictated words stay on this Mac until the user picks an AI level")
    @MainActor func polishSetting() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = AppSettings(defaults: defaults)
        #expect(a.dictationPolish == .raw)
        // No app is preset to a level that sends text to the AI (Mail's Polished went on 2026-12-14).
        #expect(AppSettings.defaultAppStyles.values.allSatisfy { $0 == .raw })
        #expect(a.polish(for: "com.apple.mail") == .raw)
        a.dictationPolish = .polished
        #expect(AppSettings(defaults: defaults).dictationPolish == .polished)
    }
}

@Suite("Owner's 2026-11-13 11:12 session")
struct OwnerElevenTwelveTests {
    @Test("Talking about a site doesn't open it — the model's 'open' needs an action word from the user")
    func talkingIsNotOpening() {
        #expect(Intent(tool: .browserOpen, args: ["my.telegram.org"]).guarded(for: "На сайт Майтелеграм точка орг.").tool
                == .answer)
        #expect(Intent(tool: .browserOpen, args: ["youtube.com"]).guarded(for: "Открой ютуб").tool == .browserOpen)
        #expect(Intent(tool: .webSearch, args: ["api id"]).guarded(for: "API ID").tool == .answer)
        #expect(Intent(tool: .webSearch, args: ["cats"]).guarded(for: "search for cats").tool == .webSearch)
    }

    @Test("my.telegram.org said aloud is that page, not Telegram Web")
    func myTelegram() {
        #expect(SiteResolver.url(for: "майтелеграм точка орг")?.host == "my.telegram.org")
        #expect(SiteResolver.url(for: "my telegram org")?.host == "my.telegram.org")
        #expect(SiteResolver.url(for: "telegram")?.host == "web.telegram.org")
    }
}

@Suite("Dictation memory")
struct DictationMemoryTests {
    @Test("Only the last few dictations are kept (RAM only), for ⌃⌘V to type the last one again")
    @MainActor func keepsLastFew() {
        let h = DictationHistory()
        let t = Date(timeIntervalSince1970: 5000)
        for i in 0..<9 { h.add("d\(i)", app: "x", at: t) }
        #expect(h.items.count == DictationHistory.keep)
        #expect(h.last?.text == "d8")
        h.add("", app: "x", at: t)
        #expect(h.last?.text == "d8")  // nothing dictated is not a dictation
    }
}

@Suite("Aethera knows itself")
struct SelfKnowledgeTests {
    @Test("Talking about Aethera itself is recognised; it never goes to the battery command (12:01)")
    func aboutAethera() {
        #expect(Conversation.isAboutAethera("Bro, we are talking about you. You need to know full info about yourself."))
        #expect(Conversation.isAboutAethera("Что ты умеешь?"))
        #expect(!Conversation.isAboutAethera("How much battery do I have?"))
        #expect(SelfKnowledge.full.contains("send messages or emails"))  // what it can't do is part of knowing itself
        #expect(SelfKnowledge.full.contains("file shelf"))
    }
}

@Suite("Aethera's self-knowledge stays current by itself")
struct SelfKnowledgeCurrentTests {
    @Test("Every tool Aethera has is in what it says it can do — a new tool can't be forgotten")
    func everyTool() {
        let all = SelfKnowledge.tools
        for tool in Tool.allCases where tool != .answer {
            let first = tool.promptDescription.split(separator: ".").first.map(String.init) ?? ""
            #expect(all.contains(first.trimmingCharacters(in: .whitespaces)), "\(tool.rawValue)")
        }
        #expect(!all.contains("args:"))
    }

    @Test("What it can't do is said plainly, so 'can you call mom?' gets an honest no")
    func limits() {
        #expect(SelfKnowledge.full.contains("make phone calls"))
        #expect(SelfKnowledge.full.contains("passwords"))
    }

    @Test("'Can you …?' questions are recognised in both languages")
    func ability() {
        #expect(Conversation.isAbilityQuestion("Can you send Telegram messages?"))
        #expect(Conversation.isAbilityQuestion("А ты умеешь читать почту?"))
        #expect(!Conversation.isAbilityQuestion("Open YouTube"))
    }
}

@Suite("Owner's 2026-11-13 14:15 session")
struct OwnerFourteenTests {
    @Test("'Open Spotify and play music' plays in the Spotify app — it opened the website before")
    func spotifyApp() {
        #expect(RuleRouter.route("Open Spotify and play music in Spotify.") == Intent(tool: .musicControl, args: ["play"]))
        #expect(RuleRouter.route("Открой спотифай и включи музыку")?.tool == .musicControl)
        #expect(RuleRouter.route("Open YouTube and play lo-fi")?.tool != .musicControl)  // YouTube has no app
        #expect(RuleRouter.route("Open Telegram")?.args.first == "Telegram")
    }
}
