import AVFoundation
import Foundation
import Testing
@testable import Aethera

// Owner 2026-12-20 (a video editor: Whisper's Uzbek is too poor for his subtitles): a video or audio file on
// the notch shelf — or Claude's `transcribe_media` — becomes .srt/.vtt/.txt from tinyasr's own word times. These pin the
// subtitle rules an editor relies on: two lines of ≤42 characters, ≤7 s, no overlaps, the right separators.
@Suite("Subtitles")
struct SubtitlesTests {
    private func word(_ text: String, _ start: Double, _ end: Double) -> TinyASR.WordTiming {
        .init(word: text, startTime: start, endTime: end)
    }

    /// Steady speech: `count` words of varied length, 0.35 s each with 0.05 s between, no punctuation.
    private func speech(_ count: Int, from start: Double = 0) -> [TinyASR.WordTiming] {
        let pool = ["bugun", "biz", "yangi", "loyihani", "muhokama", "qilamiz", "va", "natijalarni", "koʻrib", "chiqamiz"]
        return (0..<count).map { i in word(pool[i % pool.count], start + Double(i) * 0.4, start + Double(i) * 0.4 + 0.35) }
    }

    @Test("Every cue: at most two lines of ≤42 characters, ≤7 s of words, in order and never overlapping; no word lost")
    func cueLimits() {
        let words = speech(120)
        let cues = Subtitles.cues(words)
        #expect(cues.count > 5)
        for (i, cue) in cues.enumerated() {
            #expect(cue.lines.count <= Subtitles.maxLines)
            #expect(cue.lines.allSatisfy { $0.count <= Subtitles.maxLineChars })
            #expect(cue.end > cue.start)
            if i + 1 < cues.count { #expect(cue.end <= cues[i + 1].start) }
        }
        // ≤7 s from the first word's start to the last word's end, measured on the words of each cue.
        var at = 0
        for cue in cues {
            let n = cue.lines.joined(separator: " ").split(separator: " ").count
            let group = words[at..<(at + n)]
            #expect(group.last!.endTime - group.first!.startTime <= Subtitles.maxSeconds + 0.0001)
            at += n
        }
        #expect(at == words.count)
        #expect(cues.flatMap { $0.lines.joined(separator: " ").split(separator: " ").map(String.init) } == words.map(\.word))
    }

    @Test("A pause of 0.8 s or a sentence end starts a new cue, even when the words would still fit")
    func pausesAndSentences() {
        let paused = [word("Salom", 0, 0.4), word("doʻstlar", 0.45, 0.9), word("bugun", 1.8, 2.1), word("yakshanba", 2.15, 2.7)]
        #expect(Subtitles.cues(paused).map(\.lines) == [["Salom doʻstlar"], ["bugun yakshanba"]])
        let sentences = [word("Rahmat.", 0, 0.4), word("Keyingi", 0.45, 0.8), word("savol?", 0.85, 1.2), word("Ha", 1.25, 1.4)]
        #expect(Subtitles.cues(sentences).map(\.lines) == [["Rahmat."], ["Keyingi savol?"], ["Ha"]])
    }

    @Test("Two lines are split at the most even space; a word too long for a line stays whole on its own")
    func lineSplit() {
        let lines = Subtitles.lines("bugun biz yangi loyihani muhokama qilamiz va natijalarni".split(separator: " ").map(String.init))
        #expect(lines == ["bugun biz yangi loyihani", "muhokama qilamiz va natijalarni"])  // 24 + 30, not 33 + 21
        let long = String(repeating: "x", count: 50)
        let cues = Subtitles.cues([word("A", 0, 0.2), word(long, 0.25, 1.0), word("B", 1.05, 1.2)])
        #expect(cues.contains { $0.lines == [long] })
    }

    @Test("A short cue stays on screen 1 s, but never into the next one")
    func minimumTime() {
        let cues = Subtitles.cues([word("Ha.", 0, 0.2), word("Yoʻq.", 3, 3.2), word("Balki.", 3.5, 3.7)])
        #expect(cues[0].end == 1.0)
        #expect(cues[1].end == 3.5)
    }

    @Test("SRT: numbered, HH:MM:SS,mmm; VTT: WEBVTT header, HH:MM:SS.mmm — what editors import")
    func formats() {
        let cues = [Subtitles.Cue(start: 1, end: 2.5, lines: ["Salom dunyo."]),
                    Subtitles.Cue(start: 3661.2345, end: 3662, lines: ["Ikki", "qator"])]
        #expect(Subtitles.srt(cues) == "1\n00:00:01,000 --> 00:00:02,500\nSalom dunyo.\n\n2\n01:01:01,235 --> 01:01:02,000\nIkki\nqator\n")
        #expect(Subtitles.vtt(cues) == "WEBVTT\n\n00:00:01.000 --> 00:00:02.500\nSalom dunyo.\n\n01:01:01.235 --> 01:01:02.000\nIkki\nqator\n")
        #expect(Subtitles.render(.text, words: [], paragraphs: "Birinchi.\n\nIkkinchi.") == "Birinchi.\n\nIkkinchi.\n")
    }

    @Test("Uzbek subtitles take the real letters oʻ gʻ (U+02BB) and ʼ (U+02BC), from tinyasr's ö ğ ç ş or a plain apostrophe")
    func uzbekLetters() {
        #expect(Subtitles.uzbekLetters("Öz ğoyamni çiqardim, şu maʼlum") == "Oʻz gʻoyamni chiqardim, shu maʼlum")
        #expect(Subtitles.uzbekLetters("O'zbekiston g'alaba ma'no") == "Oʻzbekiston gʻalaba maʼno")
        #expect(!Subtitles.uzbekLetters("koʻp oʻgʻil").contains("'"))
    }
}

@Suite("Media files")
struct MediaFileTests {
    @Test("Video and audio files are asked about; other files are shelved as before")
    func mediaKinds() {
        for name in ["a.mp4", "a.MOV", "a.m4v", "a.mkv", "a.webm", "a.m4a", "a.mp3", "a.wav", "a.avi", "a.wmv", "a.flv",
                     "a.ogg", "a.oga", "a.opus", "a.flac", "a.amr", "a.wma", "a.3gp", "a.mts", "a.mpg", "a.ac3"] {
            #expect(MediaAudio.isMedia(URL(fileURLWithPath: "/tmp/\(name)")), "\(name)")
        }
        for name in ["a.txt", "a.pdf", "a.srt", "a.app", "a", "go.mod", "a.zip",
                     "a.m3u8", "a.m3u", "a.pls", "a.asx", "a.ram", "a.sdp", "a.mpd"] {  // playlists point elsewhere
            #expect(!MediaAudio.isMedia(URL(fileURLWithPath: "/tmp/\(name)")), "\(name)")
        }
    }

    @Test("Any rate and channels come out as 16 kHz mono, in memory (a 44.1 kHz stereo second → ~16 000 samples)")
    func decodesToSixteenKilohertzMono() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-media-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("tone.wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = 44_100
        for ch in 0..<2 {
            for i in 0..<44_100 { buffer.floatChannelData![ch][i] = 0.5 * sin(Float(i) * 2 * .pi * 440 / 44_100) }
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        let samples = try await MediaAudio.samples(url)
        #expect(abs(samples.count - 16_000) < 200)
        #expect((samples.map(abs).max() ?? 0) > 0.3)
    }

    @Test("A file claiming an absurd length can't crash the decoder: the room reserved stays under three hours")
    func reservationIsBounded() {
        #expect(MediaAudio.reservation(seconds: 10) == 10 * 16_000 + 16_000)
        #expect(MediaAudio.reservation(seconds: 1e30) == 3 * 3600 * 16_000 + 16_000)  // Int(1e30 * 16000) would trap
        #expect(MediaAudio.reservation(seconds: .infinity) == 0)
        #expect(MediaAudio.reservation(seconds: .nan) == 0)
        #expect(MediaAudio.reservation(seconds: -5) == 0)
    }

    @Test("A file that macOS can't open fails as unreadable, not with empty subtitles")
    func unreadable() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-\(UUID()).mkv")
        try Data("not a video".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        await #expect(throws: MediaAudio.Failure.unreadable) { try await MediaAudio.samples(url) }
    }

    @Test("The file goes beside the media and never replaces one already there (Talk.srt → Talk 2.srt)")
    func neverOverwrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aethera-save-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let media = dir.appendingPathComponent("Talk.mp4")
        try Data("mine".utf8).write(to: dir.appendingPathComponent("Talk.srt"))
        let saved = try MediaTranscriber.save("1\n00:00:00,000 --> 00:00:01,000\nHa\n", beside: media, format: .srt)
        #expect(saved.lastPathComponent == "Talk 2.srt")
        #expect(try String(contentsOf: dir.appendingPathComponent("Talk.srt"), encoding: .utf8) == "mine")
        #expect(try MediaTranscriber.save("x", beside: media, format: .text).lastPathComponent == "Talk.txt")
    }

    @Test("The file's language follows Settings → Language: Uzbek → uz model, Russian/English → en-ru, Mixed → tinylid")
    func languageFollowsSettings() throws {
        #expect(MediaTranscriber.Language.following(.uzbek) == .uzbek)
        #expect(MediaTranscriber.Language.following(.russian) == .russianOrEnglish)
        #expect(MediaTranscriber.Language.following(.automatic) == .auto)
        #expect(MediaTranscriber.Language.uzbek.model?.0 == .uzbek)
        #expect(MediaTranscriber.Language.russian.model?.1 == "ru")
        #expect(MediaTranscriber.Language.auto.model == nil)
        let suite = "aethera.tests.\(UUID())"
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        #expect(MediaTranscriber.Language.saved(d) == .auto)
        d.set("uzbek", forKey: "assistant.language")
        #expect(MediaTranscriber.Language.saved(d) == .uzbek)
    }
}
