import SwiftUI

/// "Teach Aethera my voice": runs the 18 wake-word takes (EN/RU/UZ) and shows each step, then the result
/// (Settings → Aethera and onboarding).
struct WakeCalibrationControl: View {
    let onCalibrate: (@escaping @MainActor (String) -> Void) async -> String
    var enabled = true
    /// Onboarding: brand button, centred text.
    var prominent = false
    @State private var running = false
    @State private var status = ""

    var body: some View {
        VStack(alignment: prominent ? .center : .leading, spacing: Tokens.Space.s) {
            if prominent {
                startButton.buttonStyle(BrandButtonStyle())
            } else {
                startButton
            }
            if !status.isEmpty {
                Text(status)
                    .font(prominent ? Tokens.Text.body : Tokens.Text.caption)
                    .multilineTextAlignment(prominent ? .center : .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var startButton: some View {
        Button(running ? "Listening…" : (status.isEmpty ? "Teach Aethera my voice" : "Again")) {
            running = true
            status = ""
            Task {
                status = await onCalibrate { step in status = step }
                running = false
            }
        }
        .disabled(running || !enabled)
    }
}
