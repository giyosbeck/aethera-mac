import SwiftUI

/// Live microphone level bars. Rendered only while listening (the parent removes it otherwise),
/// so there is no idle drawing cost.
struct WaveformView: View {
    let levels: [Float]

    var body: some View {
        HStack(alignment: .center, spacing: Tokens.Space.xs / 2) {
            ForEach(levels.indices, id: \.self) { i in
                Capsule()
                    .fill(Tokens.Color.waveform)
                    .frame(width: Tokens.Size.waveformBarWidth,
                           height: max(Tokens.Size.waveformBarWidth,
                                       CGFloat(levels[i]) * Tokens.Size.waveformMaxHeight))
            }
        }
        .frame(height: Tokens.Size.waveformMaxHeight)
        .animation(.linear(duration: 0.08), value: levels)
    }
}
