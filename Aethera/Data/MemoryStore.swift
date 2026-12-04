import Foundation
import SQLite3

/// Long-term memory, v1 (M1 of the plan in HQ research/aethera-mac/jarvis-repos-tahlil.html §14):
/// - `memories`: things the owner asked Aethera to remember, verbatim, with the date;
/// - `rounds`: every finished exchange (user words + Aethera's reply), searchable — the audit's main finding was that
///   searching raw conversation beats extracted facts (LoCoMo: raw RAG 63.6 vs Mem0 36.5).
/// Both are FTS5 with the trigram tokenizer, so Russian word endings and partial words match ("маме" ~ "мама").
/// Nothing that looks like a password, code or card number is ever written.
actor MemoryStore {
    struct Memory: Sendable, Equatable {
        let id: Int64
        let text: String
        let created: Date
        /// "explicit" (he said "remember"), "research", or "learned.about|prefers|ongoing" (auto memory).
        var kind: String = "explicit"

        var isLearned: Bool { kind.hasPrefix("learned.") || kind == "extracted" }
    }

    struct Round: Sendable {
        let id: Int64
        let date: Date
        let user: String
        let reply: String
    }

    enum Failure: Error { case open, schema, write }

    private var db: OpaquePointer?

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK else { throw Failure.open }
        db = handle
        let schema = """
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS memories(id INTEGER PRIMARY KEY, kind TEXT NOT NULL, text TEXT NOT NULL,
          source TEXT, created_at REAL NOT NULL);
        CREATE VIRTUAL TABLE IF NOT EXISTS memories_fts USING fts5(text, content='memories', content_rowid='id',
          tokenize='trigram');
        CREATE TRIGGER IF NOT EXISTS memories_ai AFTER INSERT ON memories BEGIN
          INSERT INTO memories_fts(rowid, text) VALUES (new.id, new.text); END;
        CREATE TRIGGER IF NOT EXISTS memories_ad AFTER DELETE ON memories BEGIN
          INSERT INTO memories_fts(memories_fts, rowid, text) VALUES ('delete', old.id, old.text); END;
        CREATE TABLE IF NOT EXISTS rounds(id INTEGER PRIMARY KEY, ts REAL NOT NULL, user TEXT NOT NULL,
          reply TEXT NOT NULL);
        CREATE VIRTUAL TABLE IF NOT EXISTS rounds_fts USING fts5(user, reply, content='rounds', content_rowid='id',
          tokenize='trigram');
        CREATE TRIGGER IF NOT EXISTS rounds_ai AFTER INSERT ON rounds BEGIN
          INSERT INTO rounds_fts(rowid, user, reply) VALUES (new.id, new.user, new.reply); END;
        CREATE TRIGGER IF NOT EXISTS rounds_ad AFTER DELETE ON rounds BEGIN
          INSERT INTO rounds_fts(rounds_fts, rowid, user, reply) VALUES ('delete', old.id, old.user, old.reply); END;
        CREATE TABLE IF NOT EXISTS summaries(id INTEGER PRIMARY KEY, kind TEXT NOT NULL, period TEXT NOT NULL,
          text TEXT NOT NULL, created_at REAL NOT NULL, UNIQUE(kind, period));
        """
        guard sqlite3_exec(handle, schema, nil, nil, nil) == SQLITE_OK else { throw Failure.schema }
        // M3: a fact replaced by a newer one stays (history, "forget") but is no longer recalled. Fails harmlessly
        // when the column exists.
        sqlite3_exec(handle, "ALTER TABLE memories ADD COLUMN superseded_by INTEGER", nil, nil, nil)
        // M3: meaning vectors for facts ("memory") and exchanges ("round"), filled in the background.
        sqlite3_exec(handle, "CREATE TABLE IF NOT EXISTS vectors(kind TEXT NOT NULL, ref INTEGER NOT NULL, v BLOB NOT NULL, PRIMARY KEY(kind, ref))",
                     nil, nil, nil)
    }

    // MARK: - M3 vectors

    /// Cosine cut-off, measured (--selftest-recall, 2026-11-13): weakest right answer 0.41, strongest match for a
    /// question with no answer in memory 0.39 — narrow, so meaning adds at most two items per answer.
    static let meaningMinimum: Float = 0.40

    func setVector(_ v: [Float], kind: String, ref: Int64) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO vectors(kind,ref,v) VALUES(?,?,?)", -1, &stmt, nil) == SQLITE_OK
        else { return }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, 1, kind)
        sqlite3_bind_int64(stmt, 2, ref)
        _ = v.withUnsafeBytes { sqlite3_bind_blob(stmt, 3, $0.baseAddress, Int32($0.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        sqlite3_step(stmt)
    }

    /// Facts and exchanges without a vector yet (current facts only), oldest first.
    func unvectored(limit: Int = 64) -> [(kind: String, ref: Int64, text: String)] {
        let sql = """
            SELECT 'memory', id, text FROM memories WHERE superseded_by IS NULL
              AND id NOT IN (SELECT ref FROM vectors WHERE kind = 'memory')
            UNION ALL
            SELECT 'round', id, user || ' — ' || reply FROM rounds WHERE id NOT IN (SELECT ref FROM vectors WHERE kind = 'round')
            LIMIT \(limit)
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [(String, Int64, String)] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append((column(stmt, 0), sqlite3_column_int64(stmt, 1), column(stmt, 2))) }
        return out
    }

    /// The `limit` current facts and exchanges closest in meaning to `query` (cosine ≥ `minimum`).
    func nearest(_ query: [Float], kind: String, limit: Int = 3, minimum: Float = MemoryStore.meaningMinimum) -> [(ref: Int64, score: Float)] {
        let join = kind == "memory" ? " JOIN memories m ON m.id = v.ref AND m.superseded_by IS NULL" : " JOIN rounds r ON r.id = v.ref"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT v.ref, v.v FROM vectors v\(join) WHERE v.kind = ?", -1, &stmt, nil) == SQLITE_OK
        else { return [] }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, 1, kind)
        var scored: [(Int64, Float)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let blob = sqlite3_column_blob(stmt, 1) else { continue }
            let count = Int(sqlite3_column_bytes(stmt, 1)) / MemoryLayout<Float>.size
            let v = Array(UnsafeBufferPointer(start: blob.assumingMemoryBound(to: Float.self), count: count))
            let s = Embedder.cosine(query, v)
            if s >= minimum { scored.append((sqlite3_column_int64(stmt, 0), s)) }
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map { ($0.0, $0.1) }
    }

    func memories(ids: [Int64]) -> [Memory] {
        guard !ids.isEmpty else { return [] }
        let found = memories("SELECT id,text,created_at,kind FROM memories WHERE id IN (\(ids.map(String.init).joined(separator: ",")))")
        return ids.compactMap { id in found.first { $0.id == id } }
    }

    func rounds(ids: [Int64]) -> [Round] {
        guard !ids.isEmpty else { return [] }
        var stmt: OpaquePointer?
        let sql = "SELECT id, ts, user, reply FROM rounds WHERE id IN (\(ids.map(String.init).joined(separator: ",")))"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var found: [Round] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            found.append(Round(id: sqlite3_column_int64(stmt, 0), date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                               user: column(stmt, 2), reply: column(stmt, 3)))
        }
        return ids.compactMap { id in found.first { $0.id == id } }
    }

    static func defaultURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/memory.sqlite")
    }

    /// Passwords, PINs, codes, card/account numbers: refused before anything is written.
    nonisolated static func looksSecret(_ text: String) -> Bool {
        let t = text.lowercased()
        if t.range(of: #"(password|passcode|pin\b|cvv|otp|verification code|пароль|пин-?код|код из смс|код подтверждения)"#,
                   options: .regularExpression) != nil { return true }
        // 6+ digits in a row (cards, codes, account numbers), spaces and dashes allowed in between.
        return t.range(of: #"\d([ -]?\d){5,}"#, options: .regularExpression) != nil
    }

    /// FTS5 trigram query: every word of 3+ characters, OR-ed and quoted (so punctuation can't break the syntax).
    nonisolated static func ftsQuery(_ text: String) -> String? {
        let words = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 }
            .filter { !["the", "and", "you", "what", "about", "that", "this", "user", "что", "это", "про", "как", "мне"].contains($0) }
        guard !words.isEmpty else { return nil }
        return words.prefix(8).map { "\"\($0)\"" }.joined(separator: " OR ")
    }

    @discardableResult
    func save(_ text: String, kind: String = "explicit", source: String = "") throws -> Int64 {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO memories(kind,text,source,created_at) VALUES(?,?,?,?)", -1, &stmt,
                                 nil) == SQLITE_OK else { throw Failure.write }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, 1, kind); bind(stmt, 2, text); bind(stmt, 3, source)
        sqlite3_bind_double(stmt, 4, Date.now.timeIntervalSince1970)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw Failure.write }
        return sqlite3_last_insert_rowid(db)
    }

    func recent(limit: Int = 8) -> [Memory] {
        memories("SELECT id,text,created_at,kind FROM memories WHERE superseded_by IS NULL ORDER BY created_at DESC LIMIT \(limit)")
    }

    /// Best matches for `query` (bm25), newest first among equals.
    func search(_ query: String, limit: Int = 3) -> [Memory] {
        guard let q = Self.ftsQuery(query) else { return [] }
        return memories("""
            SELECT m.id, m.text, m.created_at, m.kind FROM memories_fts f JOIN memories m ON m.id = f.rowid
            WHERE memories_fts MATCH ? AND m.superseded_by IS NULL
            ORDER BY bm25(memories_fts), m.created_at DESC LIMIT \(limit)
            """, q)
    }

    /// `old` facts are replaced by `new` (same subject, newer value): kept, but no longer recalled.
    func supersede(_ old: [Int64], by new: Int64) {
        guard !old.isEmpty else { return }
        sqlite3_exec(db, "UPDATE memories SET superseded_by = \(new) WHERE id IN (\(old.map(String.init).joined(separator: ",")))",
                     nil, nil, nil)
    }

    func delete(ids: [Int64]) -> Int {
        guard !ids.isEmpty else { return 0 }
        let list = ids.map(String.init).joined(separator: ",")
        sqlite3_exec(db, "DELETE FROM memories WHERE id IN (\(list))", nil, nil, nil)
        return Int(sqlite3_changes(db))
    }

    func addRound(user: String, reply: String, at date: Date = .now) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT INTO rounds(ts,user,reply) VALUES(?,?,?)", -1, &stmt, nil) == SQLITE_OK
        else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, date.timeIntervalSince1970)
        bind(stmt, 2, user); bind(stmt, 3, reply)
        sqlite3_step(stmt)
    }

    func searchRounds(_ query: String, limit: Int = 3) -> [Round] {
        guard let q = Self.ftsQuery(query) else { return [] }
        var stmt: OpaquePointer?
        let sql = """
            SELECT r.id, r.ts, r.user, r.reply FROM rounds_fts f JOIN rounds r ON r.id = f.rowid
            WHERE rounds_fts MATCH ? ORDER BY bm25(rounds_fts), r.ts DESC LIMIT \(limit)
            """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, 1, q)
        var out: [Round] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(Round(id: sqlite3_column_int64(stmt, 0), date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                             user: column(stmt, 2), reply: column(stmt, 3)))
        }
        return out
    }

    func deleteRounds(ids: [Int64]) -> Int {
        guard !ids.isEmpty else { return 0 }
        sqlite3_exec(db, "DELETE FROM rounds WHERE id IN (\(ids.map(String.init).joined(separator: ",")))", nil, nil, nil)
        return Int(sqlite3_changes(db))
    }

    // MARK: - M2: consolidation (day/week summaries, extracted facts)

    struct Summary: Sendable, Equatable {
        let kind: String  // "day" | "week" | "rolling" (period = id of the last round it covers)
        let period: String  // "2026-11-12" (the day, or the Monday of the week)
        let text: String
    }

    /// Every round in [from, to), oldest first.
    func rounds(from: Date, to: Date) -> [Round] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, ts, user, reply FROM rounds WHERE ts >= ? AND ts < ? ORDER BY ts",
                                 -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, from.timeIntervalSince1970)
        sqlite3_bind_double(stmt, 2, to.timeIntervalSince1970)
        var out: [Round] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(Round(id: sqlite3_column_int64(stmt, 0), date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                             user: column(stmt, 2), reply: column(stmt, 3)))
        }
        return out
    }

    func summary(kind: String, period: String) -> Summary? {
        summaries("SELECT kind, period, text FROM summaries WHERE kind = ? AND period = ?", [kind, period]).first
    }

    /// The newest summary of a kind — the rolling "earlier in our conversations" summary.
    func latestSummary(kind: String) -> Summary? {
        summaries("SELECT kind, period, text FROM summaries WHERE kind = ? ORDER BY created_at DESC, id DESC LIMIT 1",
                  [kind]).first
    }

    /// Keeps exactly one summary of this kind (the rolling summary is rewritten, never piled up).
    func replaceSummary(_ s: Summary) {
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM summaries WHERE kind = ?", -1, &stmt, nil) == SQLITE_OK {
            bind(stmt, 1, s.kind)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
        saveSummary(s)
    }

    /// Replaces any earlier summary of the same period.
    func saveSummary(_ s: Summary) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO summaries(kind,period,text,created_at) VALUES(?,?,?,?)",
                                 -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, 1, s.kind); bind(stmt, 2, s.period); bind(stmt, 3, s.text)
        sqlite3_bind_double(stmt, 4, Date.now.timeIntervalSince1970)
        sqlite3_step(stmt)
    }

    /// Summaries whose text mentions any of `words` (3+ letters), newest first — few rows, so LIKE is enough.
    func searchSummaries(_ query: String, limit: Int = 2) -> [Summary] {
        let words = Self.searchWords(query)
        guard !words.isEmpty else { return [] }
        let clause = words.map { _ in "lower(text) LIKE ?" }.joined(separator: " OR ")
        return summaries("SELECT kind, period, text FROM summaries WHERE \(clause) ORDER BY period DESC LIMIT \(limit)",
                         words.map { "%\($0)%" })
    }

    /// "Forget X": summaries that mention X go too (they are rebuilt from what is left on the next consolidation).
    func deleteSummaries(mentioning phrase: String) -> Int {
        let p = phrase.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.count >= 3 else { return 0 }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM summaries WHERE lower(text) LIKE ?", -1, &stmt, nil) == SQLITE_OK
        else { return 0 }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, 1, "%\(p)%")
        sqlite3_step(stmt)
        return Int(sqlite3_changes(db))
    }

    /// Facts already extracted from a round are not extracted again.
    func hasMemory(source: String) -> Bool {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT 1 FROM memories WHERE source = ? LIMIT 1", -1, &stmt, nil) == SQLITE_OK
        else { return false }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, 1, source)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    nonisolated static func searchWords(_ text: String) -> [String] {
        Array(text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 }.prefix(6))
    }

    private func summaries(_ sql: String, _ args: [String]) -> [Summary] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        for (i, a) in args.enumerated() { bind(stmt, Int32(i + 1), a) }
        var out: [Summary] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(Summary(kind: column(stmt, 0), period: column(stmt, 1), text: column(stmt, 2)))
        }
        return out
    }

    // MARK: - SQLite helpers

    private func memories(_ sql: String, _ arg: String? = nil) -> [Memory] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        if let arg { bind(stmt, 1, arg) }
        var out: [Memory] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(Memory(id: sqlite3_column_int64(stmt, 0), text: column(stmt, 1),
                              created: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2)), kind: column(stmt, 3)))
        }
        return out
    }

    private func bind(_ stmt: OpaquePointer?, _ i: Int32, _ s: String) {
        sqlite3_bind_text(stmt, i, s, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
    }

    private func column(_ stmt: OpaquePointer?, _ i: Int32) -> String {
        sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? ""
    }
}
