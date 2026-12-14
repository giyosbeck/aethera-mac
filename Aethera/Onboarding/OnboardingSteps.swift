import SwiftUI

/// Onboarding → Your language: the same choice as Settings → General → Language, plus what Uzbek is answered in
/// (Aethera can't speak Uzbek yet — HQ research/aethera-mac/uzbek-tts-tadqiqot.html).
struct LanguageChoice: View {
    @Bindable var settings: AppSettings
    /// tinyasr's models hear every language since Parakeet went (2026-12-04): without them nothing is heard.
    private let speechReady = SpeechEngine.tinyasr

    var body: some View {
        VStack(spacing: Tokens.Space.m) {
            VStack(spacing: 0) {
                ForEach(AppSettings.AssistantLanguage.allCases) { language in
                    ChoiceRow(title: language.title, detail: detail(language), isSelected: settings.language == language) {
                        settings.language = language
                    }
                    Divider()
                }
            }
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: Tokens.Space.s))
            if settings.language.usesUzbek {
                Picker("Uzbek is answered in", selection: $settings.uzbekReply) {
                    ForEach(AppSettings.UzbekReply.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
        }
    }

    private func detail(_ language: AppSettings.AssistantLanguage) -> String {
        guard speechReady else { return String(localized: "Needs Telegram's speech models on this Mac (scripts/build-tinyasr.sh)") }
        return switch language {
        case .russian: String(localized: "Speak, dictate and hear answers in Russian")
        case .english: String(localized: "Speak, dictate and hear answers in English")
        case .uzbek: String(localized: "Speak and dictate in Uzbek; answers come in Russian or English")
        case .automatic: String(localized: "Any of the three — each phrase is checked, a little slower")
        }
    }
}

/// Onboarding → Connect: Telegram, Gmail and Aethera's own browser. The owner signs in himself — on Telegram's
/// login page in the Aethera window, in Google's account picker, in the browser — nothing is typed for him.
struct OnboardingConnectStep: View {
    let gmailConnected: Bool
    let telegram: TelegramService
    let onOpen: (AppSection) -> Void
    let onGmailChange: () -> Void
    @State private var signingIn = false
    @State private var problem: String?

    var body: some View {
        OnboardingStep(symbol: "link", title: "Connect your accounts",
                       text: "Optional. Once connected, Aethera reads, searches and sends for you — by voice or from its window. You sign in yourself, and the sign-in stays on this Mac; what a request needs goes to your AI.") {
            VStack(spacing: 0) {
                telegramRow
                Divider()
                gmailRow
                Divider()
                ConnectRow(symbol: "safari", title: "Aethera's browser",
                           detail: "Research and lookups search here. Signed in to Google, you get fewer “are you human” checks — those always come to you.",
                           status: StatusPill(text: String(localized: "Ready"), kind: .ok)) {
                    Button("Open") { onOpen(.browser) }.buttonStyle(BrandButtonStyle(variant: .secondary))
                }
            }
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: Tokens.Space.s))
            if let problem {
                Text(problem).font(Tokens.Text.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var telegramRow: some View {
        let detail: LocalizedStringKey = "Hear new messages and answer by voice. Scan a QR code with Telegram on your phone."
        switch telegram.state {
        case .ready(let name):
            ConnectRow(symbol: "paperplane.fill", title: "Telegram", detail: detail,
                       status: StatusPill(text: String(localized: "Connected — \(name)"), kind: .ok)) { EmptyView() }
        case .notConfigured:
            ConnectRow(symbol: "paperplane.fill", title: "Telegram", detail: detail,
                       status: StatusPill(text: String(localized: "Not in this build yet"), kind: .info)) { EmptyView() }
        default:
            ConnectRow(symbol: "paperplane.fill", title: "Telegram", detail: detail,
                       status: TelegramService.hasSession ? StatusPill(text: String(localized: "Connected before — reconnects when used"), kind: .ok)
                           : StatusPill(text: String(localized: "Not connected"), kind: .info)) {
                if !TelegramService.hasSession {
                    Button("Connect") { onOpen(.telegram) }.buttonStyle(BrandButtonStyle(variant: .secondary))
                }
            }
        }
    }

    private var gmailRow: some View {
        ConnectRow(symbol: "envelope.fill", title: "Gmail",
                   detail: "Read, search, summarize and send mail. Pick your account in Google's own window.",
                   status: gmailConnected ? StatusPill(text: String(localized: "Connected"), kind: .ok)
                       : StatusPill(text: String(localized: "Not connected"), kind: .info)) {
            if !gmailConnected {
                if GmailDirect.googleAvailable {
                    Button(signingIn ? "Waiting for Google…" : "Sign in") { signIn() }
                        .buttonStyle(BrandButtonStyle(variant: .secondary)).disabled(signingIn)
                } else {
                    Button("Set up") { onOpen(.mail) }.buttonStyle(BrandButtonStyle(variant: .secondary))
                }
            }
        }
    }

    private func signIn() {
        signingIn = true
        problem = nil
        Task {
            problem = await GmailDirect.signInWithGoogle()
            signingIn = false
            onGmailChange()
        }
    }
}

/// Onboarding → Calendar, reminders and contacts: each optional, each with its own system prompt.
struct OnboardingPersonalStep: View {
    let granted: Set<Permissions.Personal>
    let onAllow: (Permissions.Personal) -> Void

    var body: some View {
        OnboardingStep(symbol: "person.crop.circle.badge.checkmark", title: "Calendar and contacts",
                       text: "Optional — your calendar, reminders and contacts. Aethera reads them only for what you ask, and what a reply needs goes to your AI.") {
            VStack(spacing: 0) {
                row(.calendar, symbol: "calendar", title: "Calendar",
                    detail: "Your next meeting in the notch; “what's on today?”, “add a call tomorrow at 10”.")
                Divider()
                row(.reminders, symbol: "checklist", title: "Reminders",
                    detail: "“Remind me to call Ali at 5” lands in the Reminders app (and on your iPhone if it syncs).")
                Divider()
                row(.contacts, symbol: "person.2.fill", title: "Contacts",
                    detail: "Say a name — Aethera finds the number or address to message or call.")
            }
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: Tokens.Space.s))
        }
    }

    private func row(_ p: Permissions.Personal, symbol: String, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        let ok = granted.contains(p)
        return ConnectRow(symbol: symbol, title: title, detail: detail,
                          status: StatusPill(text: ok ? String(localized: "Allowed") : String(localized: "Not allowed"),
                                             kind: ok ? .ok : .info)) {
            if !ok {
                Button("Allow") { onAllow(p) }.buttonStyle(BrandButtonStyle(variant: .secondary))
            }
        }
    }
}

/// Onboarding → Notes: recording a call needs the Mac's own sound (macOS "Screen & System Audio Recording"), and
/// the others must know they are recorded. macOS has no way to read that permission back, so the step says it was
/// asked rather than showing a green "allowed" it can't know.
struct OnboardingNotesStep: View {
    let asked: Bool
    let onAsk: () -> Void

    var body: some View {
        OnboardingStep(symbol: "waveform.badge.mic", title: "Notes of calls and meetings",
                       text: "Say “Aethera, take notes” or press the notes button beside “Talk to Aethera” in the notch: your microphone is you, what the Mac plays is the others. You get a transcript (made on this Mac), a summary and action items (by your AI). Drop a recording on the notch to transcribe it too.") {
            StatusPill(text: asked ? String(localized: "Asked — choose Allow if macOS showed a prompt")
                                   : String(localized: "Not asked yet"),
                       kind: .info)  // the wake-word filter may have asked already — no way to read it, so no red
            Text("Always tell the other people on the call that you are recording it — in many places that is the law.")
                .font(Tokens.Text.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        } actions: {
            Button(asked ? "Ask again" : "Allow the Mac's sound") { onAsk() }.buttonStyle(BrandButtonStyle())
            Button("Open settings") { SystemLinks.openSystemAudio() }.buttonStyle(BrandButtonStyle(variant: .secondary))
        }
    }
}

/// One account row: icon, name, what it gives, its status, and the action that connects it.
private struct ConnectRow<Action: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let status: StatusPill
    @ViewBuilder var action: () -> Action

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.Space.m) {
            Image(systemName: symbol)
                .foregroundStyle(Tokens.Brand.lapis)
                .frame(width: Tokens.Space.l)
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(title).font(Tokens.Text.headline)
                Text(detail).font(Tokens.Text.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                status
            }
            Spacer(minLength: Tokens.Space.s)
            action()
        }
        .padding(.vertical, Tokens.Space.s)
        .padding(.horizontal, Tokens.Space.m)
    }
}
