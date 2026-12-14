import Foundation

/// `--selftest-voices DIR`: every neural voice on this Mac reads its language's check sentences; tinyasr hears each one
/// back. Prints one JSON line per sentence (time to render, audio length, what was heard) and writes the WAVs to DIR.
/// Touches no settings and no history: voices and the speech model are read-only here.
enum VoiceSelfTest {
    /// The owner's check sentences (2026-12-15): numbers, times, percentages, names, and «yomgʻir», which one Uzbek
    /// voice read as «yongʻin».
    static let cases: [(SpokenLanguage, [String])] = [
        (.english, ["Done. I set a timer for ten minutes.",
                    "The meeting is at 2:30 pm, the battery is at 87%, and I sent the message on Telegram."]),
        (.russian, ["Готово. Я поставил таймер на десять минут.",
                    "Сейчас в Ташкенте плюс восемнадцать, вечером обещают лёгкий дождь.",
                    "Встреча в 14:30, батарея 87%, сообщение в Telegram я уже отправил."]),
        (.uzbek, ["Assalomu alaykum! Bugun sizda uchta uchrashuv bor, birinchisi soat oʻnda.",
                  "Toshkentda hozir oʻn ikki daraja issiq, kechqurun yomgʻir yogʻishi mumkin.",
                  "Jasurga xabar yubordim: ertaga soat uchda qoʻngʻiroq qilasiz.",
                  "Uchrashuv 14:30 da, batareya 87%, xabarni Telegramga yubordim."]),
    ]

    static func run(out: URL) async {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for (language, sentences) in cases {
            for voice in Voices.usable(for: language) {
                guard let render = renderer(voice) else { continue }
                _ = await render("Warm up.")
                for (i, text) in sentences.enumerated() {
                    let t0 = ContinuousClock.now
                    guard let (samples, rate) = await render(text), !samples.isEmpty else {
                        print(#"{"voice":"\#(name(voice))","error":"render"}"#); continue
                    }
                    let ms = SelfTest.ms(t0.duration(to: .now))
                    let file = out.appendingPathComponent("\(language.rawValue)-\(name(voice))-\(i + 1).wav")
                    SelfTest.writeWAV(samples, sampleRate: rate, to: file)
                    let heard = (try? await TinyASR.shared.transcribe(resampled(samples, from: rate, to: 16_000),
                                                                      model: language == .uzbek ? .uzbek : .russianEnglish).text) ?? "?"
                    let row: [String: Any] = ["lang": language.rawValue, "voice": name(voice), "text": text, "ms": ms,
                                              "audio_ms": Int(Double(samples.count) / rate * 1000), "heard": heard]
                    print(line(row))
                }
            }
        }
    }

    private static func line(_ row: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys, .withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    private static func name(_ voice: Voices.Voice) -> String {
        switch voice {
        case .tinyVoca(let v): v.id
        case .piper(let folder): "piper:\(folder)"
        case .gapiring: "gapiring:\(GapiringSynth.voice)"
        case .apple(let n): "apple:\(n)"
        }
    }

    /// The neural voices only: Apple's are the system's, and their timing says nothing about Aethera.
    private static func renderer(_ voice: Voices.Voice) -> ((String) async -> ([Float], Double)?)? {
        switch voice {
        case .tinyVoca(let v):
            guard let dir = TinyVocaSynth.bundledDirectory, let synth = try? TinyVocaSynth(directory: dir) else { return nil }
            return { text in (await synth.synthesize(text, voice: v, speed: Speaker.pace), TinyVocaSynth.sampleRate) }
        case .piper(let folder):
            guard let synth = PiperSynth(voiceDir: PiperSynth.voicesRoot.appendingPathComponent(folder),
                                         prosody: PiperSynth.chosen[folder]) else { return nil }
            return { text in (await synth.synthesize(text, speed: Speaker.pace), synth.sampleRate) }
        case .gapiring:
            guard let dir = GapiringSynth.bundledDirectory, let synth = try? GapiringSynth(directory: dir) else { return nil }
            return { text in (await synth.synthesize(text), GapiringSynth.sampleRate) }
        case .apple:
            return nil
        }
    }

    /// Linear interpolation: enough for the speech model to hear a voice back, not for listening.
    static func resampled(_ samples: [Float], from rate: Double, to target: Double) -> [Float] {
        guard rate != target, samples.count > 1 else { return samples }
        let count = Int(Double(samples.count) * target / rate)
        let step = rate / target
        return (0..<count).map { i in
            let x = Double(i) * step
            let j = min(Int(x), samples.count - 2)
            let f = Float(x - Double(j))
            return samples[j] * (1 - f) + samples[j + 1] * f
        }
    }
}
