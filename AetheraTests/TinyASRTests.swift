import Foundation
import Testing
@testable import Aethera

// Owner 2026-12-03: Aethera hears speech with Telegram's tinyasr models (en-ru-uk for Russian/English, uz for Uzbek)
// instead of Parakeet + Kotib (Parakeet's fallback went on 2026-12-04). tinyasr gives no confidence, so every decision
// that used one reads the words instead: the uz model's text counts as Uzbek only when it reads as Uzbek
// (UzbekText.mostlyUzbek).
@Suite("tinyasr")
struct TinyASRTests {
    @Test("A piece's JSON becomes timed words; empty words are dropped; broken JSON is no words, not a crash")
    func wordsFromJSON() {
        let json = #"[{"text":"Привет","start":0.12,"end":0.5},{"text":"","start":0.5,"end":0.6},{"text":"мир","start":0.6,"end":0.9}]"#
        let words = TinyASR.words(json: json, uzbek: false)
        #expect(words.map(\.word) == ["Привет", "мир"])
        #expect(abs(words[0].startTime - 0.12) < 0.0001 && abs(words[1].endTime - 0.9) < 0.0001)
        #expect(TinyASR.words(json: "not json", uzbek: false).isEmpty)
    }

    @Test("The uz model's ö ğ ç ş ʼ become Aethera's Uzbek spelling (o' g' ch sh ') — only for the uz model")
    func uzbekSpelling() {
        #expect(TinyASR.uzbekSpelling("Öz ğoyamni çiqardim, şu maʼlum") == "O'z g'oyamni chiqardim, shu ma'lum")
        #expect(TinyASR.uzbekSpelling("Çoy Şahar Ğalaba") == "Choy Shahar G'alaba")
        let json = #"[{"text":"köp","start":0,"end":0.3}]"#
        #expect(TinyASR.words(json: json, uzbek: true).map(\.word) == ["ko'p"])
        #expect(TinyASR.words(json: json, uzbek: false).map(\.word) == ["köp"])  // the en-ru model's text is untouched
    }

    @Test("Installed only with both models and the VAD — a half-copied folder is not installed")
    func installedCheck() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tinyasr-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in ["en-ru-uk.tzf", "uz.tzf"] { try Data([0]).write(to: dir.appendingPathComponent(name)) }
        #expect(!TinyASR.isInstalled(at: dir))
        try Data([0]).write(to: dir.appendingPathComponent("silero_vad.onnx"))
        #expect(TinyASR.isInstalled(at: dir))
    }

    @Test("A missing model is an error the owner sees, not silence")
    func missingModelFailsLoud() async {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("tinyasr-\(UUID())", isDirectory: true)
        let asr = TinyASR(folder: empty)
        await #expect(throws: TinyASR.Failure.modelMissing("uz.tzf")) { _ = try await asr.transcribe([0], model: .uzbek) }
    }

    @Test("Mixed: the uz model listens when tinylid hears Uzbek or can't say; Russian/English skip it (one pass less)")
    func tinylidGatesUzbek() {
        #expect(AutoDictationEngine.asksUzbek(nil))  // no tinylid model, or it failed: the words decide, as before
        #expect(AutoDictationEngine.asksUzbek(TinyLID.Guess(shares: [.uzbek: 0.6, .russian: 0.3, .english: 0.1], seconds: 0)))
        #expect(!AutoDictationEngine.asksUzbek(TinyLID.Guess(shares: [.uzbek: 0.2, .russian: 0.7, .english: 0.1], seconds: 0)))
        #expect(!AutoDictationEngine.asksUzbek(TinyLID.Guess(shares: [.uzbek: 0.3, .russian: 0.1, .english: 0.5], seconds: 0)))
    }

    @Test("With tinyasr, the Uzbek text wins only when it reads as Uzbek; the wait counts both models")
    func pickByWords() {
        let ru = Transcriber.Output(text: "What's the weather like tomorrow", confidence: 1, seconds: 0.1)
        let uz = Transcriber.Output(text: "Ertaga ob-havo qanday bo'ladi, menga ayt", confidence: 1, seconds: 0.1, uzbek: true)
        let won = AutoDictationEngine.pick(russianEnglish: ru, uzbek: uz)
        #expect(won.text == uz.text && won.uzbek)
        #expect(abs(won.seconds - 0.2) < 0.001)
        // English speech: the uz model writes words that don't read as Uzbek → English stays.
        let lost = AutoDictationEngine.pick(russianEnglish: ru, uzbek: Transcriber.Output(
            text: "Wats the weather like tomorrow", confidence: 1, seconds: 0.1, uzbek: true))
        #expect(lost.text == ru.text && !lost.uzbek)
        // The uz model heard nothing: the other text stays.
        let empty = AutoDictationEngine.pick(russianEnglish: ru, uzbek: Transcriber.Output(text: "", confidence: 1, seconds: 0))
        #expect(empty.text == ru.text)
    }

    @Test("Uzbek mode, tinyasr: English or Russian is outside only when neither text reads as Uzbek")
    func outsideUzbekByWords() {
        let english = Transcriber.Output(text: "What's the weather like tomorrow", confidence: 1, seconds: 0)
        #expect(AssistantController.saidInRussianOrEnglish(english, uzbek: "Wats the weather like tomorrow", voice: nil))
        #expect(!AssistantController.saidInRussianOrEnglish(english, uzbek: "Ertaga ob-havo qanday bo'ladi, menga ayt", voice: nil))
        let heardNothing = Transcriber.Output(text: "", confidence: 1, seconds: 0)
        #expect(!AssistantController.saidInRussianOrEnglish(heardNothing, uzbek: nil, voice: nil))
    }

    /// What both models really wrote for everyday Uzbek said by the Uzbek voice: refused until 2026-12-15, because the word
    /// list knows about 1,000 words.
    @Test("Uzbek mode: when the voice itself sounds Uzbek, one known word in five is enough", arguments: [
        ("Visual Studio Code.", "Visual Studio kodini ochib ber."),
        ("No ever saw also filed on dashboard coliber.", "Noyabr savdosi faylidan dashboard qilib ber."),
        ("Телеграммный ящик тур, директор Киотте.", "Telegramni yashirib tur, direktor kelyapti."),
        ("Дельдора Ньёзова.", "Dildora Niyozova."),
    ])
    func uzbekVoice(_ russianEnglish: String, _ uzbek: String) {
        let heard = Transcriber.Output(text: russianEnglish, confidence: 1, seconds: 0)
        #expect(!AssistantController.saidInRussianOrEnglish(heard, uzbek: uzbek, voice: .uzbek))
        #expect(AssistantController.saidInRussianOrEnglish(heard, uzbek: uzbek, voice: .english))
    }

    @Test("Uzbek mode: an accent alone lets no English or Russian in; a short answer to Aethera's question is never refused")
    func accentAndAnswers() {
        let english = Transcriber.Output(text: "Open your skills list in the window.", confidence: 1, seconds: 0)
        #expect(AssistantController.saidInRussianOrEnglish(english, uzbek: "Open more skills list in the window.", voice: .uzbek))
        let band = Transcriber.Output(text: "Linkin Park.", confidence: 1, seconds: 0)
        #expect(AssistantController.saidInRussianOrEnglish(band, uzbek: "Linkin Park", voice: .english))
        #expect(!AssistantController.saidInRussianOrEnglish(band, uzbek: "Linkin Park", voice: .english, answering: true))
        #expect(AssistantController.saidInRussianOrEnglish(english, uzbek: "Open skils", voice: .english, answering: true))
    }

    @Test("Word times count from the caller's first sample: the half-second padding is taken back, never below 0")
    func paddingShift() {
        let json = #"[{"text":"ha","start":0.4,"end":0.9},{"text":"mayli","start":1.0,"end":1.5}]"#
        let words = TinyASR.words(json: json, uzbek: true, shift: Double(TinyASR.pad) / 16_000)
        #expect(words.map(\.startTime) == [0, 0.5])
        #expect(abs(words[0].endTime - 0.4) < 0.0001 && abs(words[1].endTime - 1.0) < 0.0001)
    }

    @Test("One word is judged on its own: Uzbek short answers yes, English/Russian words and two-word texts no")
    func oneUzbekWord() {
        for w in ["Mayli.", "ha", "Yo'q", "albatta", "Rahmat!"] { #expect(UzbekText.uzbekWord(w), "\(w)") }
        for w in ["Stop", "Okay", "Майли", "", "mayli rahmat"] { #expect(!UzbekText.uzbekWord(w), "\(w)") }
    }

    @Test("Uzbek mode, tinyasr: one word is too little to call outside — 'bas' isn't in the word list; two English words are")
    func oneWordReplyStaysUzbek() {
        let cyrillic = Transcriber.Output(text: "Майли.", confidence: 1, seconds: 0)
        #expect(!AssistantController.saidInRussianOrEnglish(cyrillic, uzbek: "Mayli.", voice: nil))
        let bas = Transcriber.Output(text: "Бас.", confidence: 1, seconds: 0)
        #expect(!AssistantController.saidInRussianOrEnglish(bas, uzbek: "Bas.", voice: nil))
        let english = Transcriber.Output(text: "Stop it now.", confidence: 1, seconds: 0)
        #expect(AssistantController.saidInRussianOrEnglish(english, uzbek: "Stop it nau.", voice: nil))
        // A one-word Uzbek reply the en-ru model heard as two words still stays Uzbek.
        let split = Transcriber.Output(text: "My lee.", confidence: 1, seconds: 0)
        #expect(!AssistantController.saidInRussianOrEnglish(split, uzbek: "Mayli.", voice: nil))
    }

    @Test("Only a clip of up to 3 s that came back empty is heard again (one 'Да' must not vanish); longer is silence or noise")
    func shortEmptyIsHeardAgain() {
        #expect(TinyASR.retriesShort(16_000))
        #expect(TinyASR.retriesShort(48_000))
        #expect(!TinyASR.retriesShort(48_001))
        #expect(!TinyASR.retriesShort(0))
    }

    @Test("Said twice: pad · clip · gap · clip · pad, so the word lands where firstCopy looks for it")
    func twiceLayout() {
        let clip: [Float] = [0.5, -0.5, 0.25]
        let twice = TinyASR.twice(clip)
        #expect(twice.count == 2 * TinyASR.pad + 2 * clip.count + TinyASR.gap)
        #expect(Array(twice[TinyASR.pad..<(TinyASR.pad + 3)]) == clip)
        let second = TinyASR.pad + clip.count + TinyASR.gap
        #expect(Array(twice[second..<(second + 3)]) == clip)
        #expect(twice[..<TinyASR.pad].allSatisfy { $0 == 0 } && twice[(TinyASR.pad + 3)..<second].allSatisfy { $0 == 0 })
        #expect(TinyASR.padded(clip, 2) == [0, 0, 0.5, -0.5, 0.25, 0, 0])
    }

    @Test("Of the doubled clip one copy's words come back: the first's without the comma, else the second's moved back")
    func oneCopyOfTwice() {
        let samples = 16_000  // a 1 s clip: the second copy starts at 1.25 s
        let words = { (json: String) in TinyASR.words(json: json, uzbek: false) }
        let both = words(#"[{"text":"Да,","start":0.2,"end":0.5},{"text":"да.","start":1.45,"end":1.75}]"#)
        let first = TinyASR.firstCopy(both, samples: samples)
        #expect(first.map(\.word) == ["Да"])
        #expect(first.first?.startTime == 0.2)
        // Only the second copy was heard: its word, timed from the clip's start.
        let late = TinyASR.firstCopy(words(#"[{"text":"Stop.","start":1.45,"end":1.75}]"#), samples: samples)
        #expect(late.map(\.word) == ["Stop."])
        #expect(abs((late.first?.startTime ?? -1) - 0.2) < 0.0001 && abs((late.first?.endTime ?? -1) - 0.5) < 0.0001)
        #expect(TinyASR.firstCopy([], samples: samples).isEmpty)
        // Two words in the first copy: only the last one's comma goes.
        let two = TinyASR.firstCopy(words(#"[{"text":"Ha,","start":0.1,"end":0.3},{"text":"mayli,","start":0.4,"end":0.8}]"#),
                                    samples: samples)
        #expect(two.map(\.word) == ["Ha,", "mayli"])
    }

    @Test("Automatic, tinyasr: a one-word Uzbek reply keeps its Uzbek text")
    func oneWordPick() {
        let ru = Transcriber.Output(text: "Майли", confidence: 1, seconds: 0.1)
        let uz = Transcriber.Output(text: "Mayli", confidence: 1, seconds: 0.1, uzbek: true)
        #expect(AutoDictationEngine.pick(russianEnglish: ru, uzbek: uz).text == "Mayli")
    }

    @Test("Without tinyasr's models there is no Uzbek: a loud error, not a quiet switch to the Russian/English model")
    func noUzbekWithoutTinyASR() async {
        let stt = UzbekTranscriber(tinyasr: false)
        #expect(await stt.isReady == false)
        await #expect(throws: UzbekTranscriber.Failure.modelMissing) { try await stt.warmUp() }
        await #expect(throws: UzbekTranscriber.Failure.modelMissing) { _ = try await stt.transcribe([0, 0, 0]) }
    }

    @Test("Without tinyasr's models nothing is heard: Russian/English throws too — Parakeet no longer stands in")
    func noSpeechWithoutTinyASR() async {
        let stt = Transcriber(tinyasr: false)
        #expect(await stt.isReady == false)
        await #expect(throws: TinyASR.Failure.modelMissing("en-ru-uk.tzf")) { try await stt.warmUp() }
        await #expect(throws: TinyASR.Failure.modelMissing("en-ru-uk.tzf")) { _ = try await stt.transcribe([0, 0, 0]) }
    }

    @Test("Real models, when on this Mac: silence is no words, in both models",
          .enabled(if: TinyASR.isInstalled()))
    func silenceIsNoWords() async throws {
        let silence = [Float](repeating: 0, count: 16_000)
        let asr = TinyASR(idleUnload: 1)
        #expect(try await asr.transcribe(silence, model: .uzbek).text.isEmpty)
        #expect(try await asr.transcribe(silence, model: .russianEnglish).text.isEmpty)
    }
}

/// tinypar (tinyasr 25cfa0b) writes line and paragraph breaks into a dictated piece over 300 characters. Only dictation
/// types them, and never into a terminal or code editor, where a line break can run the command.
@Suite("Paragraph breaks")
struct ParagraphBreakTests {
    private func w(_ word: String) -> TinyASR.WordTiming { TinyASR.WordTiming(word: word, startTime: 0, endTime: 0) }

    @Test("Breaks arrive as words; the text with breaks puts each in place of the space before the next word")
    func joined() {
        let json = #"[{"text":"One.","start":0.1,"end":0.4},{"text":"\n\n","start":0.5,"end":0.5},"# +
            #"{"text":"Two.","start":0.5,"end":0.8},{"text":"\n","start":0.9,"end":0.9},{"text":"Three.","start":0.9,"end":1.2}]"#
        let words = TinyASR.words(json: json, uzbek: false)
        #expect(words.map(\.word) == ["One.", "\n\n", "Two.", "\n", "Three."])
        #expect(TinyASR.paragraphs(words) == "One.\n\nTwo.\nThree.")
        #expect(words.filter { !TinyASR.isBreak($0.word) }.map(\.word) == ["One.", "Two.", "Three."])
        // A break before any word starts nothing.
        #expect(TinyASR.paragraphs([w("\n\n"), w("One.")]) == "One.")
    }

    @Test("Only apps known to take breaks get them — terminals, code editors and unknown apps never do, whatever dictation level the user set")
    @MainActor func codeApps() {
        let stt = Transcriber.Output(text: "ls -la. Then cd home.", confidence: 1, seconds: 0,
                                     paragraphs: "ls -la.\n\nThen cd home.")
        for app in ["com.apple.Terminal", "com.googlecode.iterm2", "com.apple.dt.Xcode", "com.microsoft.VSCode",
                    "com.todesktop.230313mzl4w4u92", "com.jetbrains.intellij", "dev.zed.Zed", "io.some.new-terminal"] {
            #expect(DictationParagraphs.text(stt, in: app) == "ls -la. Then cd home.", "\(app)")
        }
        // The level table is the user's to edit; the rule does not read it.
        let settings = AppSettings(defaults: UserDefaults(suiteName: "paragraphs-\(UUID())")!)
        settings.dictationAppStyles["com.apple.Terminal"] = .polished
        #expect(DictationParagraphs.text(stt, in: "com.apple.Terminal") == "ls -la. Then cd home.")
        #expect(DictationParagraphs.text(stt, in: "com.apple.Notes") == "ls -la.\n\nThen cd home.")
        #expect(DictationParagraphs.text(stt, in: nil) == "ls -la. Then cd home.")
    }

    @Test("Right before the paste: breaks become spaces unless the app in front takes them (it may have changed meanwhile)")
    func fitted() {
        #expect(DictationParagraphs.fitted("echo one.\n\nrm -rf x\n", for: "com.apple.Terminal") == "echo one. rm -rf x ")
        #expect(DictationParagraphs.fitted("One.\r\nTwo.", for: nil) == "One. Two.")
        #expect(DictationParagraphs.fitted("One.\n\nTwo.", for: "com.apple.Notes") == "One.\n\nTwo.")
        #expect(DictationParagraphs.fitted("No breaks.", for: "com.apple.Terminal") == "No breaks.")
    }

    @Test("Each paragraph keeps the break after it, so leveled pieces join back the same way")
    func split() {
        let parts = DictationParagraphs.split("A.\n\nB.\nC.")
        #expect(parts.map(\.text) == ["A.", "B.", "C."])
        #expect(parts.map(\.separator) == ["\n\n", "\n", ""])
        #expect(DictationParagraphs.split("No breaks.").map(\.text) == ["No breaks."])
    }
}
