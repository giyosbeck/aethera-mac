import SwiftUI

struct OnboardingView: View {
    @Bindable var model: OnboardingModel
    @Bindable var settings: AppSettings
    let placement: PlacementStore
    let onPlacementChange: () -> Void
    let onCalibrate: (@escaping @MainActor (String) -> Void) async -> String
    /// “Listen for Aethera” on/off — the same switch as Settings (it opens or closes the microphone).
    let onListening: (Bool) -> Void
    /// Opens a page of the Aethera window (Telegram login, Mail, Browser) — the owner signs in there himself.
    let onOpen: (AppSection) -> Void
    let onFinish: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ProgressDots(count: model.steps.count, index: model.steps.firstIndex(of: model.step) ?? 0)
                .padding(.top, Tokens.Space.l * 2)
            Spacer(minLength: Tokens.Space.l)
            stepContent
                .frame(maxWidth: 440)
                .transition(.opacity)
                .id(model.step)
            Spacer(minLength: Tokens.Space.l)
            footer
                .padding(Tokens.Space.l)
        }
        .frame(width: Tokens.Window.onboarding.width, height: Tokens.Window.onboarding.height)
        .animation(.easeInOut(duration: 0.2), value: model.step)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch model.step {
        case .welcome:
            OnboardingStep(title: "Welcome to Aethera",
                           text: "Your assistant lives in the notch. Press “Talk to Aethera” there and say what you need, or hold fn to dictate into any app. Your voice is heard on this Mac; the AI you connect next understands it and answers.") {
                AppIconBadge(size: 96)
            }
        case .microphone:
            OnboardingStep(symbol: "mic.fill", title: "Microphone",
                           text: "Used only while you hold fn or talk to Aethera from the notch — closed the rest of the time, unless you later choose to have it listen for its name.") {
                StatusPill(text: model.micGranted ? String(localized: "Allowed") : String(localized: "Not allowed yet"), kind: model.micGranted ? .ok : .needed)
            } actions: {
                if !model.micGranted {
                    Button("Allow microphone") { model.requestMicrophone() }.buttonStyle(BrandButtonStyle())
                    Button("Open settings") { SystemLinks.openMicrophone() }.buttonStyle(BrandButtonStyle(variant: .secondary))
                }
            }
        case .accessibility:
            OnboardingStep(symbol: "hand.raised.fill", title: "Accessibility",
                           text: "Needed to notice the fn key and to type your words into any app. Turn Aethera on in the list that opens.") {
                StatusPill(text: model.axGranted ? String(localized: "Allowed") : String(localized: "Not allowed yet"), kind: model.axGranted ? .ok : .needed)
            } actions: {
                if !model.axGranted {
                    Button("Open settings") { model.openAccessibility() }.buttonStyle(BrandButtonStyle())
                    Button("Restart Aethera") { AppRelauncher.relaunch() }.buttonStyle(BrandButtonStyle(variant: .secondary))
                }
            }
            if !model.axGranted {
                Text("Already switched on? Press Restart Aethera — macOS applies it after a restart. Still red: select Aethera in the list, press “−”, restart, and switch it on again.")
                    .font(Tokens.Text.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
        case .fnKey:
            OnboardingStep(symbol: "globe", title: "The fn key",
                           text: "Hold fn, speak, let go: the words are typed where you are. Tap fn twice to keep talking hands-free — fn again to finish, Esc to cancel. ⌃⌘V types your last dictation again. Set System Settings → Keyboard → “Press 🌐 key to” → Do Nothing, so macOS doesn't open emoji or its own dictation on fn.") {
                let ok = model.fnUsage == .doNothing
                StatusPill(text: ok ? String(localized: "Set to Do Nothing")
                           : String(localized: "Now: \(model.fnUsage?.label ?? String(localized: "unknown"))"),
                           kind: ok ? .ok : .needed)
                Toggle("Tap fn twice for hands-free", isOn: $settings.dictationHandsFree)
                    .toggleStyle(.switch)
                Toggle("Mute the Mac while you dictate", isOn: $settings.dictationMutesMac)
                    .toggleStyle(.switch)
            } actions: {
                if model.fnUsage != .doNothing {
                    Button("Open Keyboard settings") { SystemLinks.openKeyboard() }.buttonStyle(BrandButtonStyle())
                }
            }
        case .language:
            OnboardingStep(symbol: "character.bubble.fill", title: "Your language",
                           text: "Aethera talks, dictates and answers in this language, and still reads messages and pages in any language. Change it any time by voice (“switch to Russian”) or with the language button in the notch.") {
                LanguageChoice(settings: settings)
            }
        case .personal:
            OnboardingPersonalStep(granted: model.personalGranted, onAllow: model.allow)
        case .listening:
            OnboardingStep(symbol: "waveform", title: "How you talk to Aethera",
                           text: "Press “Talk to Aethera” in the notch and speak — the microphone closes again when the conversation ends. Hold fn to dictate into any text field.") {
                StatusPill(text: model.listening ? String(localized: "Also listening for “Aethera”")
                               : String(localized: "Notch button and fn only"),
                           kind: model.listening ? .info : .ok)
                Toggle("Also listen for “Aethera” all the time", isOn: Binding(
                    get: { model.listening },
                    set: { on in model.listening = on; onListening(on) }))
                    .toggleStyle(.switch)
                    .disabled(!model.micGranted)
                Text(model.micGranted
                     ? "Optional. The microphone then stays on and waits for its name (macOS shows the orange dot); you can teach it your voice on the next step. Off is fine — the notch button does the same."
                     : "Allow the microphone first (step 2).")
                    .font(Tokens.Text.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .location:
            OnboardingStep(symbol: "location.fill", title: "Location",
                           text: "Optional. Used only for local weather and time — an approximate position, never shared beyond the weather lookup.") {
                StatusPill(text: model.locationAllowed ? String(localized: "Allowed")
                               : String(localized: "Not allowed — Tashkent is used"),
                           kind: model.locationAllowed ? .ok : .info)
            } actions: {
                if !model.locationAllowed {
                    Button("Allow location") { LocationProvider.shared.requestAccess() }.buttonStyle(BrandButtonStyle())
                }
            }
        case .wakeWord:
            OnboardingStep(symbol: "waveform.circle.fill", title: "Teach Aethera your voice",
                           text: "Optional. Press the button and read the short phrase shown after each click — 18 of them, in English, Russian and Uzbek, each with “Aethera” in it. Aethera learns how you say its name, with or without “hey”. The recordings stay on this Mac; Settings → Aethera → Forget my voice deletes them.") {
                WakeCalibrationControl(onCalibrate: onCalibrate, enabled: model.micGranted, prominent: true)
            }
            if !model.micGranted {
                Text("Allow the microphone first (step 2).")
                    .font(Tokens.Text.caption).foregroundStyle(.secondary)
            }
        case .connect:
            OnboardingConnectStep(gmailConnected: model.gmailConnected, telegram: TelegramService.shared,
                                  onOpen: onOpen, onGmailChange: model.refresh)
        case .cloud:
            OnboardingStep(symbol: "sparkles", title: "Connect an AI",
                           text: "Aethera understands you and answers with an AI service you choose — Claude, ChatGPT, Gemini, Groq or another. Pick one and paste its API key; the steps are below. You can change it any time in Settings → AI.") {
                AIProviderForm()
            }
        case .notes:
            OnboardingNotesStep(asked: model.systemAudioAsked, onAsk: model.askSystemAudio)
        case .screen:
            OnboardingStep(symbol: "display.2", title: "Which screen?",
                           text: "You have more than one display. Pick where Aethera should appear — it follows when monitors connect or disconnect.") {
                ScreenChoiceList(displays: model.displays, placement: placement, onChange: onPlacementChange)
            }
        case .ready:
            OnboardingStep(symbol: "checkmark.seal.fill", title: "You're ready",
                           text: "Press “Talk to Aethera” in the notch and ask for something. To dictate, click into any text field, hold fn, speak and release. Aethera remembers what matters from your talks — see or forget it in its window → Memory.") {
                VStack(spacing: Tokens.Space.s) {
                    StatusPill(text: String(localized: "Talk: “What's my day?”"), kind: .info)
                    StatusPill(text: String(localized: "Dictate (hold fn): “Hello Aethera, this is my first dictation.”"),
                               kind: .info)
                    if UpdateCenter.shared.isConfigured {
                        // Asked, not assumed (Coucou asks first too): a check reaches GitHub once at launch.
                        Toggle("Check for updates when Aethera opens", isOn: $settings.checkForUpdates)
                            .toggleStyle(.switch)
                    }
                    // Smart notch (owner 2026-12-14): on by default, explained once here and in Settings → General.
                    Toggle("Smart notch", isOn: $settings.smartNotch).toggleStyle(.switch)
                    Text("Music and video step aside while you watch them; the notch moves only when something changes.")
                        .font(Tokens.Text.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            if model.canGoBack {
                Button("Back") { model.back() }.buttonStyle(BrandButtonStyle(variant: .secondary))
            }
            Spacer()
            Button(model.isLast ? "Start using Aethera" : "Continue") {
                model.isLast ? onFinish() : model.next()
            }
            .buttonStyle(BrandButtonStyle())
            .keyboardShortcut(.defaultAction)
        }
    }
}

/// Shared layout for one onboarding step: icon/visual, title, text, then status and actions.
struct OnboardingStep<Visual: View, Actions: View>: View {
    var symbol: String?
    let title: LocalizedStringKey
    let text: LocalizedStringKey
    @ViewBuilder var visual: () -> Visual
    @ViewBuilder var actions: () -> Actions

    init(symbol: String? = nil, title: LocalizedStringKey, text: LocalizedStringKey,
         @ViewBuilder visual: @escaping () -> Visual,
         @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }) {
        self.symbol = symbol
        self.title = title
        self.text = text
        self.visual = visual
        self.actions = actions
    }

    var body: some View {
        VStack(spacing: Tokens.Space.l) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(Tokens.Brand.lapis, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Text(title).font(Tokens.Text.largeTitle)
            Text(text).font(Tokens.Text.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            visual()
            HStack(spacing: Tokens.Space.s) { actions() }
        }
    }
}

struct ProgressDots: View {
    let count: Int
    let index: Int

    var body: some View {
        HStack(spacing: Tokens.Space.s) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == index ? Tokens.Brand.lapis : Color.secondary.opacity(0.3))
                    .frame(width: i == index ? 22 : 8, height: 8)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: index)
    }
}

/// Reusable list of placement options (onboarding + settings).
struct ScreenChoiceList: View {
    let displays: [DisplayInfo]
    let placement: PlacementStore
    let onChange: () -> Void
    @State private var current: PlacementMode?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(PlacementOption.all(for: displays)) { o in
                ChoiceRow(title: o.title, detail: o.detail, isSelected: o.mode == current) {
                    placement.mode = o.mode
                    placement.markAsked(ScreenPlacement.configurationKey(displays))
                    current = o.mode
                    onChange()
                }
                Divider()
            }
        }
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: Tokens.Space.s))
        .onAppear { current = placement.mode }
    }
}
