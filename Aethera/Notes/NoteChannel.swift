// Adapted from Coucou (https://github.com/Louis-CFM/coucou), MIT License, Copyright (c) 2026 Louis Raillé — NotchBuddy/Sources/App/NoteAudio.swift (ChannelRecorder). See THIRD_PARTY_NOTICES.md.
import AVFoundation
import os

/// One side of a note (the microphone, the Mac's sound, or a file): 16 kHz mono samples, written to a WAV file as they
/// come (the diarizer reads it after Stop), with the stretch not transcribed yet kept in memory and the 20 ms levels of
/// everything kept for the echo check — a one-hour call holds ~180,000 levels, not 230 MB of samples.
final class NoteChannel: @unchecked Sendable {
    static let sampleRate = 16_000.0

    /// A finished stretch: where it starts (seconds from the recording's start) and its samples.
    struct Chunk: Sendable {
        var start: Double
        var samples: [Float]
        /// Nothing but room noise in it — skipped, never sent to the model (Whisper writes words where nobody spoke).
        var silent: Bool
        var end: Double { start + Double(samples.count) / NoteChannel.sampleRate }
    }

    private struct State {
        var pending: [Float] = []
        var pendingStart = 0.0
        var total = 0
        var levels: [Float] = []
        /// The start of a 20 ms frame not complete yet.
        var carry: [Float] = []
        var level: Float = 0
        var voiced = 0.0
        var started = false
    }

    let url: URL?
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "uz.aethera.notes.channel", qos: .userInitiated)
    /// Touched on `queue` only.
    private var file: AVAudioFile?
    /// Live channels share one clock (uptime ns at the recording's start); a file has none.
    private let origin: UInt64?

    init(url: URL?, origin: UInt64?) throws {
        self.url = url
        self.origin = origin
        if let url {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Self.sampleRate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ]
            file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        }
    }

    /// Silence to write before `incoming` samples so this channel keeps the shared clock: the Mac's sound starts a
    /// moment after the microphone (its device opens later), and a rebuilt tap (headphones plugged in) leaves a hole.
    /// Without it the echo check and the order of the lines drift apart. Small jitter (< 0.3 s) is left alone.
    nonisolated static func gap(written: Int, elapsed: Double, incoming: Int, first: Bool) -> Int {
        let behind = elapsed - Double(written + incoming) / sampleRate
        let limit = first ? 0.01 : 0.3
        return behind > limit ? Int(min(behind, 600) * sampleRate) : 0
    }

    /// From the audio thread (live) or the file reader.
    func append(_ incoming: [Float], now: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        guard !incoming.isEmpty else { return }
        let pad: Int = origin.map { origin in
            state.withLock { s -> Int in
                let first = !s.started
                s.started = true
                let elapsed = Double(now &- origin) / 1_000_000_000
                return Self.gap(written: s.total, elapsed: elapsed, incoming: incoming.count, first: first)
            }
        } ?? 0
        let samples = pad > 0 ? [Float](repeating: 0, count: pad) + incoming : incoming
        let rms = NoteEcho.levels(samples).max() ?? 0
        state.withLock { s in
            s.pending.append(contentsOf: samples)
            s.total += samples.count
            let framed = s.carry + samples
            let whole = framed.count - framed.count % NoteEcho.frameSamples
            s.levels.append(contentsOf: NoteEcho.levels(Array(framed[..<whole])))
            s.carry = Array(framed[whole...])
            s.level = rms
            if rms > 0.01 { s.voiced += Double(samples.count) / Self.sampleRate }
        }
        queue.async { [self] in
            guard let file, let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate,
                                                         channels: 1, interleaved: false),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
                  let channel = buffer.floatChannelData?[0] else { return }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { if let base = $0.baseAddress { channel.update(from: base, count: samples.count) } }
            try? file.write(from: buffer)
        }
    }

    var level: Float { state.withLock { $0.level } }
    var voicedSeconds: Double { state.withLock { $0.voiced } }
    var seconds: Double { state.withLock { Double($0.total) / Self.sampleRate } }
    /// Every 20 ms level so far (the echo check).
    var levels: [Float] { state.withLock { $0.levels + ($0.carry.isEmpty ? [] : NoteEcho.levels($0.carry)) } }

    /// A stretch is ready when it is long enough and ends on a pause — or has become too long to wait (a monologue),
    /// or the recording ended (`force`).
    nonisolated static func ready(seconds: Double, tailRMS: Float, force: Bool,
                                  minSeconds: Double = 4, maxSeconds: Double = 15) -> Bool {
        guard seconds >= (force ? 0.3 : minSeconds) else { return false }
        return force || tailRMS < 0.012 || seconds >= maxSeconds
    }

    /// The stretch not transcribed yet, when `ready`.
    func takeChunk(force: Bool = false) -> Chunk? {
        state.withLock { s -> Chunk? in
            let seconds = Double(s.pending.count) / Self.sampleRate
            let tail = Array(s.pending.suffix(Int(Self.sampleRate / 2)))
            guard Self.ready(seconds: seconds, tailRMS: Self.rms(tail), force: force) else { return nil }
            let samples = s.pending
            let chunk = Chunk(start: s.pendingStart, samples: samples, silent: (NoteEcho.levels(samples).max() ?? 0) < 0.008)
            s.pendingStart = Double(s.total) / Self.sampleRate
            s.pending.removeAll(keepingCapacity: true)
            return chunk
        }
    }

    nonisolated static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }

    /// Closes the file once everything queued is written.
    func close() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                file = nil
                continuation.resume()
            }
        }
    }
}
