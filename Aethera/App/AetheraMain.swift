import Foundation

/// The process's entry point. `Aethera --mcp` is Claude's local MCP server (MCPServer, owner 2026-12-20): it branches off
/// here, before any app starts — no notch, no menu bar item, no updater, login item, clean-up or Keychain, nothing
/// written to the settings. Every other launch is the app (and a non-`--selftest` flag still starts a normal Aethera).
@main
enum AetheraMain {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().contains("--mcp") { MCPServer.runStdio() }
        AetheraApp.main()
    }
}
