import AppKit
import SwiftUI

/// The cloud tier's switch and the user's own Groq key — one component for onboarding and Settings (owner 2026-11-15:
/// "every user gets their own key; add it to settings and onboarding"). The key goes to the Keychain (SecretStore),
/// checked with Groq before it is saved; it is never shown again.
struct CloudKeyForm: View {
    @Bindable var settings: AppSettings
    @State private var draft = ""
    @State private var state: KeyState = .loading

    enum KeyState: Equatable { case loading, none, builtIn, own, checking, rejected }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            StatusPill(text: pill, kind: state == .own || state == .builtIn ? (settings.cloudEnabled ? .ok : .info) : .needed)
            if state == .own || state == .builtIn {
                Toggle("Use the cloud for general questions and simple actions", isOn: $settings.cloudEnabled)
                    .toggleStyle(.switch)
            }
            if state == .own {
                Button("Remove my key") { remove() }
            } else if state != .loading {
                HStack {
                    SecureField("Paste your Groq key (gsk_…)", text: $draft)
                    Button("Save") { save() }.disabled(!draft.hasPrefix("gsk_") || state == .checking)
                }
                Button("Get a free key at console.groq.com") { NSWorkspace.shared.open(CloudModel.keysPage) }
                if state == .rejected {
                    Text("Groq didn't accept this key — copy it again from console.groq.com/keys.")
                        .font(Tokens.Text.caption).foregroundStyle(Tokens.Brand.redline)
                }
            }
            Text("""
                Free, no card: sign in at Groq, create an API key, paste it here. Replies then come in about 0.3 s \
                instead of 1–2 s. Only general questions (with the time and city) and simple results — timers, \
                weather, volume, apps, music, sites — go to Groq. Messages, mail, memory, files and the screen \
                never leave this Mac. No internet or no answer within 1.2 s → the local model answers.
                """)
                .font(Tokens.Text.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .task { await refresh() }
    }

    private var pill: String {
        switch state {
        case .loading, .checking: String(localized: "Checking…")
        case .none, .rejected: String(localized: "No key yet")
        case .builtIn: settings.cloudEnabled ? String(localized: "On — developer key of this build")
            : String(localized: "Off — developer key available")
        case .own: settings.cloudEnabled ? String(localized: "On — your key") : String(localized: "Off — your key is saved")
        }
    }

    private func refresh() async {
        let (own, any) = await Task.detached { (CloudModel.hasOwnKey, CloudModel.key != nil) }.value  // Keychain off main
        state = own ? .own : any ? .builtIn : .none
    }

    private func save() {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        state = .checking
        Task {
            guard await CloudModel.validate(key) else { state = .rejected; return }
            await Task.detached { SecretStore.set(CloudModel.keyName, key) }.value
            draft = ""
            settings.cloudEnabled = true
            state = .own
        }
    }

    private func remove() {
        Task {
            await Task.detached { SecretStore.set(CloudModel.keyName, nil) }.value
            settings.cloudEnabled = false
            await refresh()
        }
    }
}
