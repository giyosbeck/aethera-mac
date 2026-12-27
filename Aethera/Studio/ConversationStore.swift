import Foundation
import SwiftUI

/// Past talks with Aethera as text, grouped into sessions (owner 2026-11-13: "the app needs a UI — the sessions as
/// text"). Source: the conversation memory (memory.sqlite rounds) — the event log is for diagnostics only.
@Observable
@MainActor
final class ConversationStore {
    struct Message: Identifiable, Equatable, Sendable {
        let id: Int64
        let date: Date
        let user: String
        let reply: String
    }

    struct Session: Identifiable, Equatable, Sendable {
        let messages: [Message]
        let start: Date
        let end: Date
        var id: Int64 { messages.first?.id ?? 0 }
        /// The first thing the owner said, shortened — what the session was about.
        var title: String {
            let first = messages.first(where: { !$0.user.isEmpty })?.user ?? String(localized: "Conversation")
            return first.count > 60 ? String(first.prefix(57)) + "…" : first
        }
    }

    /// A pause longer than this starts a new session (Aethera's own session ends after a short silence, but one topic
    /// often spans a few of them).
    nonisolated static let gap: TimeInterval = 10 * 60
    nonisolated static let window: TimeInterval = 60 * 24 * 3600

    private(set) var sessions: [Session] = []
    var selection: Session.ID?
    var query = ""
    /// A typed message waiting for its reply (shown at the end of the open session).
    private(set) var pending: String?
    private(set) var failed = false
    /// Typed exchanges Aethera doesn't store (screen reads — screen text is never kept): shown until the window closes.
    private var unsaved: [Message] = []

    private let memory: MemoryStore?
    private let send: ((String) async -> String?)?

    init(memory: MemoryStore?, send: ((String) async -> String?)?) {
        self.memory = memory
        self.send = send
    }

    var canType: Bool { send != nil }

    /// Newest session first; the search looks in both sides of the talk.
    /// The arrow keys in the list.
    func move(_ direction: MoveCommandDirection) {
        let list = visible
        guard direction == .up || direction == .down, !list.isEmpty else { return }
        let now = list.firstIndex { $0.id == selection } ?? (direction == .down ? -1 : list.count)
        selection = list[min(max(now + (direction == .down ? 1 : -1), 0), list.count - 1)].id
    }

    var visible: [Session] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return sessions }
        return sessions.filter { s in
            s.messages.contains { $0.user.localizedCaseInsensitiveContains(q) || $0.reply.localizedCaseInsensitiveContains(q) }
        }
    }

    var selected: Session? { sessions.first { $0.id == selection } }

    func load() async {
        let rounds = await memory?.rounds(from: .now.addingTimeInterval(-Self.window), to: .distantFuture) ?? []
        let saved = rounds.map { Message(id: $0.id, date: $0.date, user: $0.user, reply: $0.reply) }
        let extra = unsaved.filter { u in !saved.contains { $0.user == u.user && abs($0.date.timeIntervalSince(u.date)) < 120 } }
        sessions = Self.group(saved + extra)
        if selection == nil || selected == nil { selection = sessions.first?.id }
    }

    /// Oldest-first rounds → sessions, newest session first.
    nonisolated static func group(_ messages: [Message], gap: TimeInterval = gap) -> [Session] {
        var out: [[Message]] = []
        for m in messages.sorted(by: { $0.date < $1.date }) {
            if let last = out.last?.last, m.date.timeIntervalSince(last.date) <= gap {
                out[out.count - 1].append(m)
            } else {
                out.append([m])
            }
        }
        return out.reversed().map { Session(messages: $0, start: $0.first?.date ?? .now, end: $0.last?.date ?? .now) }
    }

    /// Deletes the session's exchanges from Aethera's memory (asked first in the view). Summaries made earlier may
    /// still mention them — the view says so.
    func delete(_ session: Session) async {
        _ = await memory?.deleteRounds(ids: session.messages.map(\.id))
        if selection == session.id { selection = nil }
        await load()
    }

    /// Sends a typed message through Aethera; the reply is stored as a normal exchange, so a reload shows both.
    func type(_ text: String) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, pending == nil, let send else { return }
        pending = t
        failed = false
        let sentAt = Date.now
        let reply = await send(t)
        pending = nil
        failed = reply == nil
        if let reply { unsaved.append(Message(id: -Int64(unsaved.count + 1), date: sentAt, user: t, reply: reply)) }
        selection = nil
        await load()
    }
}
