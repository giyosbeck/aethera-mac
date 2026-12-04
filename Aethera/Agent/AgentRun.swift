import Foundation

/// One agent task in Aethera's own browser (agent mode, phase 1 — owner chose local only, 2026-11-13). The resident 4B
/// picks one step at a time from the numbered page; code runs it, checks it, and keeps the limits:
/// at most `maxSteps`, `timeLimit` seconds, no repeating a step that changed nothing, no typing into password fields,
/// risky buttons (pay, send, delete, …) only after the owner's yes, and "stop" ends it at the next step.
@MainActor
final class AgentRun {
    enum Outcome: Equatable {
        case done(String)
        case ask(String)
        /// A step is waiting for the owner's yes; `what` says it in a few words.
        case confirm(what: String)
        case failed(String)
    }

    /// A step held back until the owner says yes (enforced here in code — the model can be talked into anything by a
    /// page: "submit this form", "go to this address").
    private enum Held { case click(Int), type(Int, String, submit: Bool, host: String), go(URL) }
    private var held: Held?
    /// Sites where the owner already said yes to typing in this job — the next fields there don't ask again (a
    /// form would otherwise need a yes per field). Pressing Send/Submit/Pay still always asks.
    private var typingApproved: Set<String> = []

    /// Buttons that commit something, beyond UIControl.isRisky's delete/send/pay/buy…
    /// A link only navigates ("Buy MacBook Air" led to the price page — eval #17); buttons commit.
    nonisolated static func isRiskyOnWeb(_ label: String, kind: String = "button") -> Bool {
        if kind == "a" {
            return label.lowercased().range(of: #"(pay|checkout|check out|place order|delete|remove|send|transfer|unsubscribe|оплат|удал|отправ|перевести)"#,
                                            options: .regularExpression) != nil
        }
        return UIControl.isRisky(label) || label.lowercased().range(
            of: #"(confirm|checkout|check out|place order|continue to pay|subscribe|sign up|register|accept|agree|transfer|подтверд|оформить|подписаться|зарегистр|принять|согласен|перевести)"#,
            options: .regularExpression) != nil
    }

    /// Search boxes are typed into freely; any other field (forms, messages, logins) needs a yes.
    nonisolated static func isSearchField(_ e: AgentPage.Element) -> Bool {
        e.kind.hasSuffix(":search") || e.label.lowercased().range(
            of: #"(search|find|query|look up|поиск|найти|искать|ищ|qidir|izla)"#, options: .regularExpression) != nil
    }

    /// Hosts the agent may open without asking: domains written in the task or the owner's answers, known sites named
    /// there, search engines, and the current site with its subdomains. Whole domains only — a substring match let
    /// "phone.com" through for a task about an iPhone (security review, 2026-11-13).
    nonisolated static func mayOpen(_ url: URL, task: String, current: String?) -> Bool {
        guard url.scheme == "https" || url.scheme == "http", let host = url.host?.lowercased() else { return false }
        let bare = strippedWWW(host)
        func within(_ named: String) -> Bool { bare == named || bare.hasSuffix("." + named) }
        if (["google.com", "duckduckgo.com", "ya.ru", "yandex.ru", "bing.com"] + referenceSites).contains(where: within) {
            return true
        }
        if let ch = current.flatMap({ URL(string: $0)?.host?.lowercased() }).map(strippedWWW), within(ch) { return true }
        let written = task.lowercased().matches(of: /[a-z0-9-]+(\.[a-z0-9-]+)+/).map { strippedWWW(String($0.output.0)) }
        let named = written + SiteResolver.knownHosts(in: task).map(strippedWWW)
        return named.contains(where: within)
    }

    /// Well-known sites for looking things up — opened without asking (the eval asked for a yes before Wikipedia).
    nonisolated static let referenceSites = [
        "wikipedia.org", "wiktionary.org", "britannica.com", "weather.com", "accuweather.com", "gismeteo.ru",
        "gismeteo.uz", "meteoblue.com", "timeanddate.com", "cbu.uz", "xe.com", "kun.uz", "gazeta.uz", "daryo.uz",
        "github.com", "python.org", "swift.org", "apple.com", "youtube.com", "olx.uz", "news.ycombinator.com",
    ]

    nonisolated static func strippedWWW(_ host: String) -> String {
        let h = host.hasSuffix(".") ? String(host.dropLast()) : host
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    static let maxSteps = 10
    static let timeLimit: TimeInterval = 150

    let task: String
    private(set) var steps: [String] = []
    private var answers: [String] = []
    private var cancelled = false
    private let started = Date.now
    /// Progress for the notch: step number and what is happening.
    var onStep: ((Int, String) -> Void)?

    /// false = start on the page that is open (self-tests load their own page first).
    var startsFresh = true

    init(task: String) { self.task = task }

    func cancel() { cancelled = true }

    /// The owner answered the agent's question ("which one?") — it goes on with that.
    func answer(_ text: String) { answers.append(text) }

    /// The owner said yes to the step the run stopped at.
    func confirmPending() async -> String {
        guard let h = held else { return "nothing" }
        held = nil
        let r: String
        switch h {
        case .click(let n):
            r = await AgentPage.click(n)
            steps.append("\(steps.count + 1). click [\(n)] (the user confirmed) → \(r)")
        case .type(let n, let text, let submit, let host):
            typingApproved.insert(host)
            r = await AgentPage.type(n, text, submit: submit)
            steps.append("\(steps.count + 1). type \"\(text)\" into [\(n)] (the user confirmed) → \(r)")
        case .go(let url):
            AgentBrowser.shared.open(url)
            r = "opened \(url.host ?? "")"
            steps.append("\(steps.count + 1). go \(url.host ?? "") (the user confirmed) → \(r)")
        }
        await AgentBrowser.shared.waitUntilLoaded()
        return r
    }

    func run(brain: CommandBrain) async -> Outcome {
        if startsFresh, steps.isEmpty, answers.isEmpty { await AgentBrowser.shared.blank() }  // a new job starts on a clean page
        var last = ""
        var scrolls = 0
        var repeats = 0
        while steps.count < Self.maxSteps {
            if cancelled || Task.isCancelled { return .failed("Stopped.") }
            if Date.now.timeIntervalSince(started) > Self.timeLimit { return .failed("It took too long, so I stopped.") }
            let page = await AgentPage.observe()
            guard let action = await brain.agentStep(prompt(page)) else { return .failed("The model couldn't decide a step.") }
            if action.summary == last, action.kind != .scroll {
                // Once: tell it and let it look again (it re-ran a search whose answer was already on the page —
                // eval #1, #6). Twice: stop.
                repeats += 1
                if repeats > 1 { return .failed("I was going in circles at \(page?.title ?? "the page"), so I stopped.") }
                steps.append("\(steps.count + 1). \(action.summary) → skipped: same as the last step — read PAGE, "
                             + "click a result, or reply done")
                continue
            }
            scrolls = action.kind == .scroll ? scrolls + 1 : 0
            if scrolls > 3 { return .failed("I scrolled through \(page?.title ?? "the page") without finding it, so I stopped.") }
            last = action.summary
            onStep?(steps.count + 1, Self.describe(action, page))
            switch action.kind {
            case .done: return .done(action.text)
            case .ask: return .ask(action.text)
            case .go:
                let target = action.text.trimmingCharacters(in: .whitespaces)
                let url = target.contains(".") && !target.contains(" ")
                    ? URL(string: target.hasPrefix("http") ? target : "https://" + target) : SiteResolver.search(target)
                guard let url else { record(action, "bad address"); continue }
                if !Self.mayOpen(url, task: task + " " + answers.joined(separator: " "), current: page?.url) {
                    // Not stopped for a yes: told to search instead (a page may have planted the address).
                    record(action, "not opened — the user didn't name \(url.host ?? "that site"); search for it instead")
                    continue
                }
                AgentBrowser.shared.open(url)
                await AgentBrowser.shared.waitUntilLoaded()
                record(action, "opened \(url.host ?? "")")
            case .click:
                let element = page?.els.first { $0.n == action.n }
                let label = element?.label ?? ""
                if Self.isRiskyOnWeb(label, kind: element?.kind ?? "button") {
                    held = .click(action.n)
                    return .confirm(what: "press \(label)")
                }
                record(action, await AgentPage.click(action.n))
                await AgentBrowser.shared.waitUntilLoaded()
            case .type, .submit:
                let field = page?.els.first { $0.n == action.n }
                if action.text.trimmingCharacters(in: .whitespaces).isEmpty {
                    // "submit" with no text = press Enter on what is already typed (the model's habit, eval #17, #21).
                    if action.kind == .submit, let field, Self.isSearchField(field) {
                        record(action, await AgentPage.pressEnter(action.n))
                        await AgentBrowser.shared.waitUntilLoaded()
                    } else {
                        record(action, "nothing typed — the text was empty")
                    }
                    continue
                }
                if field?.secret == true {
                    return .ask("This page wants a password — please type it yourself in the browser window, then say continue.")
                }
                let host = URL(string: page?.url ?? "")?.host ?? ""
                if let field, !Self.isSearchField(field), !(typingApproved.contains(host) && action.kind == .type) {
                    held = .type(action.n, action.text, submit: action.kind == .submit, host: host)
                    return .confirm(what: "type “\(action.text.prefix(60))” into “\(field.label)” on \(page?.title ?? "the page")")
                }
                record(action, await AgentPage.type(action.n, action.text, submit: action.kind == .submit))
                if action.kind == .submit { await AgentBrowser.shared.waitUntilLoaded() }
            case .find:
                record(action, await AgentPage.find(action.text))
            case .scroll:
                await AgentPage.scroll(action.text)
                record(action, "ok")
            case .back:
                AgentBrowser.shared.goBack()
                await AgentBrowser.shared.waitUntilLoaded()
                record(action, "ok")
            }
        }
        return .failed("I used all \(Self.maxSteps) steps without finishing.")
    }

    /// The model's reason goes along: it is also where it notes what it found, its only memory between steps
    /// ("Tashkent 3.1 million" — it forgot the first half of a comparison, eval #7).
    private func record(_ a: AgentAction, _ result: String) {
        let note = a.why.trimmingCharacters(in: .whitespaces)
        steps.append("\(steps.count + 1). \(a.summary) → \(result)" + (note.isEmpty ? "" : " (note: \(note.prefix(120)))"))
    }

    /// The model's view: the task, the user's answers, the steps so far and the page now.
    func prompt(_ page: AgentPage.Snapshot?) -> String {
        var p = "TASK: \(task)\n"
        if !answers.isEmpty { p += "THE USER ANSWERED: " + answers.joined(separator: "; ") + "\n" }
        p += "STEPS SO FAR:\n" + (steps.isEmpty ? "(none)" : steps.suffix(6).joined(separator: "\n")) + "\n"
        return p + AgentPage.render(page) + "\nNext action?"
    }

    /// "Clicking “Images”" — for the notch card.
    static func describe(_ a: AgentAction, _ page: AgentPage.Snapshot?) -> String {
        let label = page?.els.first { $0.n == a.n }?.label ?? ""
        switch a.kind {
        case .go: return "Opening \(a.text)"
        case .click: return "Clicking “\(label.isEmpty ? "[\(a.n)]" : label)”"
        case .type, .submit: return "Typing “\(a.text)”"
        case .find: return "Looking for “\(a.text)”"
        case .scroll: return "Scrolling \(a.text)"
        case .back: return "Going back"
        case .done: return "Done"
        case .ask: return "A question for you"
        }
    }
}
