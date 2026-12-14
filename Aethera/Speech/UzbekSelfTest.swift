import Darwin
import Foundation

/// `--selftest-uzbek-stt DIR --out FILE`: every 16 kHz mono .wav in DIR through the Uzbek dictation model, as a
/// dictation press would run it. Measures load time, time per clip and the app's memory; the texts go to FILE
/// (JSON lines) for scoring against a reference — they are not printed.
enum UzbekSelfTest {
    /// `press`: skip the warm-up and time the first clip from the call, like a key press on a cold model.
    static func run(directory: URL, out: URL?, press: Bool = false) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard UzbekTranscriber.isInstalled() else {
            print(#"{"error":"uzbek model not installed","folder":"\#(ModelPaths.tinyasr.path)"}"#)
            return
        }
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "wav" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let stt = UzbekTranscriber()
        let before = footprintMB()
        let t0 = ContinuousClock.now
        if press {
            print(#"{"mode":"press, no warm-up"}"#)
        } else {
            do { try await stt.warmUp() } catch {
                print(#"{"error":"load failed: \#(String(describing: error))"}"#)
                return
            }
        }
        let loadMs = ms(t0.duration(to: .now))
        print(#"{"load_ms":\#(loadMs),"mb_before":\#(before),"mb_loaded":\#(footprintMB()),"models":"\#(ModelPaths.tinyasr.path)"}"#)
        var lines: [String] = []
        var rows: [(audio: Double, ms: Int)] = []
        for file in files {
            guard let samples = AudioSelfTest.load(file) else {
                print(#"{"file":"\#(file.lastPathComponent)","error":"not 16 kHz wav"}"#)
                continue
            }
            let audio = Double(samples.count) / 16_000
            // The dictation path sends Uzbek audio only when Silero hears speech: report what it would have done.
            if SpeechEndpointer.containsSpeech(samples) == false {
                print(#"{"file":"\#(file.lastPathComponent)","audio_s":\#(String(format: "%.1f", audio)),"skipped":"no speech"}"#)
                continue
            }
            guard let r = try? await stt.transcribe(samples) else {
                print(#"{"file":"\#(file.lastPathComponent)","error":"transcribe failed"}"#)
                continue
            }
            let took = Int(r.seconds * 1000)
            rows.append((audio, took))
            print(#"{"file":"\#(file.lastPathComponent)","audio_s":\#(String(format: "%.1f", audio)),"ms":\#(took),"since_start_ms":\#(ms(t0.duration(to: .now))),"chars":\#(r.text.count)}"#)
            let record: [String: Any] = ["file": file.lastPathComponent, "text": r.text, "ms": took]
            if let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) {
                lines.append(String(decoding: data, as: UTF8.self))
            }
        }
        if let out { try? (lines.joined(separator: "\n") + "\n").write(to: out, atomically: true, encoding: .utf8) }
        let audioTotal = rows.reduce(0) { $0 + $1.audio }
        let msTotal = rows.reduce(0) { $0 + $1.ms }
        let rtf = audioTotal > 0 ? Double(msTotal) / 1000 / audioTotal : 0
        print(#"{"clips":\#(rows.count),"audio_s":\#(String(format: "%.1f", audioTotal)),"stt_s":\#(String(format: "%.1f", Double(msTotal) / 1000)),"rtf":\#(String(format: "%.3f", rtf)),"mb_peak_after":\#(footprintMB())}"#)
    }

    /// `--selftest-dictation-auto DIR`: the automatic-language decision for every clip, exactly as a press makes it —
    /// tinylid and the en-ru-uk model together, the uz model only when tinylid hears Uzbek, which text would be typed —
    /// next to the same press decided by the words alone (every press asks the uz model, as until 2026-12-04) and by
    /// tinylid alone. Numbers only, never the text. Clips whose name contains "_uz" are Uzbek; the rest Russian/English.
    /// `voice`: decide as a voice command does (the Uzbek text must also read as Uzbek).
    static func runAuto(directory: URL, voice: Bool = false) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension.lowercased() == "wav" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let russianEnglish = Transcriber()
        let engine = AutoDictationEngine(russianEnglish: russianEnglish, uzbek: UzbekTranscriber())
        try? await engine.warmUp()
        try? await UzbekTranscriber().warmUp()
        try? await TinyLID.shared.warmUp()  // the clips are timed, not the loads
        print(#"{"tinylid":\#(TinyLID.isInstalled()),"voice":\#(voice)}"#)
        typealias Score = (right: Int, total: Int)
        var app: (uz: Score, other: Score) = ((0, 0), (0, 0)), words = app, lid = app
        var appMs: [Int] = [], wordsMs: [Int] = [], lidMs: [Int] = []
        func count(_ s: inout (uz: Score, other: Score), _ expectUz: Bool, _ ok: Bool) {
            if expectUz { s.uz = (s.uz.right + (ok ? 1 : 0), s.uz.total + 1) } else {
                s.other = (s.other.right + (ok ? 1 : 0), s.other.total + 1)
            }
        }
        for file in files {
            guard let samples = AudioSelfTest.load(file) else { continue }
            let expectUz = file.lastPathComponent.contains("_uz")
            // As the app: tinylid alongside the en-ru-uk model, then the uz model if tinylid said Uzbek.
            let t0 = ContinuousClock.now
            async let heard = AutoDictationEngine.language(samples)
            guard let p = try? await russianEnglish.transcribe(samples) else { continue }
            let guess = await heard
            let chosen = await engine.secondOpinion(p, samples, language: guess, checkWords: voice)
            let took = ms(t0.duration(to: .now))
            // The words alone: the uz model on every press after the en-ru-uk one (its time + this second pass).
            let t1 = ContinuousClock.now
            let byWords = await engine.secondOpinion(p, samples, language: nil, checkWords: voice)
            let wordsTook = Int(p.seconds * 1000) + ms(t1.duration(to: .now))
            let lidTook = Int((guess?.seconds ?? 0) * 1000)
            appMs.append(took); wordsMs.append(wordsTook); lidMs.append(lidTook)
            count(&app, expectUz, chosen.uzbek == expectUz)
            count(&words, expectUz, byWords.uzbek == expectUz)
            if let guess { count(&lid, expectUz, (guess.language == .uzbek) == expectUz) }
            let heardAs = guess.map { "\($0.language.rawValue)" } ?? "-"
            let sure = guess.map { String(format: "%.2f", $0.sureness) } ?? "-"
            print(#"{"file":"\#(file.lastPathComponent)","audio_s":\#(String(format: "%.1f", Double(samples.count) / 16_000)),"tinylid":"\#(heardAs)","sure":"\#(sure)","lid_ms":\#(lidTook),"ms":\#(took),"words_ms":\#(wordsTook),"typed":"\#(chosen.uzbek ? "uzbek" : "ru/en")","words_typed":"\#(byWords.uzbek ? "uzbek" : "ru/en")","ok":\#(chosen.uzbek == expectUz)}"#)
        }
        func line(_ name: String, _ s: (uz: Score, other: Score)) -> String {
            #""\#(name)":{"uzbek_right":"\#(s.uz.right)/\#(s.uz.total)","ru_en_right":"\#(s.other.right)/\#(s.other.total)"}"#
        }
        func spread(_ v: [Int]) -> String {
            let s = v.sorted()
            guard !s.isEmpty else { return "{}" }
            return #"{"median":\#(s[s.count / 2]),"p90":\#(s[min(s.count - 1, s.count * 9 / 10)]),"max":\#(s[s.count - 1])}"#
        }
        print("{" + [line("app", app), line("words_only", words), line("tinylid_only", lid),
                     #""ms":\#(spread(appMs))"#, #""words_ms":\#(spread(wordsMs))"#, #""lid_ms":\#(spread(lidMs))"#]
            .joined(separator: ",") + "}")
    }

    /// The app's physical memory footprint (what Activity Monitor shows as "Memory"), in MB.
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }

    private static func ms(_ d: Duration) -> Int {
        Int(d.components.seconds * 1000) + Int(d.components.attoseconds / 1_000_000_000_000_000)
    }
}
