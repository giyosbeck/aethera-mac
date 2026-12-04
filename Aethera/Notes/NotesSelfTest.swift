import Foundation

/// `Aethera --selftest-notes AUDIOFILE --out DIR [--system FILE] [--uzbek] [--no-summary]`
/// Runs the Notes pipeline end to end on files and prints the timings:
/// - one file: what "Transcribe a file…" and a file dropped on the notch do (transcribe → speakers → summary → page);
/// - with `--system FILE`: a call — AUDIOFILE is the microphone, FILE what the Mac played, both through the same
///   channels, chunker, echo filter and diarizer a live recording uses (only the capture itself is not exercised).
/// The note goes to DIR, never to ~/Documents.
enum NotesSelfTest {
    static func run(_ args: [String]) async {
        guard let i = args.firstIndex(of: "--selftest-notes"), args.indices.contains(i + 1) else { return }
        let input = URL(fileURLWithPath: args[i + 1])
        let value = { (flag: String) in args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
        let out = URL(fileURLWithPath: value("--out") ?? FileManager.default.temporaryDirectory.appendingPathComponent("aethera-notes").path)
        let system = value("--system").map { URL(fileURLWithPath: $0) }
        let uzbek = args.contains("--uzbek")
        let work = out.appendingPathComponent("work-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let auto = args.contains("--auto")  // Settings → Language "Mixed", the app's default
        let engines = NoteEngines(russianEnglish: Transcriber(), uzbek: uzbek || auto ? UzbekTranscriber() : nil,
                                  mode: uzbek ? .uzbek : auto ? .auto : .russianEnglish)
        if args.contains("--controller") {
            await controller(input, out: out, capture: value("--capture").flatMap(Double.init))
            return
        }
        let t0 = ContinuousClock.now
        func ms(_ since: ContinuousClock.Instant) -> Int { SelfTest.ms(since.duration(to: .now)) }
        do {
            try await engines.russianEnglish.warmUp()
            let tLoad = ms(t0)
            let t1 = ContinuousClock.now
            var built: NotesPipeline.Built
            var seconds = 0.0
            var transcribeMs = 0, assembleMs = 0
            var uzbekShare = 0.0
            if let system {
                let mc = try NoteChannel(url: work.appendingPathComponent("mic.wav"), origin: nil)
                let sc = try NoteChannel(url: work.appendingPathComponent("system.wav"), origin: nil)
                var m = NoteTrack(), s = NoteTrack()
                try await NotesPipeline.read(input, into: mc, track: &m, engines: engines) { _ in }
                try await NotesPipeline.read(system, into: sc, track: &s, engines: engines) { _ in }
                m = await NotesPipeline.finish(mc, m)
                s = await NotesPipeline.finish(sc, s)
                transcribeMs = ms(t1)
                let t2 = ContinuousClock.now
                built = await NotesPipeline.assembleCall(mic: m, system: s)
                assembleMs = ms(t2)
                seconds = max(m.seconds, s.seconds)
                print("{\"mic_words\":\(m.words.count),\"system_words\":\(s.words.count),\"echo_words_removed\":\(built.echoRemoved)}")
            } else {
                let ch = try NoteChannel(url: work.appendingPathComponent("audio.wav"), origin: nil)
                var track = NoteTrack()
                try await NotesPipeline.read(input, into: ch, track: &track, engines: engines) { _ in }
                track = await NotesPipeline.finish(ch, track)
                transcribeMs = ms(t1)
                let t2 = ContinuousClock.now
                built = await NotesPipeline.assembleRoom(track)
                assembleMs = ms(t2)
                seconds = track.seconds
                uzbekShare = Double(track.uzbekPieces) / Double(max(1, track.pieces))
            }
            let plain = NoteBuilder.plain(built.lines, speakers: built.speakers)
            let language = NotesPipeline.summaryLanguage(transcript: plain, uzbekShare: uzbekShare, uzbekReply: .russian)
            let t3 = ContinuousClock.now
            let summary = args.contains("--no-summary") || built.lines.isEmpty ? nil
                : await NoteSummarizer().summarize(plain.components(separatedBy: "\n"), language: language)
            let summaryMs = ms(t3)
            let doc = NoteDocument(title: summary?.title ?? input.deletingPathExtension().lastPathComponent,
                                   started: .now, seconds: seconds,
                                   source: system == nil ? .file(input.lastPathComponent) : .call,
                                   speakers: built.speakers, lines: built.lines, summary: summary, language: language,
                                   remarks: built.remarks)
            let page = try NoteStore.save(doc, in: out)
            print(plain)
            if let summary {
                print("SUMMARY: \(summary.summary)\nPOINTS: \(summary.points)\nACTIONS: \(summary.actions)")
            }
            print("{\"audio_s\":\(Int(seconds)),\"model_load_ms\":\(tLoad),\"transcribe_ms\":\(transcribeMs),\"speakers_ms\":\(assembleMs),\"summary_ms\":\(summaryMs),\"total_ms\":\(ms(t0)),\"speakers\":\(built.speakers.count),\"diarized\":\(built.diarized),\"lines\":\(built.lines.count),\"words\":\(doc.words),\"summary\":\(summary != nil),\"page\":\"\(page.path)\"}")
        } catch {
            print("{\"error\":\"\(String(describing: error))\"}")
        }
    }

    /// The app's own path: NotesController with a throw-away notch and settings, notes into `out`.
    /// - file: `transcribe(file:)` → waits for idle → the note card and the cleaned work folder;
    /// - `--capture S`: a real recording for S seconds (mic + the Mac's sound) while `afplay` plays AUDIOFILE, then
    ///   Stop — the only check of the capture itself (whatever the room's mic hears goes into the temp note).
    @MainActor
    static func controller(_ input: URL, out: URL, capture: Double?) async {
        let suite = "aethera.selftest.notes.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.language = .english
        let notch = NotchModel()
        let notes = NotesController.shared
        notes.folder = out
        notes.configure(transcriber: Transcriber(), uzbek: nil, settings: settings, notch: notch)
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: NoteStore.workFolder.path)) ?? [])
        let t0 = ContinuousClock.now
        if let capture {
            let said = await notes.start()
            print("{\"start\":\"\(said)\",\"recording\":\(notes.phase.isRecording),\"notch_recording\":\(notch.notes?.recording == true)}")
            guard notes.phase.isRecording else { return }
            let player = Process()
            player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
            player.arguments = [input.path]
            try? player.run()
            try? await Task.sleep(for: .seconds(capture))
            player.terminate()
            print("{\"stop\":\"\(notes.stop())\"}")
        } else {
            notes.transcribe(file: input)
        }
        while notes.phase != .idle { try? await Task.sleep(for: .milliseconds(200)) }
        let after = Set((try? FileManager.default.contentsOfDirectory(atPath: NoteStore.workFolder.path)) ?? [])
        let page = notes.lastNote
        let text = page.flatMap { try? String(contentsOf: $0.deletingPathExtension().appendingPathExtension("txt"), encoding: .utf8) } ?? ""
        print(text)
        print("{\"total_ms\":\(SelfTest.ms(t0.duration(to: .now))),\"card\":\"\(notch.card.map { "\($0.kind)" } ?? "none")\",\"copy_chars\":\(notch.card?.copyText?.count ?? 0),\"work_left\":\(after.subtracting(before).count),\"problem\":\"\(notes.problem ?? "")\",\"page\":\"\(page?.path ?? "")\"}")
    }
}
