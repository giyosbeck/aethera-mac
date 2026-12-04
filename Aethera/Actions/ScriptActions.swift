import AppKit

/// Computer use, layer 2: apps that speak AppleScript (Safari/Chrome tabs, Notes, Mail) and the user's own
/// Shortcuts. Each app asks once for Automation permission (macOS prompt) the first time Aethera uses it.
/// Returns plain FACTS for the speaking model.
enum ScriptActions {
    private static let queue = DispatchQueue(label: "uz.aethera.applescript", qos: .userInitiated)

    /// Runs AppleScript in an `osascript` child process with a time limit; returns the result text or an error
    /// message. In-process NSAppleScript on one serial queue could hang forever on a busy Mail (−600 / no reply) and
    /// every later tab, note and mail command waited behind it (macos-automator-mcp runs osascript with a timeout for
    /// the same reason). macOS still asks for Automation as Aethera: the child's responsible process is the app.
    static func run(_ source: String, timeout: TimeInterval = 6) async -> (output: String?, error: String?) {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-"]  // the script comes on stdin: no quoting, no length limit
                let input = Pipe(), out = Pipe(), err = Pipe()
                p.standardInput = input
                p.standardOutput = out
                p.standardError = err
                do { try p.run() } catch {
                    cont.resume(returning: (nil, "osascript did not start"))
                    return
                }
                input.fileHandleForWriting.write(Data(source.utf8))
                try? input.fileHandleForWriting.close()
                let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
                let stdout = out.fileHandleForReading.readDataToEndOfFile()
                let stderr = err.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                kill.cancel()
                if p.terminationReason == .uncaughtSignal {
                    cont.resume(returning: (nil, "timed out after \(Int(timeout)) s"))
                    return
                }
                let text = String(decoding: stdout, as: UTF8.self).trimmingCharacters(in: .newlines)
                let message = String(decoding: stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                cont.resume(returning: p.terminationStatus == 0 ? (text, nil) : (nil, message.isEmpty ? "failed" : message))
            }
        }
    }

    /// Text inside an AppleScript string literal.
    static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // MARK: - Browser tabs

    /// The browser to talk to: the one in front, else Chrome if running, else Safari.
    @MainActor static func browser() -> String {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if front == "com.google.Chrome" { return "Google Chrome" }
        if front == "com.apple.Safari" { return "Safari" }
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        return running.contains("com.google.Chrome") ? "Google Chrome" : "Safari"
    }

    /// list / current / close / switch <words>.
    @MainActor static func tabs(_ action: String, _ target: String) async -> String {
        let app = browser()
        let chrome = app == "Google Chrome"
        let current = chrome ? "active tab of front window" : "current tab of front window"
        switch action.lowercased() {
        case "current":
            let r = await run("tell application \"\(app)\" to return (title of \(current)) & \" | \" & (URL of \(current))")
            return r.output.map { "Current page: \($0)." } ?? "No page open in \(app)."
        case "close":
            let r = await run("tell application \"\(app)\" to close \(current)")
            return r.error == nil ? "Closed the current tab in \(app)." : "Couldn't close the tab in \(app)."
        case "switch":
            let words = FileFinder.keywords(target).map(FileFinder.stem)
            guard !words.isEmpty else { return "Which tab?" }
            let test = words.map { "(t contains \(quoted($0)))" }.joined(separator: " and ")
            let script = chrome
                ? """
                tell application "Google Chrome"
                  repeat with w in windows
                    set i to 0
                    repeat with tb in tabs of w
                      set i to i + 1
                      set t to (title of tb) as string
                      ignoring case
                        if \(test) then
                          set active tab index of w to i
                          set index of w to 1
                          activate
                          return t
                        end if
                      end ignoring
                    end repeat
                  end repeat
                end tell
                return ""
                """
                : """
                tell application "Safari"
                  repeat with w in windows
                    repeat with tb in tabs of w
                      set t to (name of tb) as string
                      ignoring case
                        if \(test) then
                          set current tab of w to tb
                          set index of w to 1
                          activate
                          return t
                        end if
                      end ignoring
                    end repeat
                  end repeat
                end tell
                return ""
                """
            let r = await run(script)
            if let t = r.output, !t.isEmpty { return "Switched to the tab \(t)." }
            return "No open tab matches \(words.joined(separator: " "))."
        default:  // list
            let titleProp = chrome ? "title" : "name"
            let r = await run("""
                set out to ""
                tell application "\(app)"
                  repeat with w in windows
                    repeat with tb in tabs of w
                      set out to out & (\(titleProp) of tb) & linefeed
                    end repeat
                  end repeat
                end tell
                return out
                """)
            let titles = (r.output ?? "").split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            if titles.isEmpty { return "No tabs open in \(app)." }
            return "\(titles.count) tabs open in \(app): " + titles.prefix(5).joined(separator: "; ") + "."
        }
    }

    // MARK: - Notes, Mail

    static func createNote(_ text: String) async -> String {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return "The note was empty, so nothing was saved." }
        let r = await run("tell application \"Notes\" to make new note with properties {body:\(quoted(body))}")
        return r.error == nil ? "Saved a note in Notes: \(body.prefix(60))." : "Couldn't save the note — Notes may need permission."
    }

    /// Newest 3 messages in the Mail inbox: sender and subject. Read-only.
    static func latestMail() async -> String {
        // Mail may have to launch and load the inbox first.
        let r = await run("""
            set out to ""
            tell application "Mail"
              set n to count of messages of inbox
              if n is 0 then return ""
              set k to 3
              if n < k then set k to n
              repeat with i from 1 to k
                set m to message i of inbox
                set out to out & (extract name from sender of m) & ": " & (subject of m) & linefeed
              end repeat
            end tell
            return out
            """, timeout: 15)
        if let e = r.error {
            if e.contains("Not authorized") || e.contains("-1743") { return "Mail needs permission first." }
            return e.hasPrefix("timed out") ? "Mail didn't answer in time." : "Couldn't read Mail."
        }
        let lines = (r.output ?? "").split(separator: "\n").map(String.init)
        // Where it came from goes in the facts — without it the model invented "from your PC" (owner 14:18).
        return lines.isEmpty ? "The inbox of the Mail app on this Mac is empty."
            : "Latest mail in the Mail app on this Mac (not Gmail): " + lines.joined(separator: "; ") + "."
    }

    // MARK: - Sending (only ever called after the user's spoken yes — see AssistantTurns)

    /// Subject for a dictated email: its first words.
    static func subject(for text: String) -> String {
        let words = text.split(separator: " ").prefix(6).joined(separator: " ")
        return words.count < text.count ? words + "…" : words
    }

    static func sendMail(to address: String, text: String) async -> String {
        let r = await run("""
            tell application "Mail"
              set m to make new outgoing message with properties {subject:\(quoted(subject(for: text))), content:\(quoted(text)), visible:false}
              tell m to make new to recipient at end of to recipients with properties {address:\(quoted(address))}
              send m
            end tell
            return "ok"
            """, timeout: 20)
        if let e = r.error {
            return e.contains("-1743") || e.contains("Not authorized") ? "Mail needs permission first, so nothing was sent."
                : "The email to \(address) was not sent: Mail reported an error."
        }
        return "Sent the email to \(address)."
    }

    /// iMessage (or SMS through the iPhone) from the Messages app.
    static func sendMessage(to handle: String, text: String) async -> String {
        let r = await run("""
            tell application "Messages"
              set s to 1st account whose service type = iMessage
              send \(quoted(text)) to participant \(quoted(handle)) of s
            end tell
            return "ok"
            """, timeout: 15)
        if let e = r.error {
            return e.contains("-1743") || e.contains("Not authorized") ? "Messages needs permission first, so nothing was sent."
                : "The message to \(handle) was not sent: Messages reported an error."
        }
        return "Sent the message to \(handle)."
    }

    // MARK: - Shortcuts

    /// The user's shortcut whose name best matches what was said (exact, then contains).
    static func shortcutNames() async -> [String] {
        await withCheckedContinuation { cont in
            queue.async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                p.arguments = ["list"]
                let pipe = Pipe()
                p.standardOutput = pipe
                do { try p.run() } catch { cont.resume(returning: []); return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                cont.resume(returning: String(decoding: data, as: UTF8.self)
                    .split(separator: "\n").map(String.init).filter { !$0.isEmpty })
            }
        }
    }

    static func bestShortcut(_ spoken: String, among names: [String]) -> String? {
        let want = spoken.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if let exact = names.first(where: { $0.lowercased() == want }) { return exact }
        let words = Set(want.split(separator: " ").map(String.init))
        return names.first { name in
            let n = Set(name.lowercased().split(separator: " ").map(String.init))
            return !words.isEmpty && words.isSubset(of: n)
        }
    }

    static func runShortcut(_ spoken: String) async -> String {
        let names = await shortcutNames()
        guard let name = bestShortcut(spoken, among: names) else {
            return names.isEmpty ? "No shortcuts found on this Mac." : "No shortcut called \(spoken)."
        }
        let ok: Bool = await withCheckedContinuation { cont in
            queue.async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
                p.arguments = ["run", name]
                do { try p.run(); p.waitUntilExit(); cont.resume(returning: p.terminationStatus == 0) }
                catch { cont.resume(returning: false) }
            }
        }
        return ok ? "Ran the shortcut \(name)." : "The shortcut \(name) failed."
    }
}
