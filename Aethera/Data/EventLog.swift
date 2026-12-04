import Foundation
import SQLite3

/// Append-only local log of every interaction (owner decision: personal phase collects everything useful for
/// analysis and training). One row per dictation/command with per-stage timings. Lives only on this Mac.
/// Secrets never reach here: TextInserter refuses secure fields, and nothing from the clipboard is stored.
actor EventLog {
    struct Entry: Sendable, Equatable {
        var kind: String
        var app: String?
        var transcript: String
        var output: String
        var audioMs: Int
        var sttMs: Int
        var insertMs: Int
        var totalMs: Int
        var confidence: Double
        var audioFile: String?
        var error: String?
        /// Aethera commands only: routing time, the routed intent as JSON, and what Aethera said.
        var routeMs: Int = 0
        var intent: String?
        var reply: String?
    }

    private var db: OpaquePointer?

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else { throw LogError.open }
        db = handle
        let schema = """
        CREATE TABLE IF NOT EXISTS events(
          id INTEGER PRIMARY KEY, ts REAL NOT NULL, kind TEXT NOT NULL, app TEXT,
          transcript TEXT, output TEXT, audio_ms INTEGER, stt_ms INTEGER, insert_ms INTEGER, total_ms INTEGER,
          confidence REAL, audio_file TEXT, error TEXT);
        """
        guard sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK else { throw LogError.schema }
        // F2 columns; ALTER fails harmlessly when they already exist.
        for column in ["route_ms INTEGER", "intent TEXT", "reply TEXT"] {
            sqlite3_exec(handle, "ALTER TABLE events ADD COLUMN \(column)", nil, nil, nil)
        }
    }

    static func defaultURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/aethera.sqlite")
    }

    func append(_ e: Entry, at date: Date = .now) throws {
        let sql = """
        INSERT INTO events(ts,kind,app,transcript,output,audio_ms,stt_ms,insert_ms,total_ms,confidence,audio_file,error,
                           route_ms,intent,reply)
        VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw LogError.prepare }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        func text(_ i: Int32, _ s: String?) {
            if let s { sqlite3_bind_text(stmt, i, s, -1, transient) } else { sqlite3_bind_null(stmt, i) }
        }
        sqlite3_bind_double(stmt, 1, date.timeIntervalSince1970)
        text(2, e.kind); text(3, e.app); text(4, e.transcript); text(5, e.output)
        sqlite3_bind_int(stmt, 6, Int32(e.audioMs)); sqlite3_bind_int(stmt, 7, Int32(e.sttMs))
        sqlite3_bind_int(stmt, 8, Int32(e.insertMs)); sqlite3_bind_int(stmt, 9, Int32(e.totalMs))
        sqlite3_bind_double(stmt, 10, e.confidence)
        text(11, e.audioFile); text(12, e.error)
        sqlite3_bind_int(stmt, 13, Int32(e.routeMs)); text(14, e.intent); text(15, e.reply)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw LogError.write }
    }

    /// Most recent entries first — used by tests and, later, the in-app analytics page.
    struct Dictation: Sendable, Equatable, Identifiable {
        let id: Int64
        let date: Date
        let text: String
        let app: String?
    }

    /// Dictated texts, newest first (only what the data setting kept: text may be empty when only stats are kept).
    func dictations(limit: Int = 200) -> [Dictation] {
        var stmt: OpaquePointer?
        let sql = "SELECT id, ts, output, app FROM events WHERE kind = 'dictation' AND output <> '' ORDER BY ts DESC LIMIT ?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        var rows: [Dictation] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append(Dictation(id: sqlite3_column_int64(stmt, 0), date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                                  text: sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? "",
                                  app: sqlite3_column_text(stmt, 3).map { String(cString: $0) }))
        }
        return rows
    }

    /// Every dictation of the last year, for the page's statistics (words, speed, streak, apps). Rows with errors
    /// (nothing typed) are left out; rows whose text was not kept count with 0 words.
    func dictationRows(since: Date = .now.addingTimeInterval(-366 * 86_400)) -> [DictationStats.Row] {
        var stmt: OpaquePointer?
        let sql = "SELECT ts, output, audio_ms, app FROM events WHERE kind = 'dictation' AND error IS NULL AND ts >= ?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, since.timeIntervalSince1970)
        var rows: [DictationStats.Row] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let text = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
            rows.append(DictationStats.Row(date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)),
                                           words: DictationStats.wordCount(text),
                                           audioMs: Int(sqlite3_column_int(stmt, 2)),
                                           app: sqlite3_column_text(stmt, 3).map { String(cString: $0) }))
        }
        return rows
    }

    func deleteEvent(id: Int64) {
        sqlite3_exec(db, "DELETE FROM events WHERE id = \(id)", nil, nil, nil)
    }

    func recent(limit: Int = 50) throws -> [Entry] {
        let sql = """
        SELECT kind,app,transcript,output,audio_ms,stt_ms,insert_ms,total_ms,confidence,audio_file,error,
               route_ms,intent,reply
        FROM events ORDER BY id DESC LIMIT ?
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw LogError.prepare }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        func str(_ i: Int32) -> String? { sqlite3_column_text(stmt, i).map { String(cString: $0) } }
        var rows: [Entry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            rows.append(Entry(kind: str(0) ?? "", app: str(1), transcript: str(2) ?? "", output: str(3) ?? "",
                              audioMs: Int(sqlite3_column_int(stmt, 4)), sttMs: Int(sqlite3_column_int(stmt, 5)),
                              insertMs: Int(sqlite3_column_int(stmt, 6)), totalMs: Int(sqlite3_column_int(stmt, 7)),
                              confidence: sqlite3_column_double(stmt, 8), audioFile: str(9), error: str(10),
                              routeMs: Int(sqlite3_column_int(stmt, 11)), intent: str(12), reply: str(13)))
        }
        return rows
    }

    /// "Forget X" (M2): deletes every logged event whose transcript or reply contains one of `phrases` (case-insensitive,
    /// 3+ characters) and returns the names of their archived audio files, so the caller can delete the audio too.
    func purge(containing phrases: [String]) -> [String] {
        let terms = phrases.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count >= 3 }
        guard !terms.isEmpty else { return [] }
        let clause = terms.map { _ in "(instr(lower(transcript), ?) > 0 OR instr(lower(coalesce(reply,'')), ?) > 0)" }
            .joined(separator: " OR ")
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        func run(_ sql: String, _ row: ((OpaquePointer?) -> Void)? = nil) {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            for (i, t) in terms.enumerated() {
                sqlite3_bind_text(stmt, Int32(2 * i + 1), t, -1, transient)
                sqlite3_bind_text(stmt, Int32(2 * i + 2), t, -1, transient)
            }
            while sqlite3_step(stmt) == SQLITE_ROW { row?(stmt) }
        }
        var files: [String] = []
        run("SELECT audio_file FROM events WHERE audio_file IS NOT NULL AND (\(clause))") { stmt in
            if let f = sqlite3_column_text(stmt, 0) { files.append(String(cString: f)) }
        }
        run("DELETE FROM events WHERE \(clause)")
        return files
    }

    enum LogError: Error { case open, schema, prepare, write }
}
