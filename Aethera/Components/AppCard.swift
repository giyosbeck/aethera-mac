import SwiftUI

/// Tier 2 — a rounded panel on a page of the Aethera window.
struct AppCard<Content: View>: View {
    /// Stretch to the row's height (cards side by side in a grid line up).
    var fill = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s) { content() }
            .padding(Tokens.Space.l)
            .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
            .background(Tokens.AppColor.card, in: RoundedRectangle(cornerRadius: Tokens.AppSize.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Tokens.AppSize.radius, style: .continuous)
                .strokeBorder(Tokens.AppColor.border))
    }
}

/// Tier 2 — the title of a page, a line under it, and optional buttons on the right.
struct PageHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: Tokens.Space.xs) {
                Text(title).font(Tokens.Text.title).foregroundStyle(Tokens.AppColor.textPrimary)
                Text(subtitle).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
            }
            Spacer()
            trailing()
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: LocalizedStringKey, subtitle: LocalizedStringKey) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Tier 2 — nothing here yet: a symbol, what this place is for, and how to fill it.
struct EmptyState: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        VStack(spacing: Tokens.Space.s) {
            Image(systemName: symbol).font(.system(size: Tokens.AppSize.symbol))
                .foregroundStyle(Tokens.AppColor.textSecondary)
            Text(title).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.textPrimary)
            Text(detail).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textSecondary)
                .multilineTextAlignment(.center).frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Tokens.Space.l)
    }
}

/// Tier 1 — one side of a conversation: the owner's words on the right in lapis, Aethera's on the left.
struct MessageBubble: View {
    let text: String
    let mine: Bool
    var time: Date?

    var body: some View {
        HStack {
            if mine { Spacer(minLength: Tokens.Space.l) }
            VStack(alignment: mine ? .trailing : .leading, spacing: Tokens.Space.xs) {
                Text(text).font(Tokens.Text.message).textSelection(.enabled)
                    .foregroundStyle(mine ? Tokens.AppColor.userText : Tokens.AppColor.textPrimary)
                    .padding(.horizontal, Tokens.Space.m).padding(.vertical, Tokens.Space.s + 1)
                    .background(mine ? Tokens.AppColor.userBubble : Tokens.AppColor.assistantBubble,
                                in: RoundedRectangle(cornerRadius: Tokens.AppSize.bubbleRadius, style: .continuous))
                if let time {
                    Text(time, style: .time).font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
                }
            }
            .frame(maxWidth: Tokens.AppSize.bubbleMaxWidth, alignment: mine ? .trailing : .leading)
            if !mine { Spacer(minLength: Tokens.Space.l) }
        }
    }
}
