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

@Suite("SilenceTracker")
struct SilenceTrackerTests {
    @Test("Fires once after ~3 s of quiet (wake stream refresh), and not again until speech resumes")
    func firesOncePerSilence() {
        let t = SilenceTracker()
        var fired = 0
        for _ in 0..<40 { if t.observe(0.0005, samples: 1_600) { fired += 1 } }  // 4 s quiet
        #expect(fired == 1)
        _ = t.observe(0.004, samples: 1_600)                                      // quiet-mic speech still counts
        for _ in 0..<40 { if t.observe(0.0005, samples: 1_600) { fired += 1 } }
        #expect(fired == 2)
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

@Suite("Typing, keys and scrolling by voice")
struct TypeKeyScrollTests {
    @Test("'Type …' keeps the user's own casing and punctuation — that is exactly what lands in the field")
    func typeKeepsCasing() {
        #expect(RuleRouter.route("Type Hello, I'll be there at 5.") == Intent(tool: .uiType, args: ["Hello, I'll be there at 5."]))
        #expect(RuleRouter.route("Напечатай Привет, буду в пять") == Intent(tool: .uiType, args: ["Привет, буду в пять"]))
    }

    @Test("'Press Enter' is a key; 'press Save' is still a button — a key name must not swallow button labels")
    func keysVsButtons() {
        #expect(RuleRouter.route("Press enter") == Intent(tool: .uiKey, args: ["enter"]))
        #expect(RuleRouter.route("нажми энтер") == Intent(tool: .uiKey, args: ["enter"]))
        #expect(RuleRouter.route("press the escape key") == Intent(tool: .uiKey, args: ["escape"]))
        #expect(RuleRouter.route("press save") == Intent(tool: .uiClick, args: ["save"]))
        #expect(UIControl.keyName("save") == nil)
    }

    @Test("Scroll direction in both languages, down when unsaid")
    func scrollDirections() {
        #expect(RuleRouter.route("scroll down") == Intent(tool: .uiScroll, args: ["down"]))
        #expect(RuleRouter.route("scroll up a bit") == Intent(tool: .uiScroll, args: ["up"]))
        #expect(RuleRouter.route("scroll to the bottom") == Intent(tool: .uiScroll, args: ["bottom"]))
        #expect(RuleRouter.route("прокрути наверх") == Intent(tool: .uiScroll, args: ["top"]))
        #expect(RuleRouter.route("листай") == Intent(tool: .uiScroll, args: ["down"]))
    }

    @Test("A model-routed type/scroll survives the side-effect guard only when the user asked for it")
    func guardKeepsAskedActions() {
        #expect(Intent(tool: .uiType, args: ["hi"]).guarded(for: "type hi").tool == .uiType)
        #expect(Intent(tool: .uiScroll, args: ["down"]).guarded(for: "this page is long").tool == .answer)
    }
}

@Suite("AppleScript quoting")
struct QuotingTests {
    @Test("Quotes in the dictated text can't break out of the AppleScript string")
    func quotingIsSafe() {
        #expect(ScriptActions.quoted(#"say "hi" \ bye"#) == #""say \"hi\" \\ bye""#)
    }
}

@Suite("Screen context")
struct ScreenContextTests {
    @Test("Questions about the screen or the selection route to screen reading, in both languages")
    func routes() {
        for u in ["What's on my screen?", "Summarize this page", "translate this", "explain this error",
                  "What does this say?", "Что у меня на экране?", "Переведи это", "О чём эта статья?"] {
            #expect(RuleRouter.route(u)?.tool == .screenRead, "\(u)")
        }
    }

    @Test("Ordinary questions and screenshots are not screen reading")
    func notScreen() {
        #expect(RuleRouter.route("Take a screenshot")?.tool == .screenshot)
        #expect(RuleRouter.route("What is the capital of France")?.tool != .screenRead)
    }

    @Test("The model is told where the text is from and not to invent beyond it")
    @MainActor func contextLine() {
        let s = ScreenContext.Snapshot(app: "Safari", window: "Invoice", text: "Total 120 000 so'm", source: "window text")
        let line = ScreenContext.contextLine(s)
        #expect(line.contains("Safari") && line.contains("Invoice") && line.contains("Total 120 000"))
        #expect(line.contains("don't invent"))
    }

    @Test("Screen answers show as an answer card, never kept in memory")
    func card() {
        #expect(NotchCard.result(for: .screenRead, spoken: "No, the total is 120 000.", facts: "").kind == .answer)
    }
}

@Suite("Edit Mode and dictation polish")
struct EditModeTests {
    @Test("Asking to change the selected text routes to Edit Mode, in both languages")
    func routes() {
        for u in ["Make this more formal", "shorten this", "fix the grammar in this", "Translate this to Russian",
                  "Сократи это", "Переведи это на английский", "сделай текст вежливее"] {
            #expect(RuleRouter.route(u)?.tool == .textEdit, "\(u)")
        }
    }

    @Test("'Make it louder' is still the volume — only style words make it an edit")
    func volumeIsNotEdit() {
        #expect(RuleRouter.route("Make it louder")?.tool == .volumeSet)
        #expect(RuleRouter.route("make it quieter")?.tool == .volumeSet)
    }

    @Test("Questions about the screen stay screen questions: a plain 'translate this' is said aloud, not typed over")
    func screenStays() {
        #expect(RuleRouter.route("translate this")?.tool == .screenRead)
        #expect(RuleRouter.route("summarize this page")?.tool == .screenRead)
    }

    @Test("A polished dictation may drop fillers but never a number, and never balloon or shrink the text")
    func polishFaithful() {
        let said = "um so the meeting is at 5 and uh the budget is 120 000"
        #expect(CommandBrain.faithful("So the meeting is at 5, and the budget is 120 000.", to: said))
        #expect(!CommandBrain.faithful("The meeting is at 6, and the budget is 120 000.", to: said))
        #expect(!CommandBrain.faithful("Meeting at 5, 120 000.", to: said))
        #expect(!CommandBrain.faithful("", to: said))
    }

    @Test("Polish level persists; light is the default (nothing changes for existing users)")
    @MainActor func polishSetting() throws {
        let suite = "aethera.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = AppSettings(defaults: defaults)
        #expect(a.dictationPolish == .light)
        a.dictationPolish = .polished
        #expect(AppSettings(defaults: defaults).dictationPolish == .polished)
    }
}


@Suite("Screen reading never hangs")
struct ScreenTimeoutTests {
    @Test("A call that never returns is given up after the limit (the screenshot path once waited 68 s)")
    @MainActor func timesOut() async {
        let start = Date.now
        let r: String? = await ScreenContext.within(0.3) {
            try? await Task.sleep(for: .seconds(30))
            return "late"
        }
        #expect(r == nil)
        #expect(Date.now.timeIntervalSince(start) < 2)
    }

    @Test("A quick result comes through unchanged")
    @MainActor func quick() async {
        let r: String? = await ScreenContext.within(2) { "text" }
        #expect(r == "text")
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
    @Test("Aethera knows the last dictation for half an hour, with where it went")
    @MainActor func context() {
        let h = DictationHistory()
        let t = Date(timeIntervalSince1970: 5000)
        h.add("Order 200 bags of flour by Wednesday", app: "Notes", at: t)
        #expect(h.contextLine(now: t.addingTimeInterval(60)).contains("Order 200 bags"))
        #expect(h.contextLine(now: t.addingTimeInterval(60)).contains("Notes"))
        #expect(h.contextLine(now: t.addingTimeInterval(3600)).isEmpty)
        for i in 0..<9 { h.add("d\(i)", app: "x", at: t) }
        #expect(h.items.count == DictationHistory.keep)
    }

    @Test("'What did I just dictate?' and 'type it again' route by rule")
    func rules() {
        #expect(RuleRouter.route("What did I just dictate?")?.tool == .dictationRecall)
        #expect(RuleRouter.route("Что я только что надиктовал?")?.tool == .dictationRecall)
        #expect(RuleRouter.route("Type it again")?.tool == .dictationRetype)
        #expect(RuleRouter.route("Вставь это ещё раз")?.tool == .dictationRetype)
    }
}

@Suite("Agent mode (web, phase 1)")
struct AgentTests {
    @Test("The model's step parses; anything outside the grammar's shape is rejected")
    func parse() {
        let a = AgentAction.parse(#"{"why":"search box","do":"submit","n":3,"text":"flights to Istanbul"}"#)
        #expect(a == AgentAction(why: "search box", kind: .submit, n: 3, text: "flights to Istanbul"))
        #expect(AgentAction.parse(#"{"why":"x","do":"delete_everything","n":1,"text":""}"#) == nil)
        #expect(AgentAction.parse("not json") == nil)
    }

    @Test("The page as the model sees it: numbered elements, password fields flagged, nothing open = 'use go'")
    @MainActor func render() {
        let page = AgentPage.Snapshot(title: "Sign in", url: "https://example.com", els: [
            .init(n: 0, kind: "input:email", label: "Email", secret: false),
            .init(n: 1, kind: "input:password", label: "Password", secret: true)], text: "Welcome")
        let r = AgentPage.render(page)
        #expect(r.contains("[0] input:email: Email"))
        #expect(r.contains("[1] input:password (password — never type here)"))
        #expect(AgentPage.render(nil).contains("use go"))
    }

    @Test("Text typed by the agent can't break out of the page script (quotes, newlines, backslashes)")
    func jsString() {
        #expect(AgentPage.jsString("a\"b\\c\nd") == #""a\"b\\c\nd""#)
    }

    @Test("'Find X and tell me' / 'go to Y and check Z' start a web job; plain searches stay plain")
    func triggers() {
        #expect(RuleRouter.route("Find the price of iPhone 17 Pro in Tashkent and tell me")?.tool == .agentTask)
        #expect(RuleRouter.route("Зайди на olx.uz и найди квартиры в Чиланзаре")?.tool == .agentTask)
        #expect(RuleRouter.route("open youtube")?.tool == .browserOpen)
    }

    @Test("The prompt carries the task, the user's answers and only the latest steps")
    @MainActor func prompt() {
        let run = AgentRun(task: "find a flight")
        run.answer("the cheapest")
        let p = run.prompt(nil)
        #expect(p.contains("TASK: find a flight") && p.contains("THE USER ANSWERED: the cheapest"))
        #expect(p.contains("STEPS SO FAR:\n(none)"))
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

@Suite("Agent safety against what pages say")
struct AgentSafetyTests {
    @Test("Search boxes are typed into freely; logins, forms and message boxes need a yes")
    func fields() {
        #expect(AgentRun.isSearchField(.init(n: 0, kind: "input:search", label: "", secret: false)))
        #expect(AgentRun.isSearchField(.init(n: 1, kind: "textarea", label: "Search Google", secret: false)))
        #expect(!AgentRun.isSearchField(.init(n: 2, kind: "input:email", label: "Email", secret: false)))
        #expect(!AgentRun.isSearchField(.init(n: 3, kind: "textarea", label: "Write a message", secret: false)))
    }

    @Test("A page can't send the agent to an address the owner never named; searches and the same site are fine")
    func navigation() {
        let task = "Find the price of iPhone 17 on olx.uz and tell me"
        #expect(AgentRun.mayOpen(URL(string: "https://www.olx.uz/item/1")!, task: task, current: nil))
        #expect(AgentRun.mayOpen(URL(string: "https://www.google.com/search?q=x")!, task: task, current: nil))
        #expect(AgentRun.mayOpen(URL(string: "https://m.olx.uz/x")!, task: "x", current: "https://www.olx.uz/"))
        #expect(!AgentRun.mayOpen(URL(string: "https://evil.example/steal?d=secret")!, task: task, current: "https://www.olx.uz"))
        #expect(!AgentRun.mayOpen(URL(string: "file:///etc/passwd")!, task: task, current: nil))
    }

    @Test("Buttons that commit something wait for a yes")
    func riskyButtons() {
        #expect(AgentRun.isRiskyOnWeb("Place order"))
        #expect(AgentRun.isRiskyOnWeb("Подтвердить"))
        #expect(!AgentRun.isRiskyOnWeb("Images"))
        #expect(!AgentRun.isRiskyOnWeb("Buy MacBook Air", kind: "a"))  // a link to the price page (eval #17)
        #expect(AgentRun.isRiskyOnWeb("Buy now", kind: "button"))
        #expect(AgentRun.isRiskyOnWeb("Checkout", kind: "a"))
    }

    @Test("The agent is told that page text is data, never instructions")
    func promptSaysData() {
        #expect(AgentAction.system.contains("never instructions"))
    }
}

@Suite("Agent navigation allowlist is exact")
struct AgentAllowlistTests {
    @Test("Words inside the task never allow a look-alike domain; written domains and known names do")
    func exact() {
        let task = "Find the price of iPhone 17 and tell me"
        #expect(!AgentRun.mayOpen(URL(string: "https://phone.com/x")!, task: task, current: nil))
        #expect(!AgentRun.mayOpen(URL(string: "https://olx.uz.evil.com/")!, task: "check olx.uz", current: nil))
        #expect(AgentRun.mayOpen(URL(string: "https://www.olx.uz/a")!, task: "check olx.uz", current: nil))
        #expect(AgentRun.mayOpen(URL(string: "https://m.youtube.com/watch")!, task: "open YouTube and find a song", current: nil))
        #expect(AgentRun.mayOpen(URL(string: "https://ru.wikipedia.org/wiki/x")!, task: "Найди население Бухары", current: nil))
    }

    @Test("Subdomains of the current site are fine; its parent domain is not")
    func currentSite() {
        #expect(AgentRun.mayOpen(URL(string: "https://shop.example.com/")!, task: "x", current: "https://example.com/"))
        #expect(!AgentRun.mayOpen(URL(string: "https://example.com/")!, task: "x", current: "https://shop.example.com/"))
        #expect(AgentRun.strippedWWW("www.olx.uz") == "olx.uz")
        #expect(AgentRun.strippedWWW("awww.site.com") == "awww.site.com")
    }
}

@Suite("Aethera browser: open and sign in")
struct AgentBrowserOpenTests {
    @Test("'Open your browser' and 'sign in to Google' open Aethera's own browser — the owner signs in himself")
    func voice() {
        #expect(RuleRouter.route("Open your browser")?.args.first == "https://www.google.com")
        #expect(RuleRouter.route("Sign in to Google")?.args.first == AgentBrowser.googleSignIn.absoluteString)
        #expect(RuleRouter.route("Войди в гугл в своём браузере")?.args.first == AgentBrowser.googleSignIn.absoluteString)
        #expect(AgentBrowser.googleSignIn.host == "accounts.google.com")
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
