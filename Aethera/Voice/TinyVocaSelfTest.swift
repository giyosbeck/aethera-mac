import AVFoundation
import Foundation

/// `--selftest-tinyvoca [--dir DIR] [--out DIR]`: cold load, first sentence after it, and per-sentence synthesis time
/// for typical replies with both tiny-voca voices; WAVs (24 kHz) of each into `--out` for listening. Numbers only.
enum TinyVocaSelfTest {
    static let replies = [
        "Done. I set a timer for ten minutes.",
        "It's 3:45 PM in Tashkent right now.",
        "Your battery is at 87%, about 4 hours left.",
        "You have 3 unread emails; the latest is from Anna.",
        "The weather today: 18°C, light rain, wind 12 km/h.",
        "Sure, I'll remind you tomorrow at 9 a.m. to call Mom.",
        "There are 1,204 photos in that folder, using 2.3 GB.",
        "Your next meeting is at 14:30 with the design team.",
        "Sorry, I didn't catch that. Could you say it again?",
        "I sent the message to Daniel on Telegram.",
    ]

    static func run(directory: URL?, out: URL?) {
        guard let dir = directory ?? TinyVocaSynth.bundledDirectory, TinyVocaSynth.isComplete(dir) else {
            print(#"{"error":"tiny-voca files missing (scripts/install-tiny-voca.sh, then scripts/build.sh)"}"#)
            return
        }
        if let out { try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true) }
        let before = UzbekSelfTest.footprintMB()
        let t0 = ContinuousClock.now
        let synth: TinyVocaSynth
        do {
            synth = try TinyVocaSynth(directory: dir)
        } catch {
            print(#"{"error":"load: \#(error)"}"#)
            return
        }
        let loadMS = SelfTest.ms(t0.duration(to: .now))
        let t1 = ContinuousClock.now
        let first = (try? synth.render(replies[0], voice: .m2)) ?? []
        let firstMS = SelfTest.ms(t1.duration(to: .now))
        print(#"{"cold_load_ms":\#(loadMS),"first_sentence_ms":\#(firstMS),"first_audio_s":\#(String(format: "%.2f", Double(first.count) / TinyVocaSynth.sampleRate)),"footprint_mb_added":\#(UzbekSelfTest.footprintMB() - before)}"#)
        for voice in TinyVocaSynth.Voice.allCases {
            var total = 0, audio = 0.0
            for (i, line) in replies.enumerated() {
                let t = ContinuousClock.now
                let pcm = (try? synth.render(line, voice: voice)) ?? []
                let ms = SelfTest.ms(t.duration(to: .now))
                let seconds = Double(pcm.count) / TinyVocaSynth.sampleRate
                total += ms
                audio += seconds
                print(#"{"voice":"\#(voice.id)","ms":\#(ms),"audio_s":\#(String(format: "%.2f", seconds)),"text":\#(SelfTest.json(line))}"#)
                if let out { write(pcm, to: out.appendingPathComponent("\(voice == .m2 ? "M2" : "F2")-\(i + 1).wav")) }
            }
            print(#"{"voice":"\#(voice.id)","mean_ms":\#(total / replies.count),"realtime_x":\#(String(format: "%.1f", audio * 1000 / Double(max(total, 1))))}"#)
        }
        print(#"{"footprint_mb_after":\#(UzbekSelfTest.footprintMB()),"footprint_mb_before":\#(before)}"#)
        fflush(stdout)
    }

    private static func write(_ samples: [Float], to url: URL) {
        guard let buf = SpeechAudio.buffer(samples, sampleRate: TinyVocaSynth.sampleRate),
              let file = try? AVAudioFile(forWriting: url, settings: buf.format.settings, commonFormat: .pcmFormatFloat32,
                                          interleaved: false) else { return }
        try? file.write(from: buf)
    }
}
