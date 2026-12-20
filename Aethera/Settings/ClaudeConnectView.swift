import AppKit
import SwiftUI

/// Settings → Aethera → Subtitles, and onboarding's subtitles step: «Connect to Claude» gives Claude for Mac Aethera's
/// `transcribe_media` tool in one click (ClaudeConnect: backup, merge, other servers untouched); Claude Code gets the
/// one line, which it runs itself when sent with "Connect the Aethera MCP" (owner 2026-12-20: say how to connect both).
struct ClaudeConnectView: View {
    @State private var note: String?
    @State private var connected = ClaudeConnect.isConnected()
    @State private var copied = false
    private let binary = ClaudeConnect.binary()

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            if let binary {
                Text("How to connect Claude").font(Tokens.Text.headline)
                Text("Claude for Mac: press the button, then quit and reopen Claude.")
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
                HStack(spacing: Tokens.Space.s) {
                    Button(connected ? "Connected to Claude" : "Connect to Claude") { connect() }
                        .buttonStyle(BrandButtonStyle(variant: connected ? .secondary : .primary))
                    if let note {
                        Text(note).font(Tokens.Text.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Claude Code: send it this line with “Connect the Aethera MCP”, and it runs it itself. Or paste it in Terminal.")
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Tokens.Space.s) {
                    Text(ClaudeConnect.claudeCodeCommand(binary))
                        .font(Tokens.Text.caption.monospaced()).textSelection(.enabled)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Button(copied ? "Copied" : "Copy") { copy(ClaudeConnect.claudeCodeCommand(binary)) }
                        .buttonStyle(BrandButtonStyle(variant: .secondary))
                }
            } else {
                Text("Move Aethera to the Applications folder first, then connect it to Claude.")
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func connect() {
        do {
            let outcome = try ClaudeConnect.connect()
            connected = true
            note = outcome == .alreadyThere
                ? String(localized: "Already connected. Ask Claude for subtitles of a video.")
                : String(localized: "Done. Quit and reopen Claude, then ask it for subtitles of a video.")
        } catch ClaudeConnect.Failure.invalidConfig {
            note = String(localized: "Claude's settings file isn't valid JSON, so nothing was changed. Fix it in Claude → Settings → Developer.")
        } catch {
            note = String(localized: "Couldn't write Claude's settings file.")
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
    }
}
