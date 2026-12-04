import SwiftUI

/// Aethera's AE mark as its face in the notch (owner 2026-11-14: "use the Aethera icon more"): still when idle,
/// moving with the voice while listening, breathing while it thinks, lit while it answers.
struct AetheraGlyph: View {
    enum Mood { case idle, listening, thinking, speaking }
    var mood: Mood = .idle
    /// Latest microphone level 0…1 (listening only).
    var level: Float = 0
    var height: CGFloat = Tokens.Size.markInline
    @State private var breathing = false

    var body: some View {
        AEMark()
            .fill(Tokens.Color.textPrimary)
            .frame(width: height * 1.9, height: height)
            .scaleEffect(mood == .listening ? 1 + CGFloat(min(max(level, 0), 1)) * 0.3 : 1)
            .opacity(mood == .thinking && breathing ? 0.35 : 1)
            .shadow(color: mood == .idle ? .clear : Tokens.Brand.lapisLight, radius: mood == .speaking ? 6 : 3)
            .animation(.easeOut(duration: 0.12), value: level)
            .animation(mood == .thinking ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default,
                       value: breathing)
            .onAppear { breathing = true }
            .accessibilityLabel("Aethera")
    }
}
