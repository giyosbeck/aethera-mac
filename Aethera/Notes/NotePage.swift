import AVFoundation
import Foundation

/// One finished note: who spoke, what was said, and what the local model made of it.
struct NoteDocument: Sendable {
    enum Source: Sendable, Equatable {
        /// Recorded live: microphone (the owner) + the Mac's sound (the others).
        case call
        /// "Transcribe a file…" or a file dropped on the notch.
        case file(String)
    }

    var title: String
    var started: Date
    var seconds: Double
    var source: Source
    var speakers: [NoteSpeaker]
    var lines: [NoteLine]
    var summary: NoteSummary?
    var language: SpokenLanguage
    /// Plain warnings for the footer ("the Mac's sound was silent", "speakers not told apart").
    var remarks: [String] = []

    var words: Int { lines.reduce(0) { $0 + $1.text.split(separator: " ").count } }
    var transcript: String { NoteBuilder.plain(lines, speakers: speakers) }
}

/// Notes on disk: ~/Documents/Aethera/Notes/<date time> — <title>.html, the raw transcript next to it (.txt) and, when
/// kept, the audio (<stem> audio/). The folder is injectable so tests and snapshots never touch the owner's notes.
enum NoteStore {
    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/Notes", isDirectory: true)
    }

    /// Where a recording's WAV files live until the note is written (Application Support, not Documents).
    static var workFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/notes-work", isDirectory: true)
    }

    /// Recordings a crash interrupted (NotesController.recoverLeftovers).
    static var unfinishedFolder: URL { folder.appendingPathComponent("Unfinished", isDirectory: true) }
    /// A WAV header alone: nothing was recorded.
    static let emptyWAV = 44

    /// Moves every leftover recording folder that holds audio into `target` (named by its date), deletes the empty
    /// ones, and returns how many were kept.
    nonisolated static func moveLeftovers(from work: URL, to target: URL, name: String) -> Int {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: work, includingPropertiesForKeys: [.creationDateKey],
                                                     options: .skipsHiddenFiles) else { return 0 }
        var moved = 0
        for dir in dirs {
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            let audio = files.filter { ((try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) > emptyWAV }
            guard !audio.isEmpty else { try? fm.removeItem(at: dir); continue }
            let made = (try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            var destination = target.appendingPathComponent(stem(date: made, title: name))
            if fm.fileExists(atPath: destination.path) { destination = target.appendingPathComponent(dir.lastPathComponent) }
            do {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                try fm.moveItem(at: dir, to: destination)
                moved += 1
            } catch {
                Log.app.error("notes: an unfinished recording couldn't be moved: \(error.localizedDescription, privacy: .public)")
            }
        }
        return moved
    }

    /// "2026-11-17 1405 — Budget review": sorts by date in Finder, readable, no characters Finder or HTML links mind.
    nonisolated static func stem(date: Date, title: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmm"
        let clean = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")).joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
        let short = String(clean.prefix(60)).trimmingCharacters(in: .whitespaces)
        return "\(f.string(from: date)) — \(short.isEmpty ? "Notes" : short)"
    }

    /// A stem not used yet in `folder` (two notes in the same minute with the same title get " 2", " 3"…).
    nonisolated static func freeStem(_ stem: String, in folder: URL) -> String {
        let taken = { (s: String) in FileManager.default.fileExists(atPath: folder.appendingPathComponent(s + ".html").path) }
        guard taken(stem) else { return stem }
        return (2...999).lazy.map { "\(stem) \($0)" }.first { !taken($0) } ?? stem + " " + UUID().uuidString.prefix(4)
    }

    /// Writes the page and the transcript; returns the page.
    static func save(_ doc: NoteDocument, in folder: URL = folder) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = freeStem(stem(date: doc.started, title: doc.title), in: folder)
        let page = folder.appendingPathComponent(stem + ".html")
        try NotePage.html(doc).write(to: page, atomically: true, encoding: .utf8)
        try doc.transcript.write(to: folder.appendingPathComponent(stem + ".txt"), atomically: true, encoding: .utf8)
        return page
    }

    /// Keeps a recording's channels next to the note as small AAC files (~0.2 MB a minute each).
    static func keepAudio(_ wavs: [URL], for page: URL) {
        let dirURL = page.deletingLastPathComponent()
            .appendingPathComponent(page.deletingPathExtension().lastPathComponent + " audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        for wav in wavs where FileManager.default.fileExists(atPath: wav.path) {
            let out = dirURL.appendingPathComponent(wav.deletingPathExtension().lastPathComponent + ".m4a")
            if !compress(wav, to: out) {
                try? FileManager.default.copyItem(at: wav, to: dirURL.appendingPathComponent(wav.lastPathComponent))
            }
        }
    }

    private static func compress(_ wav: URL, to out: URL) -> Bool {
        guard let input = try? AVAudioFile(forReading: wav),
              let output = try? AVAudioFile(forWriting: out, settings: [
                  AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: NoteChannel.sampleRate,
                  AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000,
              ], commonFormat: .pcmFormatFloat32, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 16_000) else { return false }
        while input.framePosition < input.length {
            guard (try? input.read(into: buffer)) != nil, buffer.frameLength > 0, (try? output.write(from: buffer)) != nil
            else { return false }
        }
        return true
    }

    /// Everything that belongs to a note: the page, its transcript and its kept audio.
    nonisolated static func parts(of page: URL) -> [URL] {
        let stem = page.deletingPathExtension().lastPathComponent
        let folder = page.deletingLastPathComponent()
        return [page, folder.appendingPathComponent(stem + ".txt"), folder.appendingPathComponent(stem + " audio", isDirectory: true)]
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Moves a note (page, transcript, audio) to the Trash — recoverable, never deleted outright.
    static func trash(_ page: URL) -> Bool {
        parts(of: page).allSatisfy { (try? FileManager.default.trashItem(at: $0, resultingItemURL: nil)) != nil }
    }

    /// The notes, newest first.
    static func list(in folder: URL = folder) -> [URL] {
        AppWindowState.files(in: folder).filter { $0.pathExtension == "html" }
    }

    /// "2026-11-17 1405 — Budget review.html" → "Budget review".
    nonisolated static func title(of page: URL) -> String {
        let name = page.deletingPathExtension().lastPathComponent
        return name.components(separatedBy: " — ").dropFirst().joined(separator: " — ").nonEmpty ?? name
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// The note as a page, built by code — the transcript and the model's words are escaped like any untrusted text.
/// Same look as the research report: light and dark, readable on a phone.
enum NotePage {
    nonisolated static func html(_ d: NoteDocument) -> String {
        let ru = d.language == .russian
        func t(_ en: String, _ rus: String) -> String { ru ? rus : en }
        let f = DateFormatter()
        f.locale = Locale(identifier: ru ? "ru_RU" : "en_US")
        f.dateFormat = "d MMMM yyyy, HH:mm"
        let kind: String = {
            switch d.source {
            case .call: return t("Call notes", "Заметки звонка")
            case .file(let name): return t("Notes from ", "Заметки из ") + name
            }
        }()
        let s = d.summary
        let kpis: [(String, String)] = [
            (NoteBuilder.clock(d.seconds), t("long", "длительность")),
            (String(d.speakers.count), t("speakers", "говорящих")),
            (String(d.words), t("words", "слов")),
            (String(s?.actions.count ?? 0), t("action items", "задач")),
        ]
        var body = "<header><p class=eyebrow>\(esc(kind)) · \(esc(f.string(from: d.started)))</p>"
            + "<h1>\(esc(d.title))</h1><div class=kpis>"
            + kpis.map { "<div class=k><b>\(esc($0.0))</b><span>\(esc($0.1))</span></div>" }.joined() + "</div></header>"
        if let s {
            if !s.summary.isEmpty {
                body += "<section class=card><h2>\(esc(t("Summary", "Кратко")))</h2><p>\(esc(s.summary))</p></section>"
            }
            if !s.points.isEmpty {
                body += "<section class=card><h2>\(esc(t("Key points", "Главное")))</h2><ul>"
                    + s.points.map { "<li>\(esc($0))</li>" }.joined() + "</ul></section>"
            }
            let actions = s.actions.isEmpty ? "<p class=muted>\(esc(t("No tasks were agreed in the transcript.", "В разговоре задач не договорились.")))</p>"
                : "<ul class=todo>" + s.actions.map { "<li>\(esc($0))</li>" }.joined() + "</ul>"
            body += "<section class='card act'><h2>\(esc(t("Action items", "Задачи")))</h2>\(actions)</section>"
        } else if !d.lines.isEmpty {
            body += "<section class='card warn'><h2>\(esc(t("No summary", "Без сводки")))</h2><p>"
                + esc(t("No AI answered (Settings → AI), so only the transcript is here.",
                        "ИИ не ответил (Настройки → ИИ) — здесь только расшифровка.")) + "</p></section>"
        }
        let names = Dictionary(uniqueKeysWithValues: d.speakers.enumerated().map { ($1.id, ($1.name, $0)) })
        let rows = d.lines.map { line -> String in
            let (name, i) = names[line.speaker] ?? (line.speaker, 0)
            return "<div class=line><time>\(esc(NoteBuilder.clock(line.start)))</time><b class=s\(i % 6)>\(esc(name))</b>"
                + "<p>\(esc(line.text))</p></div>"
        }.joined()
        let empty = "<p class=muted>\(esc(t("No speech was heard.", "Речи не было слышно.")))</p>"
        body += "<section class=card><h2>\(esc(t("Transcript", "Расшифровка")))</h2>\(d.lines.isEmpty ? empty : rows)</section>"
        var notes = [t("Speech by tinyasr and tinylid (Telegram's models) and speakers by pyannote (FluidAudio), on this Mac; the summary by the AI connected in Settings, which received the transcript.",
                       "Речь — tinyasr и tinylid (модели Telegram), говорящие — pyannote (FluidAudio), на этом Mac; сводка — ИИ из настроек, ему была отправлена расшифровка.")]
        notes.append(t("The summary keeps only names and numbers found in the transcript — still check what matters.",
                       "В сводке оставлены только имена и числа из расшифровки — важное всё же проверьте."))
        notes += d.remarks
        body += "<footer>" + notes.map { "<p>\(esc($0))</p>" }.joined() + "</footer>"
        return """
        <!doctype html><html lang="\(ru ? "ru" : "en")"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1"><title>\(esc(d.title))</title><style>
        :root{--bg:#f6f7f9;--card:#fff;--ink:#14171c;--muted:#5d6673;--line:#e3e6eb;--accent:#2f5bea;--good:#16794a;--warn:#b26a00;--warnbg:#fff7e8;
        --s0:#2f5bea;--s1:#b0306a;--s2:#16794a;--s3:#8a4baf;--s4:#b26a00;--s5:#0e7490}
        @media (prefers-color-scheme:dark){:root{--bg:#0e1013;--card:#171a1f;--ink:#e9ecf1;--muted:#98a1ad;--line:#272b33;--accent:#7c9cff;--good:#5fd39a;--warn:#f0b35a;--warnbg:#241c10;
        --s0:#7c9cff;--s1:#f08cb8;--s2:#5fd39a;--s3:#c49cf0;--s4:#f0b35a;--s5:#5cc8e0}}
        *{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.6 -apple-system,BlinkMacSystemFont,"SF Pro Text",sans-serif}
        main{max-width:860px;margin:0 auto;padding:40px 20px 64px}
        .eyebrow{margin:0;color:var(--muted);font-size:13px;letter-spacing:.06em;text-transform:uppercase}
        h1{font-size:40px;line-height:1.1;margin:8px 0 24px}
        .kpis{display:grid;grid-template-columns:repeat(4,1fr);gap:12px;margin-bottom:24px}
        .k{background:var(--card);border:1px solid var(--line);border-radius:14px;padding:14px 16px}
        .k b{display:block;font-size:28px;font-variant-numeric:tabular-nums}.k span{color:var(--muted);font-size:13px}
        .card{background:var(--card);border:1px solid var(--line);border-radius:16px;padding:22px 24px;margin:0 0 16px}
        .card h2{font-size:19px;margin:0 0 10px}
        .act{border-color:color-mix(in srgb,var(--good) 45%,var(--line))}.act h2{color:var(--good)}
        .todo{list-style:none;padding:0;margin:0}.todo li{padding:6px 0 6px 30px;position:relative}
        .todo li:before{content:"";position:absolute;left:2px;top:10px;width:16px;height:16px;border:2px solid var(--good);border-radius:5px}
        .warn{background:var(--warnbg);border-color:var(--warn)}.warn h2{color:var(--warn)}
        .muted{color:var(--muted)}
        .line{display:grid;grid-template-columns:64px 120px 1fr;gap:8px;padding:8px 0;border-top:1px solid var(--line)}
        .line:first-of-type{border-top:0}.line p{margin:0}.line time{color:var(--muted);font-size:13px;font-variant-numeric:tabular-nums;padding-top:2px}
        .s0{color:var(--s0)}.s1{color:var(--s1)}.s2{color:var(--s2)}.s3{color:var(--s3)}.s4{color:var(--s4)}.s5{color:var(--s5)}
        footer{color:var(--muted);font-size:13px;margin-top:24px}
        @media (max-width:640px){h1{font-size:30px}.kpis{grid-template-columns:repeat(2,1fr)}.card{padding:18px}
        .line{grid-template-columns:52px 1fr}.line p{grid-column:1/-1}}
        </style></head><body><main>\(body)</main></body></html>
        """
    }

    nonisolated static func esc(_ s: String) -> String { DashboardMaker.esc(s) }
}
