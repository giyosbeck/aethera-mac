import SwiftUI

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
