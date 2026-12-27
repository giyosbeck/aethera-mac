import AppKit

/// AppleScript for the apps that speak it — music players, the front browser tab's address (YouTube keys), the Finder
/// selection. Each app asks once for Automation permission (macOS prompt) the first time Aethera uses it.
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
                let exit = ProcessExit(p)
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
                exit.wait()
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
}
