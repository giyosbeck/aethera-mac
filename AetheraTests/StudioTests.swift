import Foundation
import Testing
@testable import Aethera

/// Aethera Studio (owner 2026-12-27): what is made from files, where it is kept, and which page shows it.
struct StudioWorkTests {
    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-studio-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("The works list remembers paths only, newest first, each once, and never grows past its limit")
    func log() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("deep/works.json")
        #expect(WorksLog.load(from: file).isEmpty)
        for name in ["a.srt", "b.txt", "a.srt"] { WorksLog.add(dir.appendingPathComponent(name), to: file) }
        #expect(WorksLog.load(from: file).map(\.lastPathComponent) == ["a.srt", "b.txt"])
        for n in 0..<(WorksLog.limit + 5) { WorksLog.add(dir.appendingPathComponent("\(n).srt"), to: file) }
        let paths = WorksLog.load(from: file)
        #expect(paths.count == WorksLog.limit && paths.first?.lastPathComponent == "\(WorksLog.limit + 4).srt")
    }

    @Test("A damaged works list is an empty one, not a crash")
    func damaged() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("works.json")
        try Data("{oops".utf8).write(to: file)
        #expect(WorksLog.load(from: file).isEmpty)
    }

    @Test("Works that were moved or deleted disappear from the Studio; the rest are newest first and never twice")
    func collect() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let old = dir.appendingPathComponent("old.srt"), new = dir.appendingPathComponent("new.html")
        for url in [old, new] { try Data("x".utf8).write(to: url) }
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-3600)], ofItemAtPath: old.path)
        let works = StudioWork.collect([old, dir.appendingPathComponent("gone.srt"), new, old])
        #expect(works.map(\.name) == ["new", "old"])
        #expect(works.map(\.kind) == [.dashboard, .subtitles])
    }

    @Test("A file that the Studio doesn't make is not a work", arguments: ["pdf", "png", ""])
    func notAWork(_ ext: String) {
        #expect(StudioWork.Kind(URL(fileURLWithPath: "/tmp/x").appendingPathExtension(ext)) == nil)
    }
}

@MainActor
struct StudioPagesTests {
    @Test("Every page is in the sidebar exactly once, so none is out of reach")
    func groups() {
        let listed = AppSection.Group.allCases.flatMap(\.sections)
        #expect(listed.count == AppSection.allCases.count && Set(listed) == Set(AppSection.allCases))
        #expect(AppSection.allCases.allSatisfy { !$0.title.isEmpty && !$0.symbol.isEmpty })
    }

    @Test("A dropped file opens the page that works on it", arguments: [
        ("talk.mp4", AppSection.subtitles), ("voice.ogg", .subtitles), ("sales.xlsx", .dashboards), ("sales.csv", .dashboards),
    ])
    func drop(_ name: String, _ page: AppSection) {
        let state = window(StudioMaker { _ in nil })
        state.make(from: [URL(fileURLWithPath: "/nowhere/\(name)")])
        #expect(state.section == page)
    }

    @Test("A file the Studio can't use says so and the page stays")
    func unusable() {
        let maker = StudioMaker { _ in nil }
        let state = window(maker)
        state.make(from: [URL(fileURLWithPath: "/nowhere/photo.png")])
        #expect(state.section == .home && maker.problem?.isEmpty == false && maker.media == nil)
    }

    @Test("While a dashboard is being made a second file waits its turn: the first is never dropped")
    func oneAtATime() {
        let maker = StudioMaker { _ in
            try? await Task.sleep(for: .seconds(30))
            return nil
        }
        #expect(maker.take(URL(fileURLWithPath: "/nowhere/a.xlsx")) == .dashboards)
        #expect(maker.busy)
        #expect(maker.take(URL(fileURLWithPath: "/nowhere/b.mp4")) == .subtitles && maker.media == nil)
        #expect(maker.waiting.count == 1 && maker.unfinished)
    }

    @Test("Files dropped together all get made, one after another: none is lost without a word")
    func inLine() async throws {
        let maker = StudioMaker { url in url.deletingPathExtension().appendingPathExtension("html") }
        var made: [String] = []
        maker.onMade = { made.append($0.lastPathComponent) }
        for name in ["a.csv", "b.xlsx", "c.csv"] { _ = maker.take(URL(fileURLWithPath: "/nowhere/\(name)")) }
        for _ in 0..<300 where maker.unfinished { try await Task.sleep(for: .milliseconds(10)) }
        #expect(made == ["a.html", "b.html", "c.html"] && !maker.unfinished)
    }

    @Test("A video being asked about isn't replaced by the next one; Cancel moves on to it")
    func askedFirst() {
        let maker = StudioMaker { _ in nil }
        _ = maker.take(URL(fileURLWithPath: "/nowhere/a.mp4"))
        _ = maker.take(URL(fileURLWithPath: "/nowhere/b.mp4"))
        #expect(maker.media?.url.lastPathComponent == "a.mp4")
        maker.cancelMedia()
        #expect(maker.media?.url.lastPathComponent == "b.mp4" && maker.waiting.isEmpty)
    }

    @Test("A table without anything to chart ends in a reason, a good one in the file")
    func chart() async throws {
        let file = URL(fileURLWithPath: "/nowhere/made.html")
        for result in [nil, file] as [URL?] {
            let maker = StudioMaker { _ in result }
            _ = maker.take(URL(fileURLWithPath: "/nowhere/a.csv"))
            for _ in 0..<200 where maker.busy { try await Task.sleep(for: .milliseconds(10)) }
            #expect(!maker.busy && maker.made == result && (maker.problem == nil) == (result != nil))
        }
    }

    @Test("Works are found by kind and by any part of the name, whatever the case")
    func search() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-search-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = ["Savdo.html", "Suhbat.srt", "Suhbat.txt"].map(dir.appendingPathComponent)
        for url in files { try Data("x".utf8).write(to: url) }
        let state = window(StudioMaker { _ in nil }, works: files)
        await state.refresh()
        #expect(state.works(nil).count == 3)
        #expect(state.works(.subtitles, matching: " SUHB ").map(\.name) == ["Suhbat"])
        #expect(state.works(.dashboard, matching: "suhbat").isEmpty)
    }

    private func window(_ maker: StudioMaker, works: [URL] = []) -> AppWindowState {
        let defaults = UserDefaults(suiteName: "aethera-studio-\(UUID().uuidString)")!
        return AppWindowState(log: nil, memory: nil, settings: AppSettings(defaults: defaults),
                              placement: PlacementStore(defaults: defaults), maker: maker, workFiles: { works }, send: nil)
    }
}
