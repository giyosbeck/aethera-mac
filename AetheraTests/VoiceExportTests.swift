import Foundation
import Testing
@preconcurrency import TDLibKit
@testable import Aethera

/// The owner transcribes the exported hours with stronger models and sends timestamped text back; Kotib is trained on
/// the pairs. That only works if every clip's place in its part is exact and the parts stay one hour long.
@Suite("Voice export for Uzbek model training")
struct VoiceExportTests {
    @Test("Clips fill a part with a gap between them, then move to the next part")
    func placement() {
        #expect(VoiceExport.place(duration: 30, part: 1, filled: 0) == (1, 0))  // first clip: no leading gap
        #expect(VoiceExport.place(duration: 30, part: 1, filled: 100) == (1, 101.5))
        // Would end past one hour: next part, from zero.
        #expect(VoiceExport.place(duration: 60, part: 3, filled: 3550) == (4, 0))
        // A clip longer than a part still gets placed (alone in a new part) instead of being lost.
        #expect(VoiceExport.place(duration: 5000, part: 1, filled: 10) == (2, 0))
    }

    @Test("The AETHERA group first, then private chats, then groups; channels never (owner: not needed)")
    func ranking() {
        let priv = ChatType.chatTypePrivate(.init(userId: 1))
        #expect(VoiceExport.rank(priv, isGroup: true) == 0)
        #expect(VoiceExport.rank(priv, isGroup: false) == 1)
        #expect(VoiceExport.rank(.chatTypeBasicGroup(.init(basicGroupId: 2)), isGroup: false) == 2)
        #expect(VoiceExport.rank(.chatTypeSupergroup(.init(isChannel: true, supergroupId: 3)), isGroup: false) == nil)
    }

    @Test("A new round skips every voice an earlier round's manifest already holds")
    func usedVoices() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rounds-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("1-tur")
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        let clip = VoiceExport.Clip(part: 1, index: 1, start: 0, end: 5, chat: "AETHERA", chatId: -100, messageId: 42,
                                    sender: "Giyos", date: "2026-11-20T10:00:00Z")
        try VoiceExport.writeManifest([clip], to: first)
        #expect(VoiceExport.used(in: root) == [VoiceExport.key(chat: -100, message: 42)])
        #expect(VoiceExport.used(in: root.appendingPathComponent("nothing-here")).isEmpty)
    }

    @Test("Manifest times read like a transcript's timestamps, and names with commas or quotes stay one cell")
    func manifest() {
        #expect(VoiceExport.clock(3661.25) == "1:01:01.3")
        let clip = VoiceExport.Clip(part: 2, index: 7, start: 12.0, end: 20.5, chat: "AETHERA, \"team\"", chatId: -100,
                                    messageId: 5, sender: "Giyos", date: "2026-11-20T10:00:00Z")
        let lines = VoiceExport.csv([clip]).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[1] == #"part-02.m4a,7,0:00:12.0,0:00:20.5,"AETHERA, ""team""","Giyos",2026-11-20T10:00:00Z,-100,5"#)
    }
}
