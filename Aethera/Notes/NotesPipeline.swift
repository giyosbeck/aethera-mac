import AVFoundation
import FluidAudio
import Foundation
import UniformTypeIdentifiers

/// Which speech model hears a note, following Settings → Language: Uzbek → tinyasr's uz model, Russian/English → its
/// en-ru-uk model, Mixed → en-ru-uk, and the uz model too when tinylid hears Uzbek and its words read as Uzbek (as
/// for voice commands, `AutoDictationEngine`).
struct NoteEngines: Sendable {
    enum Mode: Sendable, Equatable { case russianEnglish, uzbek, auto }

    let russianEnglish: Transcriber
    let uzbek: UzbekTranscriber?
    let mode: Mode

    nonisolated static func mode(for language: AppSettings.AssistantLanguage, uzbekInstalled: Bool) -> Mode {
        guard uzbekInstalled else { return .russianEnglish }
        switch language {
        case .uzbek: return .uzbek
        case .automatic: return .auto
        case .russian, .english: return .russianEnglish
        }
    }

    /// The piece's words with times from the recording's start; `uzbek` when the Uzbek model's text was taken.
    func words(_ chunk: NoteChannel.Chunk) async -> (words: [TimedWord], uzbek: Bool) {
        guard !chunk.silent else { return ([], false) }
        if mode == .uzbek, let uzbek, let k = try? await uzbek.transcribe(chunk.samples) {
            return (NoteBuilder.spread(k.text, start: chunk.start, end: chunk.end), true)
        }
        async let heardAs = mode == .auto ? AutoDictationEngine.language(chunk.samples) : nil
        guard let heard = try? await russianEnglish.transcribeWords(chunk.samples) else { return ([], false) }
        let p = heard.output, timings = heard.words
        if mode == .auto, AutoDictationEngine.asksUzbek(await heardAs), let uzbek,
           let k = try? await uzbek.transcribe(chunk.samples), AutoDictationEngine.pick(russianEnglish: p, uzbek: k).uzbek,
           UzbekText.mostlyUzbek(k.text) {
            return (NoteBuilder.spread(k.text, start: chunk.start, end: chunk.end), true)
        }
        let words = timings.map { TimedWord(text: $0.word, start: chunk.start + $0.startTime, end: chunk.start + $0.endTime) }
        // No word times (tinyasr gives them for every word): the piece's text spread over it, so nothing is lost.
        return (words.isEmpty ? NoteBuilder.spread(p.text, start: chunk.start, end: chunk.end) : words, false)
    }
}

/// What one channel left after the recording: its words (absolute times), 20 ms levels and WAV file.
struct NoteTrack: Sendable {
    var words: [TimedWord] = []
    var levels: [Float] = []
    var wav: URL?
    var voicedSeconds = 0.0
    var seconds = 0.0
    var uzbekPieces = 0
    var pieces = 0
}

/// The steps shared by a live recording and a file (one path, so "Transcribe a file…" tests what a call does).
enum NotesPipeline {
    /// How the transcript is put together.
    enum Layout: Equatable {
        /// The others on the Mac's sound (diarized), the owner on the microphone (echo removed).
        case call
        /// One recording for everyone: the diarizer tells the voices apart.
        case room
    }

    /// A call when the Mac's sound carried speech; otherwise the microphone alone, split into voices if there are
    /// several (people around one Mac). A file is always a room.
    nonisolated static func layout(micWords: Int, systemWords: Int) -> Layout {
        systemWords >= 5 || micWords < 20 ? .call : .room
    }

    /// Audio and video files go through the note pipeline; any other file stays a shelf file.
    nonisolated static func isMedia(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return type.conforms(to: .audio) || type.conforms(to: .audiovisualContent)
    }

    /// Takes every finished piece of `channel` and transcribes it, one at a time (Parakeet is shared with dictation and
    /// voice commands: they wait behind at most one ≤15 s piece).
    static func drain(_ channel: NoteChannel, into track: inout NoteTrack, engines: NoteEngines, force: Bool) async {
        while let chunk = channel.takeChunk(force: force) {
            let (words, uzbek) = await engines.words(chunk)
            track.words += words
            if !chunk.silent { track.pieces += 1 }
            if uzbek { track.uzbekPieces += 1 }
        }
    }

    /// The final picture of a channel after its last piece.
    static func finish(_ channel: NoteChannel, _ track: NoteTrack) async -> NoteTrack {
        await channel.close()
        var t = track
        t.levels = channel.levels
        t.wav = channel.url
        t.voicedSeconds = channel.voicedSeconds
        t.seconds = channel.seconds
        return t
    }

    /// Voices in a recording by FluidAudio's offline diarizer (pyannote community-1, CC-BY-4.0; the models — ~25 MB —
    /// are downloaded once next to Parakeet's). nil when it can't run: then the others are one speaker, "Them".
    static func diarize(_ wav: URL?) async -> [SpeakerTurn]? {
        guard let wav, FileManager.default.fileExists(atPath: wav.path) else { return nil }
        // macOS 14 has an Apple BNNS bug that crashes this diarizer (FluidAudio issue #878): skipped there.
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15 else { return nil }
        let diarizer = OfflineDiarizerManager()
        do {
            try await diarizer.prepareModels()
            return turns(try await diarizer.process(wav))
        } catch {
            Log.app.error("notes: diarizer failed — \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The same, for 16 kHz mono samples already in memory (Aethera CRM voice messages).
    static func diarize(samples: [Float]) async -> [SpeakerTurn]? {
        guard !samples.isEmpty, ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 15 else { return nil }
        do {
            return turns(try await SharedDiarizer.shared.process(samples))
        } catch {
            Log.app.error("crm voice: diarizer failed — \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func turns(_ result: DiarizationResult) -> [SpeakerTurn] {
        NoteBuilder.mergingFragments(result.segments.map {
            SpeakerTurn(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds),
                        embedding: $0.embedding)
        })
    }

    struct Built: Sendable {
        var speakers: [NoteSpeaker]
        var lines: [NoteLine]
        var remarks: [String]
        var echoRemoved = 0
        var diarized = false
    }

    /// A live recording: microphone + the Mac's sound.
    static func assembleCall(mic: NoteTrack, system: NoteTrack) async -> Built {
        var remarks: [String] = []
        if system.seconds > 30, system.voicedSeconds < 0.5 {
            remarks.append("The Mac's own sound was silent the whole time. If this was a call, allow Aethera in System Settings → Privacy & Security → Screen & System Audio Recording.")
        }
        switch layout(micWords: mic.words.count, systemWords: system.words.count) {
        case .call:
            let byLevel = NoteEcho.removing(mic.words, micLevels: mic.levels, sysLevels: system.levels)
            let byWords = NoteBuilder.removingEchoWords(byLevel.words, others: system.words)
            // Lone matching words are removed only when the speakers really leak into the mic: with headphones two
            // people saying "yes" together keep both.
            let leaks = NoteEcho.leaks(mic: mic.levels, sys: system.levels)
            let mine = leaks ? NoteBuilder.removingEchoEdges(byWords, others: system.words) : byWords
            let turns = system.words.count >= 5 ? await diarize(system.wav) : nil
            if system.words.count >= 5, turns == nil { remarks.append("The other voices could not be told apart here, so they are one speaker, “Them”.") }
            let b = NoteBuilder.build(mine: mine, others: system.words, turns: turns ?? [])
            return Built(speakers: b.speakers, lines: b.lines, remarks: remarks,
                         echoRemoved: mic.words.count - mine.count, diarized: turns != nil)
        case .room:
            return await assembleRoom(mic, remarks: remarks, meIfOne: true)
        }
    }

    /// One recording for everyone (a file, or people around the Mac).
    static func assembleRoom(_ track: NoteTrack, remarks: [String] = [], meIfOne: Bool = false) async -> Built {
        let turns = await diarize(track.wav)
        if meIfOne, Set((turns ?? []).map(\.speaker)).count <= 1 {
            let b = NoteBuilder.build(mine: track.words, others: [], turns: [])
            return Built(speakers: b.speakers, lines: b.lines, remarks: remarks, diarized: turns != nil)
        }
        let b = NoteBuilder.buildRoom(words: track.words, turns: turns ?? [])
        return Built(speakers: b.speakers, lines: b.lines,
                     remarks: remarks + (turns == nil ? ["Speakers could not be told apart here."] : []),
                     diarized: turns != nil)
    }

    /// The language the summary is written in: the transcript's (Russian or English); Uzbek speech gets the reply
    /// language chosen for Uzbek (the models write Russian and English).
    nonisolated static func summaryLanguage(transcript: String, uzbekShare: Double,
                                            uzbekReply: AppSettings.UzbekReply) -> SpokenLanguage {
        uzbekShare >= 0.5 ? uzbekReply.language : SpokenLanguage.detect(transcript)
    }

    /// Reads any audio or video file as 16 kHz mono into `channel`, transcribing finished pieces as it goes.
    /// `progress`: 0…1 of the file read.
    static func read(_ url: URL, into channel: NoteChannel, track: inout NoteTrack, engines: NoteEngines,
                     progress: @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: url)
        guard let audio = try await asset.loadTracks(withMediaType: .audio).first else { throw NotesError.noAudioTrack }
        let duration = try await asset.load(.duration).seconds
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: NoteChannel.sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? NotesError.unreadable }
        var read = 0.0
        while let buffer = output.copyNextSampleBuffer() {
            guard !Task.isCancelled else { reader.cancelReading(); throw CancellationError() }
            let samples = Self.floats(buffer)
            channel.append(samples)
            read += Double(samples.count) / NoteChannel.sampleRate
            await drain(channel, into: &track, engines: engines, force: false)
            if duration > 0 { progress(min(1, read / duration)) }
        }
        if reader.status == .failed { throw reader.error ?? NotesError.unreadable }
        await drain(channel, into: &track, engines: engines, force: true)
    }

    private static func floats(_ buffer: CMSampleBuffer) -> [Float] {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return [] }
        let length = CMBlockBufferGetDataLength(block)
        var out = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
        out.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base) }
        }
        return out
    }
}

enum NotesError: LocalizedError {
    case noAudioTrack, unreadable
    var errorDescription: String? {
        switch self {
        case .noAudioTrack: String(localized: "That file has no sound in it.")
        case .unreadable: String(localized: "That file couldn't be read.")
        }
    }
}
