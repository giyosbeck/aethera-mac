import AppKit
import SwiftUI

/// Connect the AI Aethera thinks with — one component for onboarding and Settings (owner 2026-12-14: "any API: Claude,
/// OpenAI, whatever the user wants, with short instructions"). The key goes to the Keychain only after the service
/// accepted it and the chosen model answered; it is never shown again.
struct AIProviderForm: View {
    /// The service shown in the picker. Browsing it changes nothing: only a passed check makes it the one in use.
    @State private var provider: LLMProvider = .anthropic
    /// The service in use (nil: none yet).
    @State private var active: LLMProvider?
    @State private var hasKey = false
    @State private var ownKey = false
    @State private var draft = ""
    @State private var base = ""
    /// The custom address that last passed a check (the one in use).
    @State private var savedBase = ""
    @State private var models: [String] = []
    @State private var model = ""
    @State private var state: Status = .loading
    /// Bumped on every switch of service: a reply that started for an earlier one is dropped.
    @State private var generation = 0

    enum Status: Equatable {
        case loading, none, checking
        case connected(seconds: Double?)
        case failed(String)
    }

    private let defaults = UserDefaults.standard

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) {
            StatusPill(text: pill, kind: pillKind)
            // Bindings that act only on the user's own picks (loading the saved choice must not re-save it).
            Picker("Service", selection: Binding(get: { provider }, set: { choose($0) })) {
                ForEach(LLMProvider.allCases) { Text($0.title).tag($0) }
            }
            .disabled(state == .checking)
            if provider == .custom {
                TextField("Address, e.g. https://openrouter.ai/api/v1", text: $base)
                    .disabled(state == .checking)
            }
            keyRow
            if !models.isEmpty {
                Picker("Model", selection: Binding(get: { model }, set: { pick($0) })) {
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                }
                .disabled(state == .checking)
            }
            if case .failed(let why) = state {
                Text(why).font(Tokens.Text.caption).foregroundStyle(Tokens.Brand.redline)
            }
            Text(Self.howTo(provider))
                .font(Tokens.Text.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("""
                What you ask Aethera goes to this service: your words, and — when a request needs them — your documents' \
                text and memories. Its own privacy terms apply. A song or video you name is looked up on DuckDuckGo and YouTube. \
                Hearing your voice, \
                Aethera's voice and memory search stay on this Mac.
                """)
                .font(Tokens.Text.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .task { await load(nil) }
    }

    /// This service is the one Aethera uses now, as it is shown (an edited custom address is not in use yet).
    private var inUse: Bool {
        guard active == provider, case .connected = state else { return false }
        return provider != .custom || base == savedBase
    }

    @ViewBuilder private var keyRow: some View {
        if inUse {
            HStack {
                Button("Check") { check() }
                if provider == .custom {
                    Button("Disconnect") { remove() }
                } else if ownKey {
                    Button("Remove my key") { remove() }
                }
            }
        }
        // In use on the key built into this copy: your own key can still replace it.
        if state != .loading, !inUse || (!ownKey && provider != .custom) {
            HStack {
                SecureField(provider.keyPrefix.isEmpty ? String(localized: "Paste your API key")
                            : String(localized: "Paste your API key (\(provider.keyPrefix)…)"), text: $draft)
                Button(useSaved && !inUse ? String(localized: "Use this service") : String(localized: "Save")) { save() }
                    .disabled(!canSave)
            }
            if let page = provider.keysPage {
                Button("Get a key") { NSWorkspace.shared.open(page) }
            }
        }
    }

    /// Nothing typed, but this service already has a key (saved earlier, or built into this copy).
    private var useSaved: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasKey && provider != .custom
    }

    private var canSave: Bool {
        guard state != .checking else { return false }
        if provider == .custom { return LLMConfig.parseBase(base) != nil }
        if useSaved { return !inUse }
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.count > 8 && key.hasPrefix(provider.keyPrefix)
    }

    private var pill: String {
        switch state {
        case .loading, .checking: String(localized: "Checking…")
        case .none, .failed: hasKey && active != provider ? String(localized: "Key saved — not in use")
            : String(localized: "Not connected")
        case .connected(let seconds):
            [ownKey || provider == .custom ? String(localized: "Connected")
                : String(localized: "Connected — developer key of this build"),
             model.isEmpty ? nil : model,
             seconds.map { String(localized: "replied in \(String(format: "%.1f", $0)) s") }]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    private var pillKind: StatusPill.Kind {
        switch state {
        case .connected: .ok
        case .loading, .checking: .info
        case .none, .failed: .needed
        }
    }

    // MARK: - Actions (Keychain and network off the main thread; every reply checked against `generation`)

    /// `wanted`: the service to show (nil: the one in use, else Claude).
    private func load(_ wanted: LLMProvider?) async {
        let gen = generation
        let saved = defaults.string(forKey: LLMConfig.baseDefault) ?? ""
        let r = await Task.detached { () -> (LLMProvider?, LLMProvider, Bool, Bool) in
            let active = LLMConfig.chosenProvider()
            let p = wanted ?? active ?? .anthropic
            return (active, p, LLMConfig.key(for: p) != nil, LLMConfig.ownKey(for: p) != nil)
        }.value
        guard gen == generation else { return }
        (active, provider, hasKey, ownKey) = r
        savedBase = saved
        base = saved
        model = LLMConfig.model(for: provider) ?? ""
        models = []
        let using = active == provider && (hasKey || (provider == .custom && !saved.isEmpty))
        state = using ? .connected(seconds: nil) : .none
        if using { await loadModels(await config(key: nil), gen: gen) }
    }

    private func choose(_ p: LLMProvider) {
        guard p != provider else { return }
        generation += 1
        provider = p
        draft = ""
        models = []
        model = ""
        state = .loading
        Task { await load(p) }
    }

    /// The shown service as a request target: the typed key, else its saved one (for a custom server: the key saved
    /// for this very address).
    private func config(key typed: String?) async -> LLMConfig? {
        let p = provider, m = model, address = base
        return await Task.detached { () -> LLMConfig? in
            guard let url = p == .custom ? LLMConfig.parseBase(address) : p.defaultBase else { return nil }
            let typedKey = typed.flatMap { $0.isEmpty ? nil : $0 }
            guard let key = typedKey ?? LLMConfig.key(for: p, base: url) ?? (p == .custom ? "" : nil) else { return nil }
            return LLMConfig(provider: p, model: m.isEmpty ? (p.defaultModel ?? "") : m, base: url, key: key)
        }.value
    }

    /// The provider's models; with none picked yet, its preferred one.
    private func loadModels(_ config: LLMConfig?, gen: Int) async {
        guard let config, let list = try? await LLMClient.shared.models(config), !list.isEmpty,
              gen == generation else { return }
        let chosen = model.isEmpty ? (LLMConfig.preferred(in: list, for: provider) ?? "") : model
        models = list.contains(chosen) || chosen.isEmpty ? list : [chosen] + list
        model = chosen
    }

    /// Checks the key with the chosen model; only a reply makes this service the one in use and saves its key.
    private func save() {
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = provider, gen = generation, address = base
        state = .checking
        Task {
            guard let start = await config(key: typed) else {
                if gen == generation { state = .failed(LLMError.offline.message) }
                return
            }
            do {
                let list = try await LLMClient.shared.models(start)
                guard gen == generation else { return }
                let m = model.isEmpty ? (LLMConfig.preferred(in: list, for: p) ?? start.model) : model
                guard !m.isEmpty else {
                    models = list
                    state = .failed(String(localized: "Key accepted — pick a model, then Save."))
                    return
                }
                let config = LLMConfig(provider: p, model: m, base: start.base, key: start.key)
                let took = try await LLMClient.shared.check(config)
                guard gen == generation else { return }
                await Task.detached {
                    if !typed.isEmpty { SecretStore.set(LLMConfig.keyName(p, base: config.base), typed) }
                }.value
                if p == .custom {
                    defaults.set(address.trimmingCharacters(in: .whitespaces), forKey: LLMConfig.baseDefault)
                    savedBase = address
                }
                defaults.set(p.rawValue, forKey: LLMConfig.providerDefault)
                defaults.set(m, forKey: LLMConfig.modelDefault(p))
                draft = ""
                active = p
                hasKey = hasKey || !typed.isEmpty
                ownKey = ownKey || !typed.isEmpty
                models = list.contains(m) ? list : [m] + list
                model = m
                state = .connected(seconds: Self.seconds(took))
                NotificationCenter.default.post(name: LLMConfig.changed, object: nil)
            } catch {
                guard gen == generation else { return }
                state = .failed((error as? LLMError)?.message ?? error.localizedDescription)
            }
        }
    }

    /// In use: the new model is used from now on and checked. Not in use yet: Save takes it.
    private func pick(_ m: String) {
        guard m != model else { return }
        model = m
        guard inUse else { return }
        defaults.set(m, forKey: LLMConfig.modelDefault(provider))
        NotificationCenter.default.post(name: LLMConfig.changed, object: nil)
        check()
    }

    private func check() {
        let gen = generation
        state = .checking
        Task {
            guard let config = await config(key: nil) else {
                if gen == generation { state = .none }
                return
            }
            do {
                let took = try await LLMClient.shared.check(config)
                guard gen == generation else { return }
                state = .connected(seconds: Self.seconds(took))
            } catch {
                guard gen == generation else { return }
                state = .failed((error as? LLMError)?.message ?? error.localizedDescription)
            }
        }
    }

    /// Removes this service's own key; for a custom server also its address, so nothing is sent there any more.
    private func remove() {
        let p = provider, url = LLMConfig.base(for: p)
        generation += 1
        if p == .custom {
            defaults.removeObject(forKey: LLMConfig.baseDefault)
            defaults.removeObject(forKey: LLMConfig.providerDefault)
        }
        state = .loading
        Task {
            await Task.detached {
                SecretStore.set(LLMConfig.keyName(p, base: url), nil)
                if p == .groq { SecretStore.set(LLMConfig.legacyGroqKey, nil) }
            }.value
            NotificationCenter.default.post(name: LLMConfig.changed, object: nil)
            await load(p)
        }
    }

    private static func seconds(_ d: Duration) -> Double {
        Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }

    /// Where to get a key, in a few steps (owner: "short instructions on how to do it").
    static func howTo(_ p: LLMProvider) -> String {
        switch p {
        case .anthropic:
            String(localized: """
                How: open console.anthropic.com and sign in → Billing: add credit (a Claude Pro subscription doesn't \
                include the API) → API keys → Create key → copy it, paste it here, Save, then pick a model. Sonnet is \
                the default and enough for everyday use; Haiku is faster and cheaper, Opus smarter but twice the price.
                """)
        case .openai:
            String(localized: """
                How: open platform.openai.com and sign in → Billing: add credit (ChatGPT Plus doesn't include the API) \
                → API keys → Create new secret key → copy it, paste it here, Save, then pick a model.
                """)
        case .gemini:
            String(localized: """
                How: open aistudio.google.com → Get API key → Create → copy it, paste it here, Save. There is a free \
                tier; on it Google may use what you send to improve its products.
                """)
        case .groq:
            String(localized: """
                How: open console.groq.com and sign in → API Keys → Create → copy it (starts with gsk_), paste it \
                here, Save. Free to start, no card; very fast.
                """)
        case .custom:
            String(localized: """
                Any service that speaks the OpenAI API: OpenRouter (https://openrouter.ai/api/v1), LM Studio \
                (http://localhost:1234/v1), Ollama (http://localhost:11434/v1)… Enter the address, the key if it \
                needs one, Save, then pick a model.
                """)
        }
    }
}
