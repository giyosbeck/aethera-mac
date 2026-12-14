import SwiftUI

/// What Aethera can do, grouped, with things to say — from the tool list, so it never goes stale.
struct SkillsPage: View {
    private let columns = [GridItem(.adaptive(minimum: Tokens.AppSize.skillCard), spacing: Tokens.Space.l, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.l) {
                PageHeader(title: "Skills", subtitle: "Press Talk to Aethera in the notch and ask in your own words — or type in Conversations.")
                LazyVGrid(columns: columns, alignment: .leading, spacing: Tokens.Space.l) {
                    ForEach(SelfKnowledge.groups, id: \.self) { g in
                        AppCard(fill: true) {
                            Label(SelfKnowledge.title(g), systemImage: SelfKnowledge.symbol(g))
                                .font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.highlight)
                            Text(g.phrase(.english).capitalizedFirst)
                                .font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                            ForEach(SelfKnowledge.examples(g), id: \.self) { e in
                                Text("“\(e)”").font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary)
                            }
                        }
                    }
                }
                if !SelfKnowledge.whatsNew.isEmpty {
                    AppCard {
                        Text("What's new").font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
                        ForEach(SelfKnowledge.whatsNew.prefix(8), id: \.self) { line in
                            Text("• " + line).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                        }
                    }
                }
            }
            .padding(Tokens.Space.xl)
        }
    }
}

extension String {
    /// "timers, reminders…" → "Timers, reminders…"
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
