import AppKit
import SwiftUI

/// Under a voice, round video or audio: "→ Text" in the chosen language, then the text itself (owner 2026-11-26:
/// "an STT in front of every audio, like Telegram Premium, in all three languages").
struct TelegramSTTView: View {
    let chat: Int64
    let message: Int64
    let file: TelegramService.FileRef
    var stt = TelegramSTT.shared

    var body: some View {
        switch stt.state(chat: chat, message: message) {
        case nil:
            HStack(spacing: Tokens.Space.xs) {
                Button { run(.auto) } label: { Label("To text", systemImage: "text.bubble") }
                languages
            }
            .font(Tokens.Text.caption)
        case .working:
            HStack(spacing: Tokens.Space.s) {
                ProgressView().controlSize(.small)
                Text("Turning speech into text…").font(Tokens.Text.caption).foregroundStyle(Tokens.AppColor.textSecondary)
            }
        case .done(let text, _):
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                Text(text).font(Tokens.Text.body).foregroundStyle(Tokens.AppColor.textPrimary).textSelection(.enabled)
                HStack(spacing: Tokens.Space.xs) {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                    languages
                }
                .font(Tokens.Text.caption)
            }
            .padding(Tokens.Space.s)
            .frame(maxWidth: Tokens.AppSize.bubbleMaxWidth, alignment: .leading)
            .background(Tokens.AppColor.card, in: RoundedRectangle(cornerRadius: Tokens.AppSize.radius, style: .continuous))
        case .failed:
            HStack(spacing: Tokens.Space.xs) {
                Text("Couldn't hear it.").foregroundStyle(Tokens.AppColor.textSecondary)
                Button("Try again") { run(.auto) }
                languages
            }
            .font(Tokens.Text.caption)
        }
    }

    /// Pick the language when Auto guessed wrong (mixed Uzbek and Russian speech).
    private var languages: some View {
        Menu {
            ForEach(TelegramSTT.Language.allCases) { language in
                Button(language.label) { run(language) }
            }
        } label: {
            Text("UZ · RU · EN")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func run(_ language: TelegramSTT.Language) {
        stt.transcribe(chat: chat, message: message, file: file, language: language)
    }
}
