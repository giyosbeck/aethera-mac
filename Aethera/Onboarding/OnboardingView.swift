import SwiftUI

struct OnboardingView: View {
    @Bindable var model: OnboardingModel
    @Bindable var settings: AppSettings
    let placement: PlacementStore
    let onPlacementChange: () -> Void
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
                           text: "Your assistant lives in the notch: press “Talk to Aethera” there and say what you need, or dictate into any app. Your voice is heard on this Mac; the AI you connect understands it and answers.") {
                VStack(spacing: Tokens.Space.m) {
                    InterfaceLanguagePicker().fixedSize()
                    LanguageChoice(settings: settings)
                }
            }
        case .permissions:
            OnboardingStep(symbol: "lock.shield.fill", title: "Permissions",
                           text: "Aethera needs the microphone and Accessibility to dictate and talk. macOS asks for the others the first time you use them.") {
                PermissionList()
            }
        case .cloud:
            OnboardingStep(symbol: "sparkles", title: "Connect an AI",
                           text: "Aethera understands you and answers with an AI service you choose — Claude, ChatGPT, Gemini, Groq or another. Pick one and paste its API key; the steps are below. You can change it any time in Settings → AI.") {
                AIProviderForm()
            }
        case .dictation:
            OnboardingStep(symbol: "keyboard", title: "Dictate anywhere",
                           text: "Pick your key and how much the text is cleaned up, then try it in the box below: click it, hold the key, speak and let go.") {
                VStack(alignment: .leading, spacing: Tokens.Space.s) {
                    DictationKeyPicker(settings: settings)
                    Picker("Clean-up", selection: $settings.dictationPolish) {
                        ForEach(AppSettings.DictationPolish.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Mute the Mac while you dictate", isOn: $settings.dictationMutesMac)
                    DictationTryBox()
                }
            }
        case .screen:
            OnboardingStep(symbol: "display.2", title: "Which screen?",
                           text: "You have more than one display. Pick where Aethera should appear — it follows when monitors connect or disconnect.") {
                ScreenChoiceList(displays: model.displays, placement: placement, onChange: onPlacementChange)
            }
        case .talk:
            OnboardingStep(title: "Talk to Aethera",
                           text: "Point at the notch and Aethera comes out: click it, or press “Talk to Aethera”, and ask for something. The microphone closes again when the conversation ends. Pick the look you like: its eyes and colours show when it listens, thinks and answers. Aethera remembers what matters from your talks — see or forget it in its window → Memory.") {
                VStack(spacing: Tokens.Space.m) {
                    FaceChoice(settings: settings)
                    StatusPill(text: String(localized: "Talk: “What's my day?”"), kind: .info)
                    Toggle("Conversation mode — keep listening after each answer until you go quiet", isOn: $settings.followUp)
                        .toggleStyle(.switch)
                }
            }
        case .subtitles:
            OnboardingStep(symbol: "captions.bubble", title: "Subtitles from a video",
                           text: "Drop a video or audio file on the notch shelf and choose “With times”: Aethera writes .srt subtitles next to it, here on this Mac. Or connect Claude and ask it for them.") {
                ClaudeConnectView().frame(maxWidth: .infinity, alignment: .leading)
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
