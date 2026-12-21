import AppKit
import AVFoundation
import SwiftUI

/// `--selftest-face-tour`: one notch lives through a day in 40 seconds — opened, petted, talked to, given another look,
/// music, bad news, sleep — in a panel in the middle of the main screen, over a plain backdrop. For the eye: how the
/// character walks and grows from one place to the next is only seen in motion. Nothing is heard, sent or saved.
@MainActor
enum FaceTour {
    static func run() async {
        ShelfStore.persists = false
        let model = NotchModel(), voice = VoiceEnvelope()
        model.collapsedSize = CGSize(width: 185, height: 32)
        model.voice = voice
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: Tokens.Size.panelMax),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: NotchView(model: model, home: NotchHome())
            .environment(\.faceSleepAfter, 3).background(SwiftUI.Color.gray))
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(CGPoint(x: screen.midX - panel.frame.width / 2, y: screen.midY - panel.frame.height / 2))
        }
        panel.orderFrontRegardless()
        print("window \(panel.windowNumber)")
        fflush(stdout)
        for (seconds, change) in steps(voice) {
            change(model)
            for _ in 0..<Int(seconds * 20) {
                if model.state == .listening { model.push(level: .random(in: 0.1...0.8)) }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        panel.orderOut(nil)
    }

    private static func steps(_ voice: VoiceEnvelope) -> [(Double, (NotchModel) -> Void)] {
        [
            (2.5, { _ in }),
            (2.5, { $0.home = true }),
            (2, { $0.pets += 1 }),
            (2, { $0.look = .flame }),
            (1.5, { $0.look = .sprout }),
            (3, { $0.state = .listening }),
            (3.5, { $0.state = .thinking }),
            (4, { m in
                m.state = .result("The meeting is at ten, and the report is on your desk.")
                if let words = speech(seconds: 3.6) { voice.queue(words) }
            }),
            (2.5, { m in
                m.card = .result(for: .fileQuery, spoken: "You have three PDFs in Downloads.",
                                 facts: "3 files in Downloads, newest: invoice.pdf; contract.pdf; menu.pdf.")
            }),
            (2, { m in m.card = nil; m.state = .idle }),
            (3.5, { m in
                let song = NotchModel.Track(title: "Midnight City", artist: "M83", app: "Spotify", playing: true,
                                            duration: 243, position: 81, positionAt: .now, id: "tour")
                m.track = song
                m.showPeek(.song(song), for: 2)
            }),
            (2.5, { $0.home = true }),
            (2.5, { m in
                m.tab = .shelf
                m.mediaJob = ShelfMediaJob(url: URL(filePath: "/tmp/Interview.mp4"))
            }),
            (2, { m in
                m.mediaJob = nil
                m.shelf = ["Notes", "Mail", "Music", "Maps"].map { URL(filePath: "/System/Applications/\($0).app") }
            }),
            (2.5, { m in m.tab = .now; m.track = nil; m.home = false; m.state = .error("No microphone") }),
            (5, { $0.state = .idle }),
        ]
    }

    /// A stand-in for a voice: syllables of noise in the envelope only — it is never played.
    private static func speech(seconds: Double) -> AVAudioPCMBuffer? {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * 24_000)),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) {
            let t = Double(i) / 24_000
            samples[i] = Float(0.25 * pow(max(0, sin(t * 2 * .pi * 2.1)), 0.7) * (sin(t * 0.9) > -0.6 ? 1 : 0) * sin(t * 900))
        }
        return buffer
    }
}
