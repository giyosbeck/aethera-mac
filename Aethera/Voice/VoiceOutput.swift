import AVFoundation

/// A rendered piece of speech. Buffers are never mutated after rendering, so passing them between the renderer
/// and the audio engine is safe even though AVAudioPCMBuffer isn't marked Sendable.
struct PCMChunk: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

/// Where Aethera's voice is played.
/// - In Aethera mode: the microphone's own engine (`AudioRecorder`), so macOS voice processing can cancel the echo
///   and the user can talk over Aethera.
/// - Otherwise (Settings preview with Aethera off): a small standalone engine.
@MainActor
protocol VoiceOutput: AnyObject {
    func play(_ chunk: PCMChunk) async
    /// Queues a buffer after those already queued and returns at once — a voice streamed as it is made, where waiting
    /// for each piece to finish would leave a gap before the next.
    func enqueue(_ chunk: PCMChunk)
    func stopPlayback()
    func setVolume(_ volume: Float)
}

@MainActor
final class RecorderOutput: VoiceOutput {
    private let recorder: AudioRecorder
    init(recorder: AudioRecorder) { self.recorder = recorder }
    var isAvailable: Bool { recorder.isRunning }
    func play(_ chunk: PCMChunk) async { await recorder.play(chunk) }
    func enqueue(_ chunk: PCMChunk) { recorder.enqueue(chunk) }
    func stopPlayback() { recorder.stopPlayback() }
    func setVolume(_ volume: Float) { recorder.setPlaybackVolume(volume) }
}

@MainActor
final class StandaloneOutput: VoiceOutput {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var format: AVAudioFormat?

    /// `muted`: plays in real time without a sound (`--selftest-first-sound`).
    init(muted: Bool = false) {
        engine.attach(node)
        if muted { engine.mainMixerNode.outputVolume = 0 }
    }

    func play(_ chunk: PCMChunk) async {
        let buffer = chunk.buffer
        prepare(for: buffer.format)
        guard engine.isRunning else { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in c.resume() }
            if !node.started(on: engine) { node.stop() }   // stop() completes what was queued
        }
    }

    func enqueue(_ chunk: PCMChunk) {
        prepare(for: chunk.buffer.format)
        guard engine.isRunning else { return }
        node.scheduleBuffer(chunk.buffer)
        if !node.started(on: engine) { node.stop() }
    }

    private func prepare(for bufferFormat: AVAudioFormat) {
        if format != bufferFormat {
            engine.connect(node, to: engine.mainMixerNode, format: bufferFormat)
            format = bufferFormat
        }
        if !engine.isRunning { try? engine.start() }
    }

    func stopPlayback() { node.stop() }
    func setVolume(_ volume: Float) { node.volume = volume }
}

extension AVAudioPlayerNode {
    /// Playing after this? play() on an engine that isn't running raises an Objective-C exception, and one unwinding
    /// through a Swift task leaves the main actor stuck for good: a Mac whose lid was closed in the middle of a talk
    /// woke with Aethera silent until it was restarted (2026-12-15, the sound device comes back a moment later).
    func started(on engine: AVAudioEngine) -> Bool {
        guard engine.isRunning else { return false }
        if isPlaying { return true }
        var failure: NSError?
        let ok = AetheraCatchException({ self.play() }, &failure)
        if !ok { Log.app.error("the voice could not start: \(failure?.localizedDescription ?? "-", privacy: .public)") }
        return ok
    }
}

/// Sentence splitting and PCM helpers shared by the voice renderers.
enum SpeechAudio {
    /// Splits on sentence ends so the first sentence can play while the next is synthesised.
    static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { s, _, _, _ in
            if let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { out.append(s) }
        }
        return out.isEmpty ? [text] : out
    }

    /// Mono Float32 buffer from samples, optionally led by `pause` seconds of silence (breath between sentences).
    static func buffer(_ samples: [Float], sampleRate: Double, pause: Double = 0) -> AVAudioPCMBuffer? {
        let lead = Int(pause * sampleRate)
        let total = lead + samples.count
        guard total > 0, let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total))
        else { return nil }
        buf.frameLength = AVAudioFrameCount(total)
        let ch = buf.floatChannelData![0]
        ch.initialize(repeating: 0, count: lead)
        samples.withUnsafeBufferPointer { (ch + lead).update(from: $0.baseAddress!, count: samples.count) }
        return buf
    }

    /// Joins Apple TTS chunks (any PCM format) into one mono Float32 buffer.
    static func join(_ parts: [AVAudioPCMBuffer], pause: Double = 0) -> AVAudioPCMBuffer? {
        guard let first = parts.first else { return nil }
        let rate = first.format.sampleRate
        guard let target = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return nil }
        var samples: [Float] = []
        for part in parts {
            if part.format.commonFormat == .pcmFormatFloat32, let ch = part.floatChannelData?[0] {
                samples += UnsafeBufferPointer(start: ch, count: Int(part.frameLength))
            } else if let conv = AVAudioConverter(from: part.format, to: target),
                      let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: part.frameLength) {
                var fed = false
                var err: NSError?
                conv.convert(to: out, error: &err) { _, status in
                    if fed { status.pointee = .noDataNow; return nil }
                    fed = true
                    status.pointee = .haveData
                    return part
                }
                if let ch = out.floatChannelData?[0] { samples += UnsafeBufferPointer(start: ch, count: Int(out.frameLength)) }
            }
        }
        return buffer(samples, sampleRate: rate, pause: pause)
    }
}
