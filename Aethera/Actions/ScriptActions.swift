import AppKit

/// Computer use, layer 2: apps that speak AppleScript (Safari/Chrome tabs). Each app asks once for Automation
/// permission (macOS prompt) the first time Aethera uses it.
/// Returns plain FACTS for the speaking model.
enum ScriptActions {

    /// Runs AppleScript in an `osascript` child process with a time limit; returns the result text or an error
    /// message. In-process NSAppleScript on one serial queue could hang forever on a busy Mail (−600 / no reply) and
    /// every later command waited behind it (macos-automator-mcp runs osascript with a timeout for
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
}
