import SwiftUI

/// What Aethera remembers about the owner — each can be forgotten (asked first).
struct MemoryPage: View {
    let state: AppWindowState
    @State private var forgetting: MemoryStore.Memory?

    var body: some View {
        StudioPage(title: "Memory", subtitle: "What Aethera knows about you. Forget anything, any time.") {
            if state.memories.isEmpty {
                GlassCard {
                    EmptyState(symbol: "brain", title: "Nothing remembered yet",
                               detail: "Aethera keeps what matters from your conversations.")
                }
            }
            // Grouped like the profile Aethera keeps in mind (M3): people, work, places, preferences, plans.
            ForEach(MemoryProfile.Topic.allCases, id: \.self) { topic in
                let items = state.memories.filter { MemoryProfile.topic(of: $0) == topic }
                if !items.isEmpty {
                    Label(topic.title, systemImage: topic.symbol).font(Tokens.Text.headline)
                        .foregroundStyle(Tokens.AppColor.textPrimary).padding(.top, Tokens.Space.s)
                    ForEach(items, id: \.id) { m in row(m) }
                }
            }
        }
        .confirmationDialog("Forget this?", isPresented: Binding(get: { forgetting != nil },
                                                                set: { if !$0 { forgetting = nil } })) {
            Button("Forget", role: .destructive) {
                if let m = forgetting { Task { await state.forget(m) } }
            }
        } message: {
            Text(forgetting?.text ?? "")
        }
    }

    private func row(_ m: MemoryStore.Memory) -> some View {
        ContentRow {
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(m.text).font(Tokens.Text.message).foregroundStyle(Tokens.AppColor.textPrimary)
                    .textSelection(.enabled)
                Text("\(Self.source(of: m)) · \(m.created.formatted(.dateTime.day().month(.abbreviated).year()))")
                    .font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
            }
            Spacer()
            Button("Forget") { forgetting = m }.buttonStyle(.glassSecondary)
        }
    }

    /// Where a memory came from: his own "remember", learned from a conversation, or a research report.
    nonisolated static func source(of m: MemoryStore.Memory) -> String {
        m.isLearned ? String(localized: "Learned") : m.kind == "research" ? String(localized: "Research")
            : String(localized: "You told me")
    }
}
