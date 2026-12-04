// F0: first-audio latency of Apple system voices (AVSpeechSynthesizer), measured silently via write(_:toBufferCallback:).
// Why: the ≤1 s budget leaves ~50–150 ms for TTS; this tells us whether Apple voices fit, per language.
// Run: swift bench/tts_apple.swift
import AVFoundation
import Foundation

struct Case { let voiceName: String; let lang: String; let text: String }

let cases = [
    Case(voiceName: "Daniel", lang: "en-GB", text: "Yes, sir. Reminder set for five p.m."),
    Case(voiceName: "Daniel", lang: "en-GB", text: "Good morning, sir. You have three meetings today, the first at ten with the design team."),
    Case(voiceName: "Milena", lang: "ru-RU", text: "Слушаю, сэр. Напоминание на пять вечера готово."),
    Case(voiceName: "Milena", lang: "ru-RU", text: "Доброе утро, сэр. Сегодня у вас три встречи, первая в десять с командой дизайна."),
]

let synth = AVSpeechSynthesizer()

func measure(_ c: Case) -> (firstMs: Double, totalMs: Double, audioSec: Double)? {
    guard let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.name == c.voiceName && $0.language == c.lang }) else {
        return nil
    }
    let utt = AVSpeechUtterance(string: c.text)
    utt.voice = voice
    let start = DispatchTime.now()
    var first: DispatchTime?
    var frames: Double = 0
    var rate: Double = 22050
    var finished = false
    synth.write(utt) { buffer in
        guard let pcm = buffer as? AVAudioPCMBuffer else { return }
        if pcm.frameLength == 0 { finished = true; return }  // empty buffer marks the end
        if first == nil { first = .now() }
        frames += Double(pcm.frameLength)
        rate = pcm.format.sampleRate
    }
    // Callbacks arrive on the main run loop, so spin it instead of blocking it.
    let deadline = Date().addingTimeInterval(20)
    while !finished && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.002)) }
    let end = DispatchTime.now()
    let ms: (DispatchTime) -> Double = { Double($0.uptimeNanoseconds - start.uptimeNanoseconds) / 1e6 }
    return (ms(first ?? end), ms(end), frames / rate)
}

// Warm-up once per voice (first use loads the voice), then measure 3 runs each.
for c in cases { _ = measure(c) }
for c in cases {
    let runs = (0..<3).compactMap { _ in measure(c) }
    guard !runs.isEmpty else { print("\(c.voiceName) \(c.lang): voice not installed"); continue }
    let first = runs.map(\.firstMs).sorted()[runs.count / 2]
    let total = runs.map(\.totalMs).sorted()[runs.count / 2]
    print(String(format: "%@ %@ chars=%d first_audio_ms=%.0f full_synth_ms=%.0f audio_s=%.1f",
                 c.voiceName, c.lang, c.text.count, first, total, runs[0].audioSec))
}
