import Foundation

/// The owner's voice-lesson takes, kept on this Mac so Aethera can recognise how HE says its name (NameMatcher).
/// Raw 16 kHz Float32 files plus an index; the two newest lessons are kept; "Forget my voice" deletes them all.
enum WakeSamples {
    struct Entry: Codable, Equatable {
        let file: String
        let phrase: String
        let language: String
    }

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aethera/wake-samples", isDirectory: true)
    }

    /// Saves one lesson in its own folder and keeps only the two newest lessons.
    static func save(_ takes: [(take: WakeCalibrationScript.Take, samples: [Float])], at date: Date = .now,
                     in root: URL = folder) throws {
        let lesson = root.appendingPathComponent("lesson-\(Int(date.timeIntervalSince1970))", isDirectory: true)
        try FileManager.default.createDirectory(at: lesson, withIntermediateDirectories: true)
        var index: [Entry] = []
        for (i, t) in takes.enumerated() {
            let name = String(format: "take-%02d.f32", i)
            let data = t.samples.withUnsafeBufferPointer { Data(buffer: $0) }
            try data.write(to: lesson.appendingPathComponent(name))
            index.append(Entry(file: name, phrase: t.take.phrase, language: t.take.language))
        }
        try JSONEncoder().encode(index).write(to: lesson.appendingPathComponent("index.json"))
        for old in lessons(in: root).dropFirst(2) { try? FileManager.default.removeItem(at: old) }
    }

    /// Newest first.
    static func lessons(in root: URL = folder) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("lesson-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Every kept take: (phrase, samples).
    static func load(from root: URL = folder) -> [(phrase: String, samples: [Float])] {
        lessons(in: root).flatMap { lesson -> [(phrase: String, samples: [Float])] in
            guard let data = try? Data(contentsOf: lesson.appendingPathComponent("index.json")),
                  let index = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
            return index.compactMap { e in
                guard let raw = try? Data(contentsOf: lesson.appendingPathComponent(e.file)) else { return nil }
                let samples = raw.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
                return (e.phrase, samples)
            }
        }
    }

    static func forget(in root: URL = folder) { try? FileManager.default.removeItem(at: root) }

    static var count: Int { load().count }

    /// The matcher for the saved takes at a threshold the lesson chose; nil without takes or threshold.
    static func matcher(threshold: Double) -> NameMatcher? {
        guard threshold > 0 else { return nil }
        let takes = load()
        let seconds = nameSeconds(takes)
        let templates = takes.compactMap { nameAudio($0, nameSeconds: seconds) }.map(MFCC.frames).filter { !$0.isEmpty }
        return templates.isEmpty ? nil : NameMatcher(templates: templates, threshold: Float(threshold))
    }

    /// The owner's own recent speech that wasn't the name — saved turn and dictation audio on this Mac — for the
    /// lesson to set a threshold that doesn't wake on him talking normally. Stays local; only scores are kept.
    static func ownSpeech(limit: Int = 80) async -> [[Float]] {
        guard let log = try? EventLog(url: EventLog.defaultURL()) else { return [] }
        let entries = (try? await log.recent(limit: 600)) ?? []
        let files = entries.filter { !WakePhrase.startsWithWake($0.transcript) }.compactMap(\.audioFile).prefix(limit)
        return files.compactMap { AudioSelfTest.load(AudioArchive.directory().appendingPathComponent($0)) }
    }

    // MARK: - Templates and the threshold (pure, tested)

    enum Kind { case bare, nameFirst, greeting, none }

    nonisolated static func kind(of phrase: String) -> Kind {
        if phrase == "Aethera" { return .bare }
        if phrase.hasPrefix("Aethera") { return .nameFirst }
        if phrase.hasSuffix("Aethera") { return .greeting }
        return .none
    }

    /// Name length from the bare takes (median, +10%), for cutting "Aethera, open Safari" down to the name.
    nonisolated static func nameSeconds(_ takes: [(phrase: String, samples: [Float])]) -> Double {
        let lengths = takes.filter { kind(of: $0.phrase) == .bare }
            .compactMap { NameMatcher.nameAudio($0.samples, nameSeconds: nil) }
            .map { Double($0.count) / Double(NameMatcher.sampleRate) }.sorted()
        guard !lengths.isEmpty else { return 0.9 }
        return min(1.4, lengths[lengths.count / 2] * 1.1)
    }

    /// The name audio of a take, by its phrase; nil for takes that don't hold the name in a known place.
    nonisolated static func nameAudio(_ t: (phrase: String, samples: [Float]), nameSeconds: Double) -> [Float]? {
        switch kind(of: t.phrase) {
        case .bare: NameMatcher.nameAudio(t.samples, nameSeconds: nil)
        case .nameFirst: NameMatcher.nameAudio(t.samples, nameSeconds: nameSeconds)
        case .greeting:  // "Hey/Привет/Salom, Aethera": the name is the last part — greetings differ, the name doesn't
            NameMatcher.nameAudio(t.samples, nameSeconds: nil).map { Array($0.suffix(Int(nameSeconds * Double(NameMatcher.sampleRate)))) }
        case .none: nil
        }
    }

    /// What the owner said after the name ("…, open Safari") — his own voice that must NOT wake it.
    nonisolated static func afterName(_ t: (phrase: String, samples: [Float]), nameSeconds: Double) -> [Float]? {
        guard kind(of: t.phrase) == .nameFirst, let v = NameMatcher.voiced(t.samples) else { return nil }
        let start = v.lowerBound * (NameMatcher.sampleRate / 100) + Int((nameSeconds + 0.25) * Double(NameMatcher.sampleRate))
        guard start < t.samples.count - NameMatcher.sampleRate / 2 else { return nil }
        return Array(t.samples[start...])
    }

    struct Fit: Equatable {
        let threshold: Float?
        let caught: Int
        let takes: Int
        let falseMatches: Int
        let others: Int
    }

    /// Builds templates from `takes`, scores every take against the others (leave-one-out) and every negative,
    /// and picks the threshold between them. Returns the matcher (nil if it can't separate) and the fit numbers.
    nonisolated static func fit(_ takes: [(phrase: String, samples: [Float])], negatives: [[Float]]) -> (NameMatcher?, Fit) {
        fitWithScores(takes, negatives: negatives).0
    }

    /// `fit` plus the raw scores (self-test diagnostics).
    nonisolated static func fitWithScores(_ takes: [(phrase: String, samples: [Float])], negatives: [[Float]])
        -> ((NameMatcher?, Fit), positives: [Float], negatives: [Float]) {
        let seconds = nameSeconds(takes)
        let named = takes.compactMap { t -> (full: [Float], frames: [[Float]])? in
            guard let a = nameAudio(t, nameSeconds: seconds) else { return nil }
            let f = MFCC.frames(a)
            return f.isEmpty ? nil : (t.samples, f)
        }
        let others = negatives + takes.compactMap { afterName($0, nameSeconds: seconds) }
        let positives = named.indices.map { i -> Float in
            let rest = named.indices.filter { $0 != i }.map { named[$0].frames }
            return NameMatcher(templates: rest, threshold: 0).distance(named[i].full)
        }
        let all = NameMatcher(templates: named.map(\.frames), threshold: 0)
        let negativeScores = others.map(all.distance)
        let threshold = NameMatcher.threshold(positives: positives, negatives: negativeScores)
        let fit = Fit(threshold: threshold, caught: threshold.map { t in positives.filter { $0 < t }.count } ?? 0,
                      takes: positives.count, falseMatches: threshold.map { t in negativeScores.filter { $0 < t }.count } ?? 0,
                      others: negativeScores.count)
        return ((threshold.map { NameMatcher(templates: named.map(\.frames), threshold: $0) }, fit), positives, negativeScores)
    }
}
