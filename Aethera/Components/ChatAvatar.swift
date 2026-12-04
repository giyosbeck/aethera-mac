import AppKit
import SwiftUI

/// A round chat picture: the image when there is one, else the title's first letters on lapis (like Telegram).
struct ChatAvatar: View {
    let title: String
    var image: NSImage?
    var size: CGFloat = Tokens.AppSize.avatar

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Tokens.Brand.lapis
                Text(Self.initials(title)).font(Tokens.Text.headline).foregroundStyle(Tokens.AppColor.userText)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    /// Up to two letters: the first of the first two words ("Aethera Team" → "AT", "Sherzod" → "S").
    nonisolated static func initials(_ title: String) -> String {
        let words = title.split(whereSeparator: { $0.isWhitespace }).filter { $0.first?.isLetter == true }
        return words.prefix(2).compactMap { $0.first.map { String($0).uppercased() } }.joined()
    }
}
